#!/usr/bin/env python3
"""Compares our build with the official one, file by file, before it is signed.

  check_rom.py TARGET_FILES.zip OFFICIAL.zip TOOLS_FOLDER [REPORT]

TOOLS_FOLDER is the unpacked otatools.zip. APK, JAR and APEX files are opened; signatures, keys and dates are left out.
Every difference must match a line in expected.txt. Exit code: 0 only expected differences, 3 others too, 1 the check failed.
Free disk: about 4 GB. On 25 Dec 2026 an unchanged build matched the official one in all of about 109,700 entries but five.
What our own patches change cannot be compared with anything, so this is no full proof against a build server that was broken into."""
import fnmatch, gzip, hashlib, io, os, re, stat, struct, subprocess, sys, tempfile, zipfile, zlib

HERE = os.path.dirname(os.path.abspath(__file__))
PARTS = ['system', 'system_ext', 'product', 'vendor']
SIGNED = re.compile(r'^(META-INF/|stamp-cert-sha256$|apex_pubkey$|apex_build_info\.pb$|apex_payload\.img$|original_apex$)')
SKIP = re.compile(r'(^|/)(otacerts\.zip|lost\+found(/.*)?|\w*mac_permissions\.xml|recovery-from-boot\.p|etc/recovery\.img|apex_manifest\.pb|update_engine_nonzero)$')
PROP = re.compile(r'^(#.*|\s*|ro\.([a-z_]+\.)?build\.(date|version\.incremental|user|host|id|display\.id|fingerprint|tags|type|flavor|description|version\.release_or.*)\b.*|ro\.(lineage\.(version|releasetype|display\.version|build\.version.*)|modversion|build\.thumbprint|([a-z_]+\.)?build\.uuid)=.*)$')
tools = ''


def digest(data): return hashlib.sha256(data).hexdigest()[:16]


def loaded(data):
    """the part of a program or library that the phone loads: without build number (build ID) and the symbols for crash reports"""
    if data[:4] != b'\x7fELF' or struct.unpack_from('<H', data, 16)[0] not in (2, 3): return data
    d = bytearray(data); big = data[4] == 2; load = []
    first, size, count = (struct.unpack_from(f, data, o)[0] for f, o in ([('<Q', 32), ('<H', 54), ('<H', 56)] if big else [('<I', 28), ('<H', 42), ('<H', 44)]))
    d[40 if big else 32:48 if big else 36] = bytes(8 if big else 4)        # where the list of sections starts
    for i in range(count):
        o = first + i * size; kind = struct.unpack_from('<I', data, o)[0]
        at, length = struct.unpack_from('<Q16xQ', data, o + 8) if big else struct.unpack_from('<I8xI', data, o + 4)
        if kind == 1: load.append((at, length))
        while kind == 4 and length >= 12:        # notes; number 3 of "GNU" is the build ID
            n, m, t = struct.unpack_from('<III', data, at); start = at + 12 + (n + 3 & ~3); end = start + (m + 3 & ~3)
            if t == 3 and data[at + 12:at + 16] == b'GNU\0': d[start:start + m] = bytes(m)
            length -= end - at; at = end
    return b''.join(d[a:a + n] for a, n in load) if load else data


def contents(name, data):
    """name -> hash of everything in one file, without signatures, keys and dates"""
    if SKIP.search(name): return {}
    if name.endswith(('.prop', 'prop.default')):
        lines = [l for l in data.decode('utf-8', 'replace').splitlines() if not PROP.match(l)]; return {name + '!' + l.split('=')[0]: digest(l.encode()) for l in lines}
    if name.endswith(('.apk', '.jar', '.apex', '.capex')) and data[:2] == b'PK':
        name = re.sub(r'\.capex$', '.apex', name); z = zipfile.ZipFile(io.BytesIO(data)); names = z.namelist()
        if 'original_apex' in names: return contents(name, z.read('original_apex'))
        out = {name + '!' + n: digest(loaded(z.read(n))) for n in names if not n.endswith('/') and not SIGNED.match(n) and not (name.endswith('.apex') and n.startswith('apex_manifest'))}
        if 'apex_payload.img' in names:
            with tempfile.TemporaryDirectory() as d:
                with open(d + '/img', 'wb') as f: f.write(z.read('apex_payload.img'))
                for k, v in unpack(d + '/img', d + '/x').items(): out[name + '!' + k] = v
        return out or {name: 'empty'}
    return {name: digest(loaded(data))}


