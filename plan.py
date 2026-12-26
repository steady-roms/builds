#!/usr/bin/env python3
"""The free check before any server is paid for. Python 3 and git only.

  plan.py decide            Is there an official build that we have not built yet, and may we start?  -> go, build, tag, why
  plan.py offered BUILD     Does LineageOS still offer this official build? Exit code 4: no, it was taken back.
  plan.py may BUILD [TAG]   The same question again, right before a server is created (somebody may have pressed "Re-run"). Exit code 4: no.
  plan.py prepare BUILD DIR Writes everything the build needs into DIR: the official source revisions, our additions, and
                            our patches as they apply to exactly these revisions.

decide and may ask GitHub (program gh) for our releases and for the tags "started/BUILD/TIME" and "stop/BUILD/COMMIT".
prepare asks it for the signing tools, unless ONLY_PATCHES=1 is set: then it says nothing about the set-up.
Exit code: 0 fine, 4 a patch or the setup needs a person, 1 the check itself failed."""
import datetime, hashlib, json, os, re, shutil, subprocess, sys, tempfile, time, urllib.error, urllib.request
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
CFG = dict(re.findall(r'^([A-Z0-9_]+)=([^\s#]*)', open(HERE + '/config.sh').read(), re.M))
LIST = os.environ.get('BUILD_LIST', 'https://download.lineageos.org/api/v2/devices/%s/builds' % CFG['DEVICE'])
REPO = os.environ.get('REPO', 'OWNER/NAME')


class Person(Exception): """Something only a person can put right."""


def fetch(url, tries=3, method='GET'):
    for n in range(tries):
        try:
            head = {'User-Agent': 'rom-build-check'}
            if url.startswith('https://api.github.com/') and os.environ.get('GH_TOKEN'): head['Authorization'] = 'Bearer ' + os.environ['GH_TOKEN']
            with urllib.request.urlopen(urllib.request.Request(url, headers=head, method=method), timeout=60) as r: return r.read()
        except OSError as e:
            if n == tries - 1 or getattr(e, 'code', 0) in (404, 410): raise
            time.sleep(10)


def builds():
    """Official builds that have a ROM and a list of source revisions, oldest first."""
    out = []
    for b in json.loads(fetch(LIST)):
        files = {f['filename']: f for f in b['files']}; rom = [n for n in files if n.startswith('lineage-') and n.endswith('.zip')]
        if rom and 'build-manifest.xml' in files:
            day = datetime.datetime.fromtimestamp(b['datetime'], datetime.timezone.utc).strftime('%Y%m%d')
            out.append({'build': day, 'time': b['datetime'], 'version': b['version'], 'rom': files[rom[0]], 'manifest': files['build-manifest.xml']})
    if not out: raise RuntimeError('the list of official builds is empty')
    return sorted(out, key=lambda b: b['time'])


# ---------- decide ----------
def gh(path): return json.loads(subprocess.run(['gh', 'api', '--paginate', 'repos/%s/%s' % (REPO, path)], check=True, capture_output=True, text=True, timeout=120).stdout)


