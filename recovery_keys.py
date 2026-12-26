#!/usr/bin/env python3
"""recovery_keys.py RECOVERY.img LZ4   prints the SHA-256 of every certificate whose packages this recovery installs"""
import base64, hashlib, io, re, struct, subprocess, sys, zipfile

image = open(sys.argv[1], 'rb').read()
if image[:8] != b'ANDROID!': raise SystemExit('this is no recovery image')
kernel, _, ramdisk = struct.unpack_from('<3I', image, 8)
page, = struct.unpack_from('<I', image, 36)
start = page + (kernel + page - 1) // page * page
files = subprocess.run([sys.argv[2], '-dc'], input=image[start:start + ramdisk], capture_output=True, check=True).stdout
at = found = 0
while files[at:at + 6] == b'070701':      # one file after the other, in the cpio format
    head = [int(files[at + 6 + 8 * k:at + 14 + 8 * k], 16) for k in range(13)]
    name = files[at + 110:at + 109 + head[11]].decode(); data = (at + 110 + head[11] + 3) // 4 * 4
    if name.endswith('/otacerts.zip'):
        with zipfile.ZipFile(io.BytesIO(files[data:data + head[6]])) as certs:
            for m in certs.namelist():
                print(hashlib.sha256(base64.b64decode(re.sub(r'-----[^-]+-----|\s', '', certs.read(m).decode()))).hexdigest(), m); found += 1
    at = (data + head[6] + 3) // 4 * 4
if not found: raise SystemExit('no update keys found in the recovery')