def unpack(img, to):
    """name -> hash for every file in an ext4 or erofs image"""
    with open(img, 'rb') as f: head = f.read(2048)
    os.mkdir(to)
    if struct.unpack_from('<I', head, 1024)[0] == 0xE0F5E1E2: cmd = [tools + '/bin/fsck.erofs', '--extract=' + to, '--no-preserve', '--overwrite', img]
    elif struct.unpack_from('<H', head, 1080)[0] == 0xEF53: cmd = [tools + '/bin/debugfs_static', '-R', 'rdump / ' + to, img]
    else: raise RuntimeError('unknown file system in ' + img)
    r = subprocess.run(cmd, capture_output=True, text=True); out = {}; seen = 0
    for d, dirs, files in os.walk(to):
        for f in files + [x for x in dirs if os.path.islink(d + '/' + x)]:
            p = d + '/' + f; n = p[len(to) + 1:]; seen += 1
            if os.path.islink(p): out[n] = 'link ' + os.readlink(p)
            else:
                os.chmod(p, 0o600)
                with open(p, 'rb') as h: out.update(contents(n, h.read()))
                os.unlink(p)
    if not seen: raise RuntimeError('nothing could be read from %s: %s' % (img, r.stderr[-300:]))
    return out


def boot(name, img):
    """what is in a boot or recovery image. The kernel holds dates and addresses, so only its version, compiler and settings are compared"""
    if img[:8] != b'ANDROID!' or struct.unpack_from('<I', img, 40)[0] != 2: raise RuntimeError(name + ' is no boot image of version 2')
    kernel, ramdisk, second, page, dtbo, dtb = (struct.unpack_from('<I', img, o)[0] for o in (8, 16, 24, 36, 1632, 1648)); part = []; at = page
    for n in (kernel, ramdisk, second, dtbo, dtb): part.append(img[at:at + n]); at += (n + page - 1) // page * page
    k, r = part[:2]; i = k.index(b'IKCFG_ST') + 8; version = re.search(rb'Linux version (\S+) \([^)]*\) (.*?) #\d', k)
    out = {name + '/kernel!version': version[1].decode(), name + '/kernel!compiler': digest(version[2]), name + '/dtbo': digest(part[3]), name + '/dtb': digest(part[4])}
    for l in zlib.decompress(k[i:], 31).decode().splitlines(): out[name + '/kernel!' + (re.search(r'CONFIG_\w+', l) or ['text'])[0]] = l
    r = gzip.decompress(r) if r[:2] == b'\x1f\x8b' else subprocess.run([tools + '/bin/lz4', '-dc'], input=r, capture_output=True, check=True).stdout; at = 0
    while r[at:at + 6] == b'070701':             # cpio: 13 numbers, name, data
        h = [int(r[at + 6 + 8 * j:at + 14 + 8 * j], 16) for j in range(13)]; f = r[at + 110:at + 109 + h[11]].decode(); at = at + 110 + h[11] + 3 & ~3; data = r[at:at + h[6]]; at = at + h[6] + 3 & ~3
        if f == 'TRAILER!!!': return out
        if stat.S_ISREG(h[1]): out.update({'%s/%s' % (name, k): v for k, v in contents(f, data).items()})
        elif stat.S_ISLNK(h[1]): out['%s/%s' % (name, f)] = 'link ' + data.decode()
    raise RuntimeError(name + ': the files of the start system cannot be read')