def decide(force, commit, now):
    b = builds()[-1]; day = b['build']; every = '%s-%s-' % (CFG['DEVICE'], CFG['VERSION']); prefix = every + day + '-'
    ours = [r for r in gh('releases') if r['tag_name'].startswith(every)]; newest = max([r['tag_name'].split('-')[2] for r in ours], default='')
    ours = [r for r in ours if r['tag_name'].startswith(prefix)]
    # a draft counts only when the server's result is completely in it (its last file is unsigned.sha256)
    done = [r for r in ours if not r['draft'] or any(a['name'] in ('unsigned.sha256', 'SHA256SUMS') for a in r['assets'])]
    started = [r['ref'].split('/')[3:] for r in gh('git/matching-refs/tags/started/')]
    month = time.strftime('%Y%m', time.gmtime(now)); this_month = sum(time.strftime('%Y%m', time.gmtime(int(t))) == month for _, t in started)
    tries = sum(d == day for d, _ in started); stopped = any(r['ref'].endswith('/stop/%s/%s' % (day, commit)) for r in gh('git/matching-refs/tags/stop/'))
    last = max([int(n) for r in ours for n in re.findall(r'^r(\d+)$', r['tag_name'][len(prefix):])], default=0)     # not the number of releases: one may have been deleted by hand
    out = {'build': day, 'tag': prefix + 'r%d' % (last + 1), 'go': 'no', 'ask': ''}
    if b['version'] != CFG['VERSION']: out.update(why='LineageOS %s is new for %s' % (b['version'], CFG['DEVICE']), ask='yes')
    elif newest > day and not force: out.update(why='LineageOS took back the official build of %s, and we have built it' % newest, ask='yes')      # brake: back
    elif this_month >= int(CFG['MAX_STARTS_PER_MONTH']): out.update(why='%d servers were started this month' % this_month, ask='yes')      # brake: month
    elif done and not force:
        out.update(why='already built: ' + done[0]['tag_name']); old = time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(now - 6 * 3600))
        if done[0]['draft'] and all(a['created_at'] < old for a in done[0]['assets']): out.update(why='%s is built but not published. Start the workflow "Finish" with it' % done[0]['tag_name'], ask='yes')
    elif stopped and not force: out.update(why='the build of %s failed in a way that a second try does not change' % day)
    elif tries >= int(CFG['MAX_STARTS_PER_BUILD']) and not force: out.update(why='the build of %s was started %d times' % (day, tries), ask='yes')   # brake: tries
    else: out.update(why='build it', go='yes')
    return out


# ---------- prepare ----------
def setup():
    """Everything that signing will need. If it is missing, a finished ROM would lie around unsigned."""
    if not os.path.exists(HERE + '/vendor_extra/spare.x509.pem'): raise Person('no spare update key yet: run make-keys.sh first')
    want = CFG['OTATOOLS_SHA256']; have = [a.get('digest') for r in gh('releases') if r['tag_name'] == 'tools-1' and not r['draft'] for a in r['assets'] if a['name'] == 'otatools.zip']
    if not re.fullmatch('[0-9a-f]{64}', want): raise Person('OTATOOLS_SHA256 in config.sh is not a SHA-256')
    if have != ['sha256:' + want]: raise Person('the release tools-1 with the signing tools is missing, or its otatools.zip is not the one in config.sh')


def apps(extra):
    """The microG project loads five apps from the internet during the build (its vendorsetup.sh). Are they still there?"""
    p = next(x for x in extra.iter('project') if x.get('path') == 'vendor/partner_gms')
    v = lambda f: fetch('https://raw.githubusercontent.com/lineageos4microg/%s/%s/%s' % (p.get('name'), p.get('revision'), f)).decode().strip()
    droid = 'https://f-droid.org/repo/org.fdroid.fdroid%s_%s.apk'; core = 'https://github.com/microg/GMSCore/releases/download/' + v('.microg_release')
    for url in (droid % ('', v('FDroid/.version_code')), droid % ('.privileged', v('FDroidPrivilegedExtension/.version_code')), core + '/com.google.android.gms-%s.apk' % v('GmsCore/.version_code'),
                core + '/com.android.vending-%s.apk' % v('FakeStore/.version_code'), 'https://github.com/microg/android_packages_apps_GsfProxy/releases/download/%s/GsfProxy.apk' % v('GsfProxy/.version_code')):
        try: fetch(url, method='HEAD')
        except urllib.error.HTTPError as e:
            if e.code in (404, 410): raise Person('an app of microG is gone: %s. Move vendor/partner_gms in extras.xml to a newer commit' % url)
            raise


def newer(extra):
    """Our additions that are pinned by hand and have newer source: a reminder, not an error."""
    base = {r.get('name'): r.get('fetch') for r in extra.iter('remote')}; out = []
    for p in ET.parse(HERE + '/extras.xml').getroot().iter('project'):
        if p.get('revision') == 'BEFORE-OFFICIAL-BUILD': continue
        r = subprocess.run(['git', 'ls-remote', '%s/%s' % (base[p.get('remote')], p.get('name')), 'HEAD'], capture_output=True, text=True, timeout=120)
        head = [l.split()[0] for l in r.stdout.splitlines() if l.endswith('\tHEAD')]
        if head and head[0] != p.get('revision'): out.append(p.get('path'))
    return out


