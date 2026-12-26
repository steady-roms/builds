#!/usr/bin/env python3
"""The update list that LineageOS's Updater app on the phone reads (docs/x1s.json, served by GitHub Pages).

  updates.py entry ROM.zip URL        prints the entry for one ROM; everything comes from the ZIP itself
  updates.py add LIST ENTRY.json      puts it on top, keeps the newest three, checks the list. Refuses a ROM from an older official build
  updates.py remove LIST FILENAME     takes one ROM out
  updates.py check LIST [DATE SDK]    what would a phone with a build of DATE (seconds) and Android level SDK do with each entry?

The rules in check() are those of the app's source (android_packages_apps_Updater: NetworkUpdate.kt, UpdatesRepository.kt,
UpdatesNetworkDataSource.kt). test/test.sh compares these files with the ones in the newest official build."""
import hashlib, json, os, sys, zipfile


def entry(rom, url):
    meta = dict(l.split('=', 1) for l in zipfile.ZipFile(rom).read('META-INF/com/android/metadata').decode().splitlines() if '=' in l)
    if meta['pre-device'] != 'x1s': raise SystemExit('this ROM is for ' + meta['pre-device'])
    h = hashlib.sha256()
    with open(rom, 'rb') as f:
        while (d := f.read(1 << 20)): h.update(d)
    name = os.path.basename(rom)
    return {'datetime': int(meta['post-timestamp']), 'type': 'unofficial', 'version': name.split('-')[1],
            'files': [{'filename': name, 'os_patch_level': meta['post-security-patch-level'], 'os_sdk_level': int(meta['post-sdk-level']),
                       'sha256': h.hexdigest(), 'size': os.path.getsize(rom), 'url': url}]}


def check(builds, date=0, sdk=0):
    """-> [(file name, reasons why the app hides it)]. Raises if the app could not read the list at all."""
    out = []
    for b in builds:
        f = b['files'][0]
        for where, key, kind in ((b, 'datetime', int), (b, 'type', str), (b, 'version', str), (f, 'filename', str), (f, 'sha256', str), (f, 'size', int), (f, 'url', str)):
            if type(where.get(key)) is not kind: raise SystemExit('the app cannot read a list without a correct "%s"' % key)
        why = []
        if b['datetime'] <= date: why.append('not newer than the build on the phone')
        if f.get('os_sdk_level', 0) < max(sdk, 1): why.append('os_sdk_level %s is too low or missing' % f.get('os_sdk_level'))
        if b['type'].lower() != 'unofficial': why.append('type %s' % b['type'])
        if not f['url'].startswith('https://'): why.append('no https')
        out.append((f['filename'], why))
    return out


def main():
    cmd, a = sys.argv[1], sys.argv[2:]
    if cmd == 'entry': print(json.dumps(entry(*a), indent=1)); return
    builds = json.load(open(a[0])) if os.path.exists(a[0]) else []
    if cmd == 'add':
        new = json.load(open(a[1])); builds = [b for b in builds if b['files'][0]['filename'] != new['files'][0]['filename']]
        if builds and new['datetime'] <= max(b['datetime'] for b in builds): raise SystemExit('older than the newest ROM in the list: phones would not take it')
        day = lambda b: b['files'][0]['filename'].split('-')[2]
        if builds and day(new) < max(day(b) for b in builds): raise SystemExit('made from an older official build than the newest ROM in the list: a step back for phones')      # brake: older source
        builds = [new] + builds[:2]
    elif cmd == 'remove': builds = [b for b in builds if b['files'][0]['filename'] != a[1]]
    result = check(builds, *(int(x) for x in a[1:3])) if cmd == 'check' else check(builds)
    for name, why in result: print(name, '-> hidden: ' + '; '.join(why) if why else '-> offered')
    if cmd != 'check':
        if any(why for _, why in result): raise SystemExit('the app would hide an entry')
        with open(a[0], 'w') as o: json.dump(builds, o, indent=1); o.write('\n')


if __name__ == '__main__': main()