def images(z, folder=''):
    dtbo = z.read(folder + 'dtbo.img'); foot = dtbo[-64:]          # behind the data: the signature
    return {**boot('BOOT', z.read(folder + 'boot.img')), **boot('RECOVERY', z.read(folder + 'recovery.img')),
            'dtbo.img': digest(dtbo[:struct.unpack_from('>Q', foot, 12)[0]] if foot[:4] == b'AVBf' else dtbo)}


def official(rom):
    z = zipfile.ZipFile(rom); out = images(z)
    for part in PARTS:
        with tempfile.TemporaryDirectory() as d:
            ranges = []
            for line in z.read(part + '.transfer.list').decode().splitlines():
                if line.startswith('new '): n = [int(x) for x in line[4:].split(',')][1:]; ranges += zip(n[::2], n[1::2])
            raw = subprocess.Popen([tools + '/bin/brotli', '-dc'], stdin=subprocess.PIPE, stdout=open(d + '/raw', 'wb'))
            with z.open(part + '.new.dat.br') as src:
                while (b := src.read(1 << 20)): raw.stdin.write(b)
            raw.stdin.close()
            if raw.wait(): raise RuntimeError(part + ' could not be unpacked')
            with open(d + '/raw', 'rb') as r, open(d + '/img', 'wb') as w:
                w.truncate(max(b for _, b in ranges) * 4096)
                for a, b in ranges:
                    w.seek(a * 4096); left = (b - a) * 4096
                    while left:
                        c = r.read(min(left, 1 << 20))
                        if not c: raise RuntimeError(part + ' is too short')
                        left -= len(c)
                        if c.count(0) == len(c): w.seek(len(c), 1)
                        else: w.write(c)
            os.unlink(d + '/raw')
            for k, v in unpack(d + '/img', d + '/x').items():
                if part == 'system': k = 'SYSTEM/' + k[7:] if k.startswith('system/') else 'ROOT/' + k
                else: k = part.upper() + '/' + k
                out[k] = v
    return out


def ours(tf):
    z = zipfile.ZipFile(tf); out = images(z, 'IMAGES/')
    for i in z.infolist():
        if i.is_dir() or i.filename.split('/')[0].lower() not in PARTS + ['root']: continue
        if stat.S_ISLNK(i.external_attr >> 16): out[i.filename] = 'link ' + z.read(i).decode()
        else: out.update(contents(i.filename, z.read(i)))
    return out


def main():
    global tools
    tools = os.path.realpath(sys.argv[3]); a = official(sys.argv[2]); b = ours(sys.argv[1])
    if len(a) < 3 or len(b) < 3: raise RuntimeError('too few files read')
    # links and mount points in the root folder are made by the image tool, not by the build
    diff = [('only official', k) for k in a if k not in b and not k.startswith('ROOT/')] + [('only ours', k) for k in b if k not in a and not k.startswith('ROOT/')] + [('differs', k) for k in a if k in b and a[k] != b[k]]
    rules = [l.split('#')[0].strip() for l in open(os.environ.get('EXPECTED', HERE + '/expected.txt'))]; rules = [l.split(None, 1) for l in rules if l]
    good = lambda kind, k: any(r[0] in (kind.split()[-1], 'any') and fnmatch.fnmatchcase(k, r[1]) for r in rules)
    bad = sorted(x for x in diff if not good(*x)); fine = sorted(x for x in diff if good(*x))
    text = 'files and archive entries: official %d, ours %d\nNOT expected: %d\n' % (len(a), len(b), len(bad)) + ''.join('  %s: %s\n' % x for x in bad) + 'expected: %d\n' % len(fine) + ''.join('  %s: %s\n' % x for x in fine)
    if len(sys.argv) > 4: open(sys.argv[4], 'w').write(text)
    print(text[:4000]); return 3 if bad else 0


if __name__ == '__main__': sys.exit(main())