def manifest(b):
    """The official source revisions, checked, without the parts that only make the download larger."""
    data = fetch(b['manifest']['url'])
    if hashlib.sha256(data).hexdigest() != b['manifest']['sha256']: raise RuntimeError('the official source list is damaged')
    root = ET.fromstring(data)
    for p in root.iter('project'):
        if not re.fullmatch('[0-9a-f]{40}', p.get('revision', '')): raise RuntimeError('no exact revision for ' + p.get('name'))
        for a in ('upstream', 'dest-branch'): p.attrib.pop(a, None)
        if p.get('groups', '').startswith('local::'): del p.attrib['groups']
    return root


def additions(b):
    """extras.xml, with the newest vendor files that are older than the official build."""
    root = ET.parse(HERE + '/extras.xml').getroot(); base = {r.get('name'): r.get('fetch') for r in root.iter('remote')}
    until = datetime.datetime.fromtimestamp(b['time'], datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')
    for p in root.iter('project'):
        if p.get('revision') != 'BEFORE-OFFICIAL-BUILD': continue
        owner = base[p.get('remote')].split('github.com/')[1]
        c = json.loads(fetch('https://api.github.com/repos/%s/%s/commits?sha=lineage-%s&until=%s&per_page=1' % (owner, p.get('name'), CFG['VERSION'], until)))
        p.set('revision', c[0]['sha'])
    return root


def get(d, url, revision):
    """Fetches one revision without its files into the new folder d. -> git, as a function"""
    git = lambda *a: subprocess.run(['git', '-C', d, *a], capture_output=True, text=True, timeout=600)
    for a in (['init', '-q'], ['remote', 'add', 'o', url], ['config', 'remote.o.promisor', 'true'], ['config', 'remote.o.partialclonefilter', 'blob:none']): git(*a)
    for n in range(3):
        r = git('fetch', '-q', '--depth=1', '--filter=blob:none', 'o', revision)
        if not r.returncode: return git
        time.sleep(float(os.environ.get('PAUSE', 10)))
    raise RuntimeError('%s cannot be fetched: %s' % (url, r.stderr[:300]))


def reachable(extra):
    """Our additions come from other places than the official source. If one of them does not answer now, no server is paid for."""
    base = {r.get('name'): r.get('fetch') for r in extra.iter('remote')}
    for p in extra.iter('project'):
        with tempfile.TemporaryDirectory() as d: get(d, '%s/%s' % (base[p.get('remote')], p.get('name')), p.get('revision'))


def patches(root, out):
    """Tries our patches on the exact official revisions. Writes one combined patch per project. -> {file: result}"""
    todo = {}; result = {}; projects = {p.get('path') or p.get('name'): p for p in root.iter('project')}; remotes = {r.get('name'): r.get('fetch') for r in root.iter('remote')}
    for line in open(HERE + '/patches.txt'):
        w = line.split('#')[0].split()
        if not w: continue
        state, path, file, change, conflict, *needs = w
        if state == 'on': todo.setdefault(path, []).append((file, change, conflict, needs))
        else: result[file] = 'off'
    for path, files in todo.items():
        p = projects[path]; url = remotes[p.get('remote')] if p.get('remote') else 'https://github.com'
        with tempfile.TemporaryDirectory() as d:
            git = get(d, url + '/' + p.get('name'), p.get('revision')); git('read-tree', 'FETCH_HEAD')
            for file, change, conflict, needs in files:
                missing = [n for n in needs if not result.get(n, 'off').startswith(('applies', 'merged'))]
                if missing: result[file] = 'needs %s, left out' % missing[0].split('/')[-1]; continue
                f = '%s/patches/%s' % (HERE, file); before = git('write-tree', '--missing-ok').stdout.strip()
                if not git('apply', '--cached', f).returncode: result[file] = 'applies'
                elif not git('apply', '--cached', '--check', '-R', f).returncode or merged(change): result[file] = 'merged by LineageOS, dropped'
                elif not git('apply', '--cached', '--3way', f).returncode: result[file] = 'applies after a merge'
                elif conflict == 'drop': git('read-tree', before); result[file] = 'does not fit, left out'      # the patches before it stay
                else: raise Person('%s does not fit the official source any more' % file)
            diff = git('diff', '--cached', '--binary', 'FETCH_HEAD').stdout
            if diff: os.makedirs('%s/patches/%s' % (out, path)); open('%s/patches/%s/ours.patch' % (out, path), 'w').write(diff)
    return result


def merged(change):
    if change == '-': return False
    return json.loads(fetch('https://review.lineageos.org/changes/%s' % change).split(b'\n', 1)[1])['status'] == 'MERGED'


def mine(result, mk, official=()):
    """What is ours in this ROM, line by line. If the last good ROM had every line too, only LineageOS's own changes are new. A patch less is nothing new.
    The projects in WATCH count as well: calls and warnings hang on our patches there, and a change by LineageOS can spoil them although they still fit."""
    h = lambda text: hashlib.sha256(text.encode()).hexdigest()[:16]
    sign = ''.join(open(HERE + '/' + f).read() for f in ('sign.sh', 'recovery_keys.py', 'vendor_extra/spare.x509.pem')) + CFG['OTATOOLS_SHA256']      # the comparison looks at the unsigned ROM, so it cannot see this
    return ['LineageOS ' + CFG['VERSION'], 'product.mk ' + h(mk), 'extras.xml ' + h(open(HERE + '/extras.xml').read()), 'signing ' + h(sign)] + \
           ['%s %s %s' % (f, h(open(HERE + '/patches/' + f).read()), r) for f, r in sorted(result.items()) if r.startswith('applies')] + \
           ['%s at %s' % (p.get('path'), p.get('revision')[:12]) for p in official if p.get('path') in CFG['WATCH'].split(',')]


def prepare(day, out):
    b = next(x for x in builds() if x['build'] == day)
    if os.environ.get('ONLY_PATCHES') != '1': setup()
    os.makedirs(out + '/patches', exist_ok=True); root = manifest(b); result = patches(root, out); extra = additions(b); apps(extra); reachable(extra)
    ET.ElementTree(root).write(out + '/pinned.xml', 'UTF-8', True); ET.ElementTree(extra).write(out + '/extras.xml', 'UTF-8', True)
    shutil.copytree(HERE + '/vendor_extra', out + '/vendor_extra', dirs_exist_ok=True)
    owner, name = REPO.lower().split('/')[0], REPO.split('/')[1]
    mk = open(out + '/vendor_extra/product.mk').read().replace('@UPDATES@', 'https://%s.github.io/%s/%s.json' % (owner, name, CFG['DEVICE'])); open(out + '/vendor_extra/product.mk', 'w').write(mk)
    info = {'build': day, 'time': b['time'], 'patch_level': b['rom']['os_patch_level'], 'official_zip': b['rom']['url'], 'official_sha256': b['rom']['sha256'],
            'projects': sum(1 for _ in root.iter('project')), 'added': {p.get('path'): p.get('revision') for p in extra.iter('project')}, 'patches': result, 'newer': newer(extra), 'ours': mine(result, mk, root.iter('project'))}
    json.dump(info, open(out + '/plan.json', 'w'), indent=1); return info


def main():
    try:
        if sys.argv[1] in ('decide', 'may'):
            out = decide(os.environ.get('FORCE') == 'true', os.environ.get('GITHUB_SHA', 'none')[:12], time.time())
            if sys.argv[1] == 'may':
                if out['go'] != 'yes': raise Person(out['why'])
                if [out['build'], out['tag']] != [sys.argv[2], (sys.argv[3:] + [''])[0] or out['tag']]: raise Person('this run is outdated: a new one would build %s' % out['tag'])
                return 0
            if os.environ.get('GITHUB_OUTPUT'): open(os.environ['GITHUB_OUTPUT'], 'a').write(''.join('%s=%s\n' % x for x in out.items()))
        elif sys.argv[1] == 'offered':
            if sys.argv[2] not in [b['build'] for b in builds()]: raise Person('LineageOS does not offer the build of %s any more' % sys.argv[2])
            return 0
        else: out = prepare(sys.argv[2], sys.argv[3])
    except Person as e: print(e); return 4
    print(json.dumps(out, indent=1)); return 0


if __name__ == '__main__': sys.exit(main())
