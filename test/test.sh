#!/bin/bash
# Tests that cost nothing.   test/test.sh        with stand-ins for Hetzner, GitHub and the server (a few minutes)
#                            test/test.sh live   the same, then against the real LineageOS, GitHub and Gerrit servers (reads only)
#   WORDS=FILE   also looks for the words in FILE (one pattern per line) in every file here. Keep that list outside this folder.
# Every brake is also taken out once: then its test has to fail, otherwise the test is worth nothing.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d) || exit 1; trap 'rm -rf "${T:?}"' EXIT; bad=0 count=0
export PYTHONDONTWRITEBYTECODE=1 REPO=ORG/x1s-rom GITHUB_SHA=0123456789abcdef0123456789abcdef01234567 GH_TOKEN=x HCLOUD_TOKEN=must-not-leave-this-pc
export HC_TIMEOUT=1 SSH_TIMEOUT=1 PAUSE=0 DOWN_TRIES=3 MAX_LOST=3 MINUTE=1 ONLINE_TRIES=2 GITHUB_ACTIONS='' RUNNER_TEMP=$T/r TMPDIR=$T
now=$(date +%s) S=0123456789ab D=20261218 TAG1=x1s-24.0-20261218-r1
say() { count=$((count + 1)); if [ "$1" = 0 ]; then echo "ok    $2"; else echo "FAIL  $2"; bad=$((bad + 1)); fi; }

n=0
fresh() {  # a new copy of this folder in $C, without its link to GitHub and with an empty update list, and an empty world for the stand-ins in $FAKE
    local w; w=$(mktemp -d -p "$T"); export C=$w/c FAKE=$w/f RUNNER_TEMP=$w/r; mkdir -p "$FAKE/root" "$RUNNER_TEMP/job/patches"; cp -r "$HERE" "$C"; rm -rf "${C:?}/.git" "$C/docs/last-good"; echo "[]" > "$C/docs/x1s.json"; touch "$FAKE"/{servers,ever,behave}
    printf 'starting|active\nRUNNING build|active\nOK|inactive\n' > "$FAKE/states"; sed -i 's/^MAX_WAIT_MIN=.*/MAX_WAIT_MIN=8/' "$C/config.sh"
    export BUILD_LIST=file://$FAKE/list.json UPDATES_URL=file://$C/docs/x1s.json; list 1797577828/24.0
    [ -z "${CUT:-}" ] || cut_out; export PATH=$C/test/fake:${PATH##*test/fake:}; }
list() { python3 - "$FAKE/list.json" "$@" <<'P'      # official builds as TIME/VERSION
import json, sys
json.dump([{'datetime': int(t), 'version': v, 'type': 'nightly', 'files': [{'filename': 'lineage-%s-x-nightly-x1s-signed.zip' % v, 'url': 'x', 'sha256': 'x'}, {'filename': 'build-manifest.xml', 'url': 'x', 'sha256': 'x'}]} for t, v in (x.split('/') for x in sys.argv[2:])], open(sys.argv[1], 'w'))
P
}
world() { python3 - "$FAKE/gh" "$@" <<'P'      # tags, and releases as TAG or draft:TAG:ASSET or old:TAG:ASSET (a draft of yesterday)
import json, os, sys
os.makedirs(sys.argv[1], exist_ok=True); refs = ['refs/tags/' + x for x in sys.argv[2:] if x.startswith(('started/', 'stop/'))]; rel = []
for x in sys.argv[2:]:
    if x.startswith(('x1s-', 'draft:', 'old:')):
        d, t, a = x.split(':') if x[0] != 'x' else ('', x, 'SHA256SUMS'); rel.append({'tag_name': t, 'draft': bool(d), 'published_at': '2026-12-18T00:00:00Z', 'assets': [{'name': a, 'created_at': '2026-12-18T00:00:00Z' if d == 'old' else '2099-01-01T00:00:00Z'}]})
json.dump({'refs': refs, 'releases': rel, 'issues': [], 'log': []}, open(sys.argv[1] + '/db.json', 'w'))
P
}
decide() { ( cd "$C"; GITHUB_OUTPUT='' python3 plan.py decide | jq -r '"\(.go) \(.tag) \(.ask)"' ); }
cut_out() { sed -i -E "$CUT" "$C/$CUT_FILE"; cmp -s "$C/$CUT_FILE" "$HERE/$CUT_FILE" && touch "$T/not-cut.$n"; }
brake() {  # NAME TEST FILE SED: the test passes, and fails once SED took the brake out
    local with without; n=$((n + 1)); CUT=''; ( $2 ) > "$T/log" 2>&1; with=$?; [ $with = 0 ] || tail -5 "$T/log" | sed 's/^/      /'
    export CUT=$4 CUT_FILE=$3; ( $2 ) > "$T/log" 2>&1; without=$?; CUT=''
    [ ! -e "$T/not-cut.$n" ] || echo "      nothing was cut out of $3"
    [ $with = 0 ] && [ $without != 0 ] && [ ! -e "$T/not-cut.$n" ]; say $? "brake: $1"; }
part() { python3 -c 'import sys, yaml; print(next(s["run"] for s in yaml.safe_load(open(sys.argv[1]))["jobs"][sys.argv[2]]["steps"] if s.get("name", "").startswith(sys.argv[3])))' "$C/.github/workflows/$1.yml" "$2" "$3"; }
job() { ( cd "$C" && BUILD=$D TAG=$TAG1 timeout 100 bash -e -c "$(part rom build "$1")" ); }      # runs the real text of the workflow
other() { ( cd "$C"; STATE_DIR=$RUNNER_TEMP/other ./server.sh down ); }                                             # job "delete", on another machine
flow() { job Server; code=$?; [ -n "${NO_DELETE_JOB:-}" ] || other; }
nothing_runs() { [ ! -s "$FAKE/servers" ]; }
starts() { grep -o '"refs/tags/started/[^"]*"' "$FAKE/gh/db.json" 2> /dev/null | wc -l; }
all_counted() { [ "$(wc -l < "$FAKE/ever")" -le "$(starts)" ]; }

echo "== the server and its brakes (stand-ins only: this shows the logic, not Hetzner)"
t_good() { fresh; mkdir -p "$FAKE/root/ccache"; head -c 90000 /dev/urandom > "$FAKE/root/ccache/x"; PIECE=20K flow
    [ "$(ls "$RUNNER_TEMP"/out/cache/ccache.tar.0* | wc -l)" -gt 4 ] && cat "$RUNNER_TEMP"/out/cache/ccache.tar.0* | tar -xOf - ccache/x | cmp - "$FAKE/root/ccache/x" || return 1
    [ $code = 0 ] && nothing_runs && [ "$(starts)" = 1 ] && [ -s "$RUNNER_TEMP/out/target_files.zip" ] && [ -e "$RUNNER_TEMP/built" ] && ! grep -rq "must-not" "$FAKE/ssh.log" "$FAKE/root"; }
( t_good ) > "$T/log" 2>&1; say $? "a normal build: result and compiler cache fetched in pieces, server deleted, one start counted, no token on the server"
! grep -q "must-not" "$T/log"; say $? "no token and no password in the log"
t_refuse() { fresh; echo "server-create * refuse" > "$FAKE/behave"; flow; [ $code = 0 ] && nothing_runs && [ "$(starts)" = 0 ] && [ ! -e "$RUNNER_TEMP/built" ]; }
( t_refuse ) > "$T/log" 2>&1; say $? "no server free anywhere: not an error, not counted as a try"
t_place() { fresh; echo "server-create 1 refuse" > "$FAKE/behave"; flow; [ $code = 0 ] && nothing_runs && [ "$(starts)" = 1 ]; }
( t_place ) > "$T/log" 2>&1; say $? "first place full: the second one is used"
# Every command goes wrong in every way. Whatever happens: no server stays unnoticed, and each one was counted.
failed=''; for cmd in server-list server-create server-ip server-delete ssh-key-create ssh-key-delete; do for how in fail hang lost late lie; do for nth in 1 2 '*'; do
    ( fresh; echo "$cmd $nth $how" > "$FAKE/behave"; job Server; code=$?; [ $code != 0 ] || nothing_runs || exit 1        # a server that stays must end red
      : > "$FAKE/behave"; other; nothing_runs && all_counted ) > "$T/log" 2>&1 || failed="$failed $cmd/$nth/$how"
done; done; done; [ -z "$failed" ]; say $? "90 failures (6 commands, 5 ways, first/second/every call): nothing left over, all counted$failed"

t_hang() { fresh; echo "server-list 1 hang" > "$FAKE/behave"; local a=$SECONDS; flow; [ $((SECONDS - a)) -lt 40 ] && nothing_runs; }
brake "a command that hangs is stopped" t_hang server.sh 's/timeout -k 5 "\$\{HC_TIMEOUT:-300\}" hcloud/hcloud/'
t_proof() { fresh; echo "server-delete 1 fail" > "$FAKE/behave"; NO_DELETE_JOB=1 flow; nothing_runs; }
brake "deleting goes on until the list shows that the server is gone" t_proof server.sh '/brake: proof/s/.*/return 0/'
t_blind() { fresh; echo "server-list 1 fail" > "$FAKE/behave"; NO_DELETE_JOB=1 flow; [ ! -s "$FAKE/ever" ]; }
brake "no start when the server list cannot be read" t_blind server.sh '/brake: blind/s/\|\|.*/|| true/'
t_second() { fresh; echo "1 other a=b 2026-01-01T00:00:00Z" > "$FAKE/servers"; NO_DELETE_JOB=1 flow; [ ! -s "$FAKE/ever" ]; }
brake "no second server" t_second server.sh '/brake: second/d'
t_rerun() { fresh; world $(for i in 1 2 3 4 5 6 7; do echo started/2026120$i/$now; done); NO_DELETE_JOB=1 FORCE=true flow; [ ! -s "$FAKE/ever" ] && [ $code = 1 ]; }
brake "\"Re-run failed jobs\" past the monthly limit starts no server" t_rerun server.sh '/brake: rerun/d'
t_count() { fresh; echo "git/refs " > "$FAKE/gh-down"; NO_DELETE_JOB=1 flow; [ ! -s "$FAKE/ever" ]; }
brake "no server when the start cannot be written down" t_count server.sh '/brake: count/s/\|\|.*/|| true/'
t_lost() { fresh; echo "server-create 1 lost" > "$FAKE/behave"; NO_DELETE_JOB=1 flow; nothing_runs && all_counted && [ $code != 0 ]; }
brake "server exists although the answer was lost: deleted and counted" t_lost server.sh '/brake: lost/s/.*/return 1/'
t_slow() { fresh; echo 'RUNNING build|active' > "$FAKE/states"; PAUSE=1 flow; [ $code = 1 ] && nothing_runs && grep -q "too slow" "$RUNNER_TEMP/out/failed"; }
brake "a build that never ends" t_slow server.sh '/brake: slow/d'
t_silent() { fresh; echo gone > "$FAKE/states"; flow; [ $code = 1 ] && nothing_runs && grep -q "does not answer" "$RUNNER_TEMP/out/failed"; }
brake "a server that does not answer any more" t_silent server.sh '/brake: silent/s/.*/continue/'
t_dead() { fresh; echo 'RUNNING build|failed' > "$FAKE/states"; flow; [ $code = 1 ] && nothing_runs && grep -q "died" "$RUNNER_TEMP/out/failed"; }
brake "the build program was killed" t_dead server.sh '/brake: dead/d'
t_ends() { fresh; mkdir "$FAKE/bin"; echo real > "$FAKE/states"; echo "RUNNING result" > "$FAKE/root/state"; printf '#!/bin/bash\necho OK > state; echo inactive; exit 3\n' > "$FAKE/bin/systemctl"; chmod +x "$FAKE/bin/systemctl"; flow; [ $code = 0 ] && nothing_runs && [ -e "$RUNNER_TEMP/built" ]; }
brake "a build that ends in the moment of the question is not taken for dead" t_ends server.sh "s/'systemctl is-active rom \|\| true; (cat state .*echo starting)'/'\1; systemctl is-active rom || true'/"
t_piece() { fresh; mkdir "$FAKE/root/ccache"; head -c 90000 /dev/urandom > "$FAKE/root/ccache/x"; echo 'ccache.tar.02' > "$FAKE/ssh-fail"; SSH_TIMEOUT=4 PIECE=20K flow; [ $code = 0 ] && nothing_runs && [ -e "$RUNNER_TEMP/built" ] && [ ! -e "$RUNNER_TEMP/out/cache" ]; }
( t_piece ) > "$T/log" 2>&1; say $? "a piece of the compiler cache cannot be fetched: no cache is saved, the ROM is"
t_late() { fresh; mkdir -p "$FAKE/root/ccache" "$RUNNER_TEMP/s" "$RUNNER_TEMP/out"; echo x > "$FAKE/root/ccache/x"; echo 192.0.2.7 > "$RUNNER_TEMP/s/ip"; echo $(($(date +%s) - $1 * 60)) > "$RUNNER_TEMP/s/created"; ( cd "$C"; STATE_DIR=$RUNNER_TEMP/s ./server.sh cache "$RUNNER_TEMP/out" none ); [ -e "$RUNNER_TEMP/out/cache/SHA256SUMS" ]; }
t_time() { t_late 280 && ! t_late 329; }
brake "after a very slow build the cache is left out, so that GitHub does not stop the job before the ROM is safe" t_time server.sh 's/\[ \$left -ge 600 \]/true/'
t_job() { fresh; python3 - "$C" <<'P'
import sys, yaml
w = lambda f: yaml.safe_load(open(sys.argv[1] + '/.github/workflows/' + f)); j = w('rom.yml')['jobs']; d = j['delete']
assert d['if'].startswith('always()') and 'build' in d['needs'] and any('server.sh down' in s.get('run', '') for s in d['steps'])
assert j['build']['timeout-minutes'] < 360 and all('timeout-minutes' in x for x in j.values())
s = w('sweep.yml'); assert s[True]['schedule'][0]['cron'].split()[1] == '*' and any('server.sh sweep' in x.get('run', '') for x in s['jobs']['sweep']['steps'])
y = w('try-free-machine.yml'); assert 'secrets.' not in str(y) and 'write' not in str(y['permissions']) + str(y['jobs']['try']['permissions'])
f = w('finish.yml')['jobs']; assert 'HCLOUD' not in str(f) + str(j['check']) and 'server.sh' not in str(f) and 'SIGNING_KEYS' not in str(j) + str({k: v for k, v in f.items() if k != 'sign'})
P
}
brake "the workflow deletes after success, error and time-out (read from the file, not run at GitHub)" t_job .github/workflows/rom.yml 's/always\(\) && //'
t_sweep() { fresh; { echo "11 rom-build purpose=rom-build $(date -u -d '-8 hours' +%FT%TZ)"; echo "12 rom-build purpose=rom-build $(date -u -d '-5 hours' +%FT%TZ)"; echo "13 other a=b $(date -u -d '-90 hours' +%FT%TZ)"; } > "$FAKE/servers"
    ( cd "$C"; ./server.sh sweep ); [ $? = 5 ] && [ "$(awk '{printf $1}' "$FAKE/servers")" = 1213 ]; }
brake "the sweeper deletes only build servers that are too old, and is red" t_sweep server.sh 's/^    elif age > float.*/    pass/'
t_runner() { fresh; echo 'RUNNING build|active' > "$FAKE/states"; export PAUSE=1; ( cd "$C"; STATE_DIR=$RUNNER_TEMP/rom-server; export STATE_DIR; ./server.sh up 20261218; exec setsid ./server.sh run "$RUNNER_TEMP/job" "$RUNNER_TEMP/out" ) & local p=$!; sleep 5
    kill -9 "$p"; [ -s "$FAKE/servers" ] || return 1; PAUSE=0 other; nothing_runs; }
( t_runner ) > "$T/log" 2>&1; say $? "GitHub's machine disappears in the middle: the other job deletes the server"

echo "== what to build and when"
is() { local r; fresh; list 1796974888/24.0 1797577828/24.0; world "${@:3}"; r=$(decide); [ "$r" = "$2" ]; say $? "$1 ($r)"; }
is "new official build" "yes x1s-24.0-$D-r1 "
is "already built" "no x1s-24.0-$D-r2 " x1s-24.0-$D-r1
is "the result is safe in a draft: do not pay again" "no x1s-24.0-$D-r2 " draft:x1s-24.0-$D-r1:unsigned.sha256
is "it lies there since yesterday: a person is told" "no x1s-24.0-$D-r2 yes" old:x1s-24.0-$D-r1:unsigned.sha256
is "a draft that was never filled does not count" "yes x1s-24.0-$D-r2 " draft:x1s-24.0-$D-r1:unsigned.00
is "r1 was deleted by hand: the name of r2 is not used again" "no x1s-24.0-$D-r3 " x1s-24.0-$D-r2
is "a compile error stops this state of the repository" "no x1s-24.0-$D-r1 " stop/$D/$S
is "after a correction it goes on" "yes x1s-24.0-$D-r1 " stop/$D/ffffffffffff
t_tries() { fresh; list 1797577828/24.0; world started/$D/$((now - 9)) started/$D/$((now - 5)); [ "$(decide)" = "no x1s-24.0-$D-r1 yes" ]; }
brake "at most two servers for one official build" t_tries plan.py '/# brake: tries/d'
t_month() { fresh; list 1797577828/24.0; world $(for i in 1 2 3 4 5 6 7; do echo started/2026120$i/$now; done); [ "$(FORCE=true decide)" = "no x1s-24.0-$D-r1 yes" ]; }
brake "at most seven servers a month, also with force" t_month plan.py '/# brake: month/s/.*/    elif False: pass/'
t_back() { fresh; list 1796974888/24.0; world x1s-24.0-$D-r1; [ "$(decide)" = "no x1s-24.0-20261211-r1 yes" ]; }
brake "LineageOS took back a build that we have made: no server for the older one, a person is told" t_back plan.py '/# brake: back/d'
fresh; list 1797577828/25.0; world; [ "$(decide)" = "no x1s-24.0-$D-r1 yes" ]; say $? "a new LineageOS version waits for a person"
fresh; echo '[]' > "$FAKE/list.json"; r=$(decide 2> /dev/null); [ -z "$r" ]; say $? "an empty or unreadable list is an error, not \"nothing new\""
t_second_try() { fresh; echo 'FAILED prepare|inactive' > "$FAKE/states"; flow; [ $code = 1 ] && nothing_runs && [ "$(decide)" = "yes x1s-24.0-$D-r1 " ]; }
( t_second_try ) > "$T/log" 2>&1; say $? "a failed download on the server gets its second try"
t_setup() { fresh; ready; [ "$(check)" = 1 ] && grep -q "unknown url type" "$FAKE/said" || return 1      # it gets past the set-up, and stops at the made-up official build
    ready; rm "$C/vendor_extra/spare.x509.pem"; [ "$(check)" = 4 ] || return 1
    ready; sed -i 's/^OTATOOLS_SHA256=.*/OTATOOLS_SHA256=fill-in/' "$C/config.sh"; [ "$(check)" = 4 ] || return 1
    ready; echo other > "$FAKE/otatools.zip"; gh release upload tools-1 "$FAKE/otatools.zip"; [ "$(check)" = 4 ] || return 1
    ready; gh release delete tools-1; [ "$(check)" = 4 ]; }
ready() { touch "$C/vendor_extra/spare.x509.pem"; echo tools > "$FAKE/otatools.zip"; gh release delete tools-1 2> /dev/null; gh release create tools-1; pin; }
pin() { gh release upload tools-1 "$FAKE/otatools.zip"; sed -i "s/^OTATOOLS_SHA256=.*/OTATOOLS_SHA256=$(sha256sum "$FAKE/otatools.zip" | cut -c-64)/" "$C/config.sh"; }
check() { ( cd "$C"; python3 plan.py prepare $D "$FAKE/plan" > "$FAKE/said" 2>&1; echo $? ); }
brake "no server before signing is set up: spare key, checksum of the tools, the tools themselves" t_setup plan.py "/ONLY_PATCHES'/d"
t_stop() { fresh; list 1797577828/24.0; world; echo 'FAILED build|inactive' > "$FAKE/states"; flow; [ $code = 1 ] && nothing_runs && [ "$(decide)" = "no x1s-24.0-$D-r1 " ] && grep -q "Build of $D failed: build" "$FAKE/gh/db.json"; }
brake "a compile error is not paid for twice, and a person is told" t_stop release.sh '/# brake: compile error/d'

t_left_out() {  # a small official source; the second of three patches does not fit any more
    fresh; local o=$FAKE/up/fb f; git init -q "$o"; git -C "$o" config uploadpack.allowFilter true; seq 9 > "$o/a"; seq 9 > "$o/b"; git -C "$o" add .; git -C "$o" -c user.name=t -c user.email=t@t commit -qm 1
    ( cd "$o"; for f in a b; do sed -i 's/^5$/ours/' $f; git diff $f > "$C/patches/$f"; git checkout -q $f; done; sed -E 's/^([-+ ])([0-9])$/\1moved \2/' "$C/patches/a" > "$C/patches/gone" )
    printf 'on fb a - drop\non fb gone - %s\non fb b - drop %s\n' "${1:-drop}" "${2:-a}" > "$C/patches.txt"
    ( cd "$C"; PAUSE=0 python3 - "$o" "${2:-a}" <<'P'
import subprocess, sys; sys.path.insert(0, '.')
import xml.etree.ElementTree as ET, plan
head = subprocess.run(['git', '-C', sys.argv[1], 'rev-parse', 'HEAD'], capture_output=True, text=True).stdout.strip()
try: r = plan.patches(ET.fromstring('<m><remote name="r" fetch="file://%s"/><project name="fb" path="fb" remote="r" revision="%s"/></m>' % (sys.argv[1][:-3], head)), 'out')
except plan.Person as e: print(e); sys.exit(4)
print(r); assert r == {'a': 'applies', 'gone': 'does not fit, left out', 'b': 'applies' if sys.argv[2] == 'a' else 'needs gone, left out'}
if sys.argv[2] != 'a': sys.exit(0 if open('out/patches/fb/ours.patch').read().count('+ours') == 1 else 1)
got = open('out/patches/fb/ours.patch').read(); assert got.count('+ours') == 2 and 'moved' not in got, got
assert [l.split()[0] for l in plan.mine(r, 'mk')] == ['LineageOS', 'product.mk', 'extras.xml', 'signing', 'a', 'b']
was = plan.mine(r, 'mk'); open('sign.sh', 'a').write('# changed\n'); new = set(plan.mine(r, 'mk')) - set(was); assert [l.split()[0] for l in new] == ['signing'], new
at = lambda rev: set(plan.mine(r, 'mk', ET.fromstring('<m><project path="frameworks/opt/telephony" revision="%s"/><project path="fb" revision="%s"/></m>' % (rev * 40, rev * 40)).iter('project')))
assert at('a') - at('b') == {'frameworks/opt/telephony at ' + 'a' * 12}, at('a') - at('b')
P
    ); }
brake "a patch that does not fit any more is left out, the ones before and after it stay" t_left_out plan.py "s/git\('read-tree', before\)/git('read-tree', 'FETCH_HEAD')/"
t_needs() { t_left_out drop gone; }
brake "a patch that needs another one never goes in without it" t_needs plan.py "/if missing: /d"
( t_left_out stop ) > "$T/log" 2>&1; [ $? = 4 ]; say $? "or stops the build, if patches.txt says so"

echo "== the steps on the server (real shell, git, ccache and gcc; stand-ins for repo, apt and Android's build)"
server_world() {  # $1: the step that fails; $2: folder that serves the compiler cache
    fresh; local b=$FAKE/bin r=$FAKE/root x; mkdir -p "$b" "$r/job/patches/frameworks/base"; printf '%s' "${1:-}" > "$FAKE/breaks"
    cp "$C/build.sh" "$C/config.sh" "$r/job/"; x=${2:-}; [[ $x != /* ]] || x=file://$x; echo "CACHE_URL=$x" > "$r/job/cache.env"; cp -r "$C/vendor_extra" "$r/job/"; echo '<manifest/>' | tee "$r/job/pinned.xml" > "$r/job/extras.xml"
    printf -- '--- a/f.c\n+++ b/f.c\n@@ -1 +1 @@\n-int old;\n+int patched;\n' > "$r/job/patches/frameworks/base/ours.patch"
    for x in sysctl fallocate chmod mkswap modprobe apt-get zramctl sleep; do printf '#!/bin/bash\n[ "$(cat %s/breaks)" != setup-%s ]\n' "$FAKE" $x > "$b/$x"; done; printf '#!/bin/bash\n[ "$1" != --show ]\n' > "$b/swapon"
    printf '#!/bin/bash\n[[ $1 == 600 ]] || exec /usr/bin/chmod "$@"\n' > "$b/chmod"
    cat > "$b/curl" <<P
#!/bin/bash
case \$* in *git-repo-downloads*) exec cp $FAKE/repo-tool "\${@: -2:1}" ;; *.apk*) ;; *) exec /usr/bin/curl "\$@" ;; esac
echo x >> $FAKE/apps; breaks=\$(cat $FAKE/breaks); good="APK \$*"; { [ "\$breaks" = app-always ] || [ "\$breaks \$(wc -l < $FAKE/apps)" = "app-once 1" ]; } && good='<html>503</html>'; echo "\$good" > "\$3"
P
    chmod +x "$b"/*; cp "${APPS:-$T/apps}/vendorsetup.sh" "$FAKE/"; [ -z "${APPS:-}" ] || install "$APPS/java" "$b/"
    cat > "$FAKE/repo-tool" <<'P'
#!/bin/bash
breaks=$(cat "$HOME/../breaks"); case "$*" in
    init*pinned*) [ "$breaks" != source-init ] ;;  init*) mkdir -p .repo/manifests ;;  manifest*) echo '<manifest/>' > "${@: -1}" ;;
    sync*) [ "$breaks" != source-sync ] && python3 -m json.tool .repo/.repo_fetchtimes.json > /dev/null || exit 1
        for p in frameworks/base external/openeuicc; do mkdir -p $p; git -C $p init -q; echo 'int old;' > $p/f.c; done; [ "$breaks" != patch ] || echo 'int moved;' > frameworks/base/f.c
        mkdir -p vendor/partner_gms/{FDroid,FDroidPrivilegedExtension,GmsCore,FakeStore,GsfProxy} prebuilts/sdk/tools/linux/lib; touch prebuilts/sdk/tools/linux/lib/apksigner.jar; cp "$HOME/../vendorsetup.sh" vendor/partner_gms/
        for i in vendor/partner_gms/*/; do echo 1 > $i.version_code; done; echo 1 > vendor/partner_gms/.microg_release
        mkdir -p build/soong/ui/build src; printf 'func x() {\n\tinvocationEnv := make(map[string]string)\n}\n' > build/soong/ui/build/soong.go; for i in 1 2 3 4; do printf '#include "h.h"\nint f%s(void) { return N + %s; }\n' $i $i > src/$i.c; done; echo '#define N 1' > src/h.h; [ "$breaks" != changed ] || echo 'int extra;' >> src/2.c
        cat > build/envsetup.sh <<'Q'
breaks=$(cat "$HOME/../breaks"); [ "$breaks" != prepare-exit ] || exit 1; gettop() { pwd; }; . vendor/partner_gms/vendorsetup.sh
breakfast() { [ "$breaks" != slow ] || /usr/bin/sleep 2; [ "$breaks" != prepare ] && [ "$1" = x1s ]; }
m() { env > "$HOME/env"; [ -z "$(find out -type f ! -path "*/thinlto-cache/*" 2> /dev/null)" ] || return 1; mkdir -p out/soong/thinlto-cache; cat out/soong/thinlto-cache/used > /dev/null 2>&1 || echo linked > out/soong/thinlto-cache/used; echo "error: the reason" > out/error.log; grep -q patched frameworks/base/f.c && grep -q OpenEUICC vendor/extra/product.mk || return 1; [ "$breaks" != build ] || return 1
      for i in 1 2 3 4; do CCACHE_BASEDIR=/ CCACHE_COMPILERCHECK=content CCACHE_SLOPPINESS=time_macros,include_file_mtime,file_macro $CCACHE_EXEC gcc -fprofile-list=a/b.list -DS="\"a  b\"" -c -o out/$i.o src/$i.c || return 1; done      # gcc stops at that option if it gets it
      local d=out/target/product/x1s/obj/PACKAGING/target_files_intermediates; mkdir -p $d META; echo x > META/misc_info.txt; [ "$breaks" = result ] || zip -q $d/lineage_x1s-target_files.zip META/misc_info.txt; }
Q
        ;; esac
P
    ( cd "$r"; env -i PATH="$b:/usr/bin:/bin:/usr/sbin" TRIES=2 timeout 100 bash job/build.sh ); [ $? != 124 ] || echo HANGS > "$r/state"; }
mkdir "$T/apps"; cat > "$T/apps/vendorsetup.sh" <<'P'      # what matters of the microG project's script; "live" takes the real one
set -e
load() { local a=vendor/partner_gms/$1/$1.apk; [ -f $a ] || curl -L --output $a https://f-droid.org/repo/$1.apk; grep -q ^APK $a || { echo "ERROR: signature mismatch for $1"; return 1; }; }
load FDroid; load GmsCore; set +e
P
wrong=''; for x in app-always:prepare setup-apt-get:setup setup-fallocate:setup source-init:source source-sync:source patch:patch prepare:prepare prepare-exit:prepare build:build result:result; do
    server_world ${x%:*}; [ "$(cat "$FAKE/root/state")" = "FAILED ${x#*:}" ] || wrong="$wrong $x=$(cat "$FAKE/root/state")"; done
[ -z "$wrong" ]; say $? "each step fails once: always ends with FAILED and the right step$wrong"
t_app() { server_world app-once; [ "$(cat "$FAKE/root/state")" = OK ] && ! grep -rq html "$FAKE/root/los/vendor/partner_gms" || return 1; server_world app-always; [ "$(cat "$FAKE/root/state")" = "FAILED prepare" ]; }
brake "an error page instead of an app: loaded again, and never taken for a compile error" t_app build.sh 's/^    \( set \+u; (.*envsetup.sh); breakfast "\$DEVICE" \); rc=\$\?/    ( set +u; \1 \&\& breakfast "$DEVICE" ) || exit 1; rc=0/'
server_world ''; W=$FAKE/root; [ "$(cat "$W/state")" = OK ] && (cd "$W/result" && sha256sum -c --quiet target_files.sha256) && [ ! -e "$W/result/hit" ]; say $? "a good build without a saved cache"
! grep -qiE "token|secret|must-not" "$W/env"; say $? "nothing secret in the build's environment"
pack() { keep=$(mktemp -d -p "$T"); (cd "$keep" && tar -C "$W" -cf - ccache | split -b "${P:-9000}" -d - ccache.tar. && sha256sum ccache.tar.* > SHA256SUMS); }
hits() { echo "$(cat "$FAKE/root/state") $(cat "$FAKE/root/result/hit" 2> /dev/null || echo none)"; }
pack; server_world '' "$keep"; [ "$(hits)" = "OK 100" ]; say $? "real ccache in $(ls "$keep" | grep -c tar) pieces, unpacked on an empty machine, sources with new times: $(hits)"
lto() { tar -I zstd -$1 "$W/ccache/thinlto-cache.tar.zst"; }; [ "$(lto tf | grep -c used)" = 1 ] && grep -q '"GOGC"\] = "40"' "$FAKE/root/los/build/soong/ui/build/soong.go"; say $? "the linker's cache is kept with the compiler's, and the analysis gets its memory setting"
x=$(mktemp -d -p "$T"); mkdir $x/thinlto-cache; echo old > $x/thinlto-cache/unneeded; echo mine > $x/thinlto-cache/used; tar -C $x -I zstd -cf "$W/ccache/thinlto-cache.tar.zst" thinlto-cache; pack; server_world slow "$keep"; W=$FAKE/root
[ "$(hits) $(lto xOf)" = "OK 100 mine" ]; say $? "the linker's cache comes back; what this build did not need is thrown away"
rm "$W/ccache/thinlto-cache.tar.zst"; pack; server_world '' "$keep"; W=$FAKE/root; [ "$(hits)" = "OK none" ] && [ "$(lto tf | grep -c used)" = 1 ]; say $? "a saved cache without the linker's part counts as none, so that a new one is saved"
cat > "$T/breaks.py" <<'P'      # a web server that breaks off the first transfer of every file in the middle
import http.server, os, sys
seen = set()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        data = open(sys.argv[1] + self.path, 'rb').read(); self.send_response(200); self.send_header('Content-Length', str(len(data))); self.end_headers()
        self.wfile.write(data if self.path in seen else data[:len(data) // 2]); seen.add(self.path)
    def log_message(self, *a): pass
s = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H); open(sys.argv[2], 'w').write(str(s.server_port)); s.serve_forever()
P
P=900000 pack; python3 "$T/breaks.py" "$keep" "$T/port" & x=$!; until [ -s "$T/port" ]; do sleep 0.1; done; server_world '' "http://127.0.0.1:$(cat "$T/port")"; kill $x; [ "$(hits)" = "OK 100" ]; say $? "every transfer of the cache breaks off once: loaded again: $(hits)"
server_world changed "$keep"; [ "$(hits)" = "OK 75" ]; say $? "one of four source files changed: $(hits)"
mv "$keep/ccache.tar.01" "$keep/gone"; server_world '' "$keep"; [ "$(hits)" = "OK none" ]; say $? "a piece is missing: builds without the cache"
pack; echo damaged >> "$keep/ccache.tar.00"; server_world '' "$keep"; [ "$(hits)" = "OK none" ]; say $? "a piece is damaged: builds without the cache"
W=$(sed -n '/^wanted()/,/ \]; }/p' "$HERE/server.sh"); w() { ( eval "$W"; wanted "$@" ) && echo yes || echo no; }
[ "$(w none none 5; w none 3 5; w 60 3 5; w 99 3 50; w 97 3 50; w 99 15 10; w 99 15 5; w 99 29 1)" = "$(printf '%s\n' yes yes yes no yes yes no yes)" ]; say $? "the cache is saved after a build without one, below 90 % hits, or when it is older or worse and time is left"

echo "== GitHub: hand over, publish, withdraw (stand-in for GitHub)"
rel() { ( cd "$C"; ./release.sh "$@" ); }
rom_zip() { python3 - "$1" "$2" "${3:-x1s}" <<'P'
import sys, zipfile
zipfile.ZipFile(sys.argv[1], 'w').writestr('META-INF/com/android/metadata', 'post-security-patch-level=2026-12-01\npost-sdk-level=37\npost-timestamp=%s\npre-device=%s\n' % (sys.argv[2], sys.argv[3]))
P
}
stage() {  # a signed ROM in the draft TAG, made at TIME, with our parts "A B", and so many differences that nobody expected -> its files in $s
    local n=lineage-24.0-${1#x1s-24.0-}-UNOFFICIAL-x1s.zip; s=$(mktemp -d -p "$T"); rom_zip "$s/$n" "$2"; (cd "$C" && python3 updates.py entry "$s/$n" "https://github.com/$REPO/releases/download/$1/$n" > "$s/update.json"); printf 'files\nNOT expected: %s\n' "${4:-0}" > "$s/differences.txt"
    (cd "$s" && sha256sum ./*.zip | sed 's#\./##' > SHA256SUMS); echo "{\"ours\": [\"${3// /\", \"}\"], \"build\": \"$1\", \"patch_level\": \"2026-12-01\", \"patches\": {\"a/b.patch\": \"${LEFT:-applies}\"}}" > "$s/plan.json"
    head -c 700000 /dev/urandom > "$T/big"; PIECE=100K rel put "$1" "$T/big" && rel add "$1" "$s"/*; }
with_git() { fresh; origin=$FAKE/origin.git; git init -q --bare "$origin"; git -C "$C" init -q; git -C "$C" remote add origin "$origin"; git -C "$C" config push.autoSetupRemote true
    [ "$(git -C "$C" remote get-url --push origin)" = "$origin" ] || { echo "FAIL  a test would push to a real repository"; kill $$; exit 1; }; }
listed() { jq -r '[.[].files[0].filename | split("-")[2]] | join(" ")' "$C/docs/x1s.json"; }
with_git; g=$(mktemp -d -p "$T"); { stage r1 1000 A && rel get r1 big "$g" && cmp "$T/big" "$g/big"; } > "$T/log" 2>&1; say $? "a large file goes through a draft in pieces and comes back the same"
( fresh; echo 'release create' > "$FAKE/gh-once"; stage r1 1000 A && [ ! -e "$FAKE/gh-once" ] && jq -e '.releases[0].assets | length > 5' "$FAKE/gh/db.json" ) > "$T/log" 2>&1; say $? "GitHub refuses the draft once: tried again, the paid ROM is not lost"
rel publish r1 "$s" ok > "$T/log" 2>&1; [ "$(listed)" = "" ] && jq -e '.releases[0] | .prerelease and (.draft | not) and all(.assets[]; .name | startswith("unsigned") | not)' "$FAKE/gh/db.json" > /dev/null && grep -q "Emergency calls: never tested" "$FAKE/gh/r1/NOTES"; say $? "first ROM: test release only, phones do not see it, unsigned files removed"
rel release r1 > "$T/log" 2>&1; [ "$(listed)" = r1 ] && [ "$(cat "$C/docs/last-good")" = A ] && [ -n "$(git -C "$origin" log --all --oneline)" ]; say $? "the button puts it into the list and pushes the list"
rm "$FAKE/gh/r1/"*.zip; jq '(.releases[] | select(.tag_name == "r1") | .assets) |= map(select(.name | endswith(".zip") | not))' "$FAKE/gh/db.json" > "$FAKE/db" && cp "$FAKE/db" "$FAKE/gh/db.json"
! rel release r1 > "$T/log" 2>&1; say $? "a ROM whose file was taken away cannot be offered again"
fresh; echo old > "$FAKE/web"; stage r1 1000 A > "$T/log" 2>&1; git init -q --bare "$FAKE/o"; git -C "$C" init -q; git -C "$C" remote add origin "$FAKE/o"; git -C "$C" config push.autoSetupRemote true
! UPDATES_URL=file://$FAKE/web rel release r1 > "$T/log" 2>&1 && grep -q "still shows the old list" "$T/log"; say $? "the new list does not appear at the address that phones ask: red"
W1=x1s-24.0-20261218-r1 W2=x1s-24.0-20261225-r1
week() { with_git; sed -i "s/^AUTO_RELEASE=.*/AUTO_RELEASE=${1:-yes}/; s/^WAIT_DAYS=.*/WAIT_DAYS=3/" "$C/config.sh"; printf 'A\nB\n' > "$C/docs/last-good"; list 1797577828/24.0 1798178126/24.0; }      # the last good ROM had A and B from us
new() { stage "$@"; rel publish "$1" "$s" "$([ "${4:-0}" = 0 ] && echo ok || echo no)"; [ -z "$(listed)" ]; }      # one more test release; phones do not see it
later() { local f=$FAKE/gh/db.json; jq --arg t "$(date -u -d "-$1 days" +%FT%TZ)" '.releases[].published_at = $t' "$f" > "$FAKE/db" && cp "$FAKE/db" "$f"; }      # all of them came out so many days ago
told() { jq -r '.issues[]' "$FAKE/gh/db.json" | grep -q "$1"; }
t_wait() { week; new $W1 1000 "A B" && ! told waits && grep -q "by itself 3 days after" "$FAKE/gh/$W1/NOTES" || return 1; rel auto; [ -z "$(listed)" ] || return 1; later 2; rel auto; [ -z "$(listed)" ] || return 1
    later 4; rel auto; [ "$(listed)" = 20261218 ] && [ "$(git -C "$origin" log --all --oneline | wc -l)" = 1 ] && [ -z "$(rel auto)" ]; }
brake "nothing new from us and only expected differences: goes to the phones by itself, but only after three days" t_wait release.sh 's/ < now - \$WAIT_DAYS \* 86400/ < now + 9/'
t_off() { week no; new $W1 1000 "A B"; later 9; rel auto; [ -z "$(listed)" ] && told "$W1 waits"; }
brake "AUTO_RELEASE=no: every ROM waits for a person" t_off release.sh 's/^(    local day tag.*)\[ "\$AUTO_RELEASE" = yes \] \|\| return 0/\1/; s/^    if \[ "\$AUTO_RELEASE.*gate: switched on/    if false; then :/'
t_new() { week; new $W1 1000 "A C"; later 9; rel auto; [ -z "$(listed)" ] && told "$W1 waits"; }
brake "something new from us waits for a person, who is told" t_new release.sh 's/^    elif \[ -n "\$new" \].*/    fi; }/'
t_differs() { week; new $W1 1000 "A B" 1; later 9; rel auto; [ -z "$(listed)" ] && told "$W1 waits"; }
brake "a difference that nobody expected waits for a person, who is told" t_differs release.sh '/# gate: compared/d'
t_taken_back() { week; new $W1 1000 "A B"; list 1798178126/24.0; later 4; rel auto; [ -z "$(listed)" ] && told "LineageOS took back" || return 1; echo '[]' > "$FAKE/list.json"; ! rel auto && [ -z "$(listed)" ]; }
brake "LineageOS took its build back while ours waited, or its list cannot be read: not released" t_taken_back release.sh '/# gate: still official/s/case \$code in/case 0 in/'
t_stopped() { week; new $W1 1000 "A B"; rel pull $W1; later 9; rel auto; [ -z "$(listed)" ] || return 1; new $W2 2000 "A B"; later 9; rel auto; [ -z "$(listed)" ] && told "$W2 waits"; }
brake "a person stops a test release that waits: it never comes, and the next one needs a person" t_stopped release.sh 's/rm -f "\$HERE\/docs\/last-good"; //'
( week; new $W1 1000 "A B"; rel release $W1; stage $W2 2000 "A B"; rel publish $W2 "$s" ok; ! told waits && rel pull $W1; later 9; rel auto; [ -z "$(listed)" ] && told "$W2 waits" ) > "$T/log" 2>&1; say $? "a ROM on the phones is withdrawn while the next one waits: that one stays, and a person is told now"
( week; LEFT="does not fit, left out"; new $W1 1000 A && told "Left out.*b.patch"; later 4; rel auto; [ "$(listed)" = 20261218 ] && told "Left out" ) > "$T/log" 2>&1; say $? "a patch was left out: a person is told, but the security update does not wait for that"
( week; new $W1 1000 "A B"; later 4; mv "$origin" "$origin.away"; ! rel auto && jq -e '.releases[0].prerelease' "$FAKE/gh/db.json" || exit 1      # the next look starts with a new copy, in which nothing is saved yet
  mv "$origin.away" "$origin"; echo "[]" > "$C/docs/x1s.json"; printf 'A\nB\n' > "$C/docs/last-good"; rel auto; [ "$(listed)" = 20261218 ] ) > "$T/log" 2>&1; say $? "the list could not be saved at GitHub: the next look finds the same ROM again"
( week no; new $W1 1000 "A B"; for x in "Build of 20261218 failed: server" "Phones get no new ROM. The newest one is from: 2026-12-01" "Left out, x" "Build of 20261225 failed: build"; do rel ask "$x"; done; rel release $W1; [ "$(jq -c .issues "$FAKE/gh/db.json")" = '["Left out, x","Build of 20261225 failed: build"]' ] ) > "$T/log" 2>&1; say $? "a new ROM is out: what was said about it is closed, the rest stays open"
t_older() { week; new $W2 1000 "A B"; rel release $W2; stage $W1 2000 "A B"; ! rel release $W1 && [ "$(listed)" = 20261225 ]; }
brake "a ROM from an older official build is never offered after a newer one, even if it was compiled later" t_older updates.py '/# brake: older source/d'
( week; new $W2 1000 "A B"; rel release $W2; stage $W1 2000 "A B"; rel publish $W1 "$s" ok; later 9; rel auto && [ "$(listed)" = 20261225 ] ) > "$T/log" 2>&1; say $? "and does not go out by itself either"
t_stale() { with_git; new $W1 $((now - $1 * 86400)) A; rel release $W1; rel stale; told "Phones get no new ROM"; }
t_silence() { t_stale 15 && ! t_stale 13 && { fresh; rel stale; told "is from: never"; }; }
brake "phones without a new ROM for two weeks: a person is told, whatever the cause" t_silence release.sh 's/^stale\(\) \{.*/stale() { return 0/'
t_jobs() { week; new $W1 1000 "A B"; later 4; python3 - "$C" <<'P' || return 1
import sys, yaml
j = yaml.safe_load(open(sys.argv[1] + '/.github/workflows/rom.yml'))['jobs']; w, r = j['waited'], j['release']
assert 'needs' not in w and r['needs'] == 'waited' and r['if'] == "needs.waited.outputs.tag != ''" and r['concurrency']['group'] == 'list'
assert w['outputs']['tag'] == '${{ steps.due.outputs.tag }}' and [s['id'] for s in w['steps'] if 'release.sh due' in s.get('run', '')] == ['due']
P
    ( cd "$C"; GITHUB_OUTPUT=$FAKE/out bash -e -c "$(part rom waited 'May a test')" ); [ "$(cat "$FAKE/out")" = "tag=$W1" ] && [ -z "$(listed)" ] || return 1
    ( cd "$C"; bash -e -c "$(part rom release Release)" ); [ "$(listed)" = 20261218 ]; }
brake "the workflow does that every three hours (its real text)" t_jobs .github/workflows/rom.yml 's/release\.sh auto/release.sh due/'
t_digest() { fresh; stage r5 5000 A || return 1; jq '(.releases[0].assets[] | select(.name | endswith(".zip")) | .digest) = "sha256:0"' "$FAKE/gh/db.json" > "$FAKE/db" && cp "$FAKE/db" "$FAKE/gh/db.json"; ! rel publish r5 "$s" ok; }
brake "GitHub must have exactly the file that was signed" t_digest release.sh 's/^    while read -r sum name.*/    :/'
( t_wait && rel pull $W1 && [ "$(listed)" = "" ] && [ ! -e "$C/docs/last-good" ] ) > "$T/log" 2>&1; say $? "a withdrawn ROM leaves the list, and the next one waits for a person"
t_two() { with_git; stage r6 6000 A; rom_zip "$FAKE/lineage-24.0-r7-UNOFFICIAL-x1s.zip" 7000; rel add r6 "$FAKE/lineage-24.0-r7-UNOFFICIAL-x1s.zip"; ! rel publish r6 "$s" ok; }
brake "a release with two ROMs is not published" t_two release.sh '/more than one ZIP/d'
( t_two; jq '.releases[0].draft = false' "$FAKE/gh/db.json" > "$FAKE/db" && cp "$FAKE/db" "$FAKE/gh/db.json"; rel release r6 && [ "$(listed)" = r6 ] && rel pull r6 && [ "$(listed)" = "" ] && ! grep -q '"name": "[^"]*zip"' "$FAKE/gh/db.json" ) > "$T/log" 2>&1; say $? "and withdrawing works even then"
( with_git; stage r8 8000 A; rel publish r8 "$s" ok; rel pull r8 ) > "$T/log" 2>&1; say $? "a test release that never was in the list can be withdrawn too"

# From the server's result to the test release, with the real text of both workflows. Stand-ins: server, GitHub, sign.sh, check_rom.py
finished() {  # one paid build is done and handed over
    with_git; ready; git -C "$C" checkout -qB main; mkdir -p "$FAKE/bin" "$FAKE/lib64"; touch "$FAKE/bin/a" "$FAKE/lib64/a"; (cd "$FAKE" && rm otatools.zip && zip -qr otatools.zip bin lib64); pin; echo rom > "$FAKE/official.zip"
    echo "{\"build\": \"$D\", \"patch_level\": \"2026-12-01\", \"ours\": [\"A\"], \"patches\": {}, \"newer\": [\"vendor/partner_gms\"], \"official_zip\": \"file://$FAKE/official.zip\", \"official_sha256\": \"$(sha256sum "$FAKE/official.zip" | cut -c-64)\"}" > "$RUNNER_TEMP/job/plan.json"; job Server; }
hand() { PIECE=3 job Hand; }
asset() { jq -r --arg t $TAG1 '.releases[] | select(.tag_name == $t) | .assets[].name' "$FAKE/gh/db.json" 2> /dev/null; }
t_cut() { local n; for n in 0 1 2 3 4; do      # the connection to GitHub ends after n uploads
        finished; echo "$n" > "$FAKE/gh-uploads"; ! hand || return 1; case $(decide) in yes*) ;; *) [ "$(asset | grep -cxE 'plan.json|plan.tar.gz|build-manifest.xml')" = 3 ] || return 1 ;; esac
    done; finished; hand && [[ "$(decide)" == "no "* ]] && jq -e '.workflows == ["finish.yml ORG/x1s-rom -f tag='$TAG1'"]' "$FAKE/gh/db.json"; }
brake "the hand-over is cut off anywhere: only a complete result counts as built" t_cut release.sh 's/; upload "\$1" "\$\{@:3\}"$//; s/^(    for f in "\$d"\/unsigned.*done); rm -r.*/\1; upload "$1" "${@:3}"; rm -r "$d"; }/'
t_kept() { finished; echo "workflow run" > "$FAKE/gh-down"; ! hand || return 1; : > "$FAKE/ssh.log"; FORCE=true flow; [ "$(wc -l < "$FAKE/ever")" = 1 ] && [ $code = 1 ]; }
brake "the result is safe, then the run is repeated, even with force: no second server" t_kept server.sh '/brake: rerun/d'
t_stays() { fresh; echo "server-delete * fail" > "$FAKE/behave"; ! job Server && [ -e "$RUNNER_TEMP/built" ]; }
( t_stays ) > "$T/log" 2>&1; say $? "the server cannot be deleted: red, but the paid ROM is still handed over"
t_hangs() { fresh; echo "server-delete * hang" > "$FAKE/behave"; local a=$SECONDS; ! HC_TIMEOUT=30 DOWN_LIMIT=2 job Server && [ -e "$RUNNER_TEMP/built" ] && [ $((SECONDS - a)) -lt 25 ]; }
brake "Hetzner hangs while deleting: the paid ROM does not wait for it" t_hangs .github/workflows/rom.yml 's/timeout -k 5 "\$\{DOWN_LIMIT:-900\}" //'
finish() { local w; w=$(mktemp -d -p "$T"); ln -s "$C" "$w/rom"; ( export TAG=$TAG1 RUNNER_TEMP=$w GITHUB_OUTPUT=$w/o SIGNING_KEYS; SIGNING_KEYS=$(tar -C "$C/docs" -cJf - . | base64 -w0); cd "$w" && bash -e -c "$(part finish sign Sign)" && cd "$C" && bash -e -c "$(part finish compare Compare)" \
        && bash -e -c "$(part finish publish Publish | sed "s/\\\${{[^}]*}}/$(sed 's/.*=//' "$w/o")/")" ); }
stand_ins() { printf '#!/bin/bash\nset -e; . "$(dirname "$0")/config.sh"; echo "$OTATOOLS_SHA256  $2" | sha256sum -c --quiet; ls "$3" > /dev/null; [ -z "${GH_TOKEN:-}" ]; cp %s/signed.zip "$4/$5"; touch "$4/boot.img"; cd "$4"; sha256sum "$5" boot.img > SHA256SUMS\n' "$FAKE" > "$C/sign.sh"
    rom_zip "$FAKE/signed.zip" 1798000000; printf 'import sys; open(sys.argv[4], "w").write("differences"); sys.exit(3)\n' > "$C/check_rom.py"; }
t_finish() { finished; hand; stand_ins; right=$(grep ^OTATOOLS "$C/config.sh"); sed -i 's/^OTATOOLS_SHA256=.*/OTATOOLS_SHA256=wrong/' "$C/config.sh"; ! finish || return 1; asset | grep -q '^unsigned' || return 1
    sed -i "s/^OTATOOLS_SHA256=.*/$right/" "$C/config.sh"; finish || return 1; [ "$(wc -l < "$FAKE/ever")" = 1 ] && ! asset | grep -q '^unsigned' && asset | grep -qx "lineage-24.0-$D-UNOFFICIAL-x1s-r1.zip" && asset | grep -qx differences.txt \
        && jq -e '.releases[] | select(.tag_name == "'$TAG1'") | .prerelease and (.draft | not)' "$FAKE/gh/db.json" && grep -q "newer source.*partner_gms" "$FAKE/gh/$TAG1/NOTES"; }
( t_finish ) > "$T/log" 2>&1; say $? "signing failed, the repository was corrected, \"Finish\" again: test release is there, and no second server was paid"
fresh; cc=$(mktemp -d -p "$T"); for i in 0 1; do head -c 9000 /dev/urandom > "$cc/ccache.tar.0$i"; done; (cd "$cc"; sha256sum ccache.tar.* > SHA256SUMS); rel cache-put "$cc" > "$T/log" 2>&1
[[ "$(rel cache-find)" =~ ^https://github.com/ORG/x1s-rom/releases/download/ccache-[0-9-]+\ 0$ ]]; say $? "the saved cache is found again, with its age"

echo "== the update list, by the rules of the Updater app's source"
u() { python3 "$HERE/updates.py" "$@"; }; cd "$(mktemp -d -p "$T")" || exit 1; rom=lineage-24.0-20261225-UNOFFICIAL-x1s.zip old=lineage-24.0-20260101-UNOFFICIAL-x1s.zip
rom_zip $rom 1798000000; u entry $rom https://github.com/x > e.json; u add l.json e.json > /dev/null
[ "$(u check l.json 1797577828 37)" = "$rom -> offered" ]; say $? "offered to a phone with last week's ROM"
[[ "$(u check l.json 1798000000 37)" == *"not newer"* && "$(u check l.json 1 38)" == *os_sdk_level* ]]; say $? "hidden from a phone that has it, or has a newer Android"
for x in 'del(.[0].files[0].os_sdk_level)' '.[0].type = "nightly"'; do jq "$x" l.json > m.json; [[ "$(u check m.json 1 37)" == *hidden* ]]; say $? "hidden with $x"; done
for x in 'del(.[0].files[0].sha256)' '.[0].files[0].size = "1"'; do jq "$x" l.json > m.json; ! u check m.json 1 37 > /dev/null 2>&1; say $? "the app could not read the list with $x"; done
u add l.json e.json > /dev/null; [ "$(jq length l.json)" = 1 ]; say $? "the same ROM is not listed twice"
rom_zip $old 5; u entry $old https://github.com/x > old.json; ! u add l.json old.json 2> /dev/null; say $? "an older ROM cannot go on top"
rom_zip wrong-24.0-1-x.zip 5 z3s; ! u entry wrong-24.0-1-x.zip https://x > /dev/null 2>&1; say $? "a ROM for another phone is refused"

echo "== signing: which tools run next to the keys (stand-in tools; the real signing test is separate)"
sign_world() { fresh; z=$FAKE/z; mkdir -p "$z/bin" "$z/META" "$FAKE/keys"; printf '#!/bin/bash\necho ran > %s/ran; (: > /dev/tcp/1.1.1.1/443) 2> /dev/null && echo online >> %s/ran; exit 1\n' "$FAKE" "$FAKE" > "$z/bin/sign_target_files_apks"; chmod +x "$z/bin/"*
    echo avb_vbmeta_key_path=x > "$z/META/misc_info.txt"; echo 'name="com.android.x.apex" private_key="t.pem"' > "$z/META/apexkeys.txt"; (cd "$z" && zip -qr "$FAKE/tools.zip" bin && zip -qr "$FAKE/tf.zip" META); }
sign() { "$C/sign.sh" "$FAKE/tf.zip" "$FAKE/tools.zip" "$FAKE/keys" "$FAKE/out" x.zip; }
t_tools() { sign_world; sign; [ ! -e "$FAKE/ran" ]; }
brake "tools that are not the pinned ones never run" t_tools sign.sh '/sha256sum -c/d'
t_offline() { sign_world; sed -i "s/^OTATOOLS_SHA256=.*/OTATOOLS_SHA256=$(sha256sum "$FAKE/tools.zip" | cut -c-64)/" "$C/config.sh"; sign; [ "$(cat "$FAKE/ran")" = ran ]; }
if (: > /dev/tcp/1.1.1.1/443) 2> /dev/null; then brake "no network while signing" t_offline sign.sh '/^if unshare/,/^else offline/c offline() { "$@"; }
/the network is still on/d'; else echo "--    no network here: the test \"no network while signing\" would prove nothing"; fi

# The stand-in for the signing tool does what the real one does: a finished recovery in BOOTABLE_IMAGES is kept, with the keys it was built with
key_world() { sign_world; openssl req -x509 -newkey rsa:2048 -nodes -keyout /dev/null -out "$FAKE/keys/releasekey.x509.pem" -subj /CN=t 2> /dev/null; openssl req -x509 -newkey rsa:2048 -nodes -keyout /dev/null -out "$FAKE/testkey.x509.pem" -subj /CN=public 2> /dev/null
    cp "$C/vendor_extra/spare.x509.pem" "$FAKE/"; cp "$C/test/lineage.x509.pem" "$FAKE/"; cp "$(command -v lz4)" "$z/bin/lz4"; printf '#!/bin/bash\nexit 0\n' > "$z/bin/check_ota_package_signature"; printf '#!/bin/bash\ntouch "${@: -1}"\n' > "$z/bin/ota_from_target_files"
    printf '#!/bin/bash\nif unzip -Z1 "${@: -2:1}" | grep -q BOOTABLE_IMAGES/recovery; then cp %s/old.zip "${@: -1}"; else cp %s/new.zip "${@: -1}"; fi\n' "$FAKE" "$FAKE" > "$z/bin/sign_target_files_apks"; chmod +x "$z/bin/"*
    mkdir -p "$z/BOOTABLE_IMAGES"; echo old > "$z/BOOTABLE_IMAGES/recovery.img"; (cd "$z" && zip -qr "$FAKE/tools.zip" bin && zip -qr "$FAKE/tf.zip" META BOOTABLE_IMAGES); sed -i "s/^OTATOOLS_SHA256=.*/OTATOOLS_SHA256=$(sha256sum "$FAKE/tools.zip" | cut -c-64)/" "$C/config.sh"
    python3 - "$FAKE" <<'P'
import io, struct, subprocess, sys, zipfile
d = sys.argv[1] + '/'
def certs(*names):
    b = io.BytesIO(); z = zipfile.ZipFile(b, 'w'); [z.write(d + n, n.split('/')[-1]) for n in names]; z.close(); return b.getvalue()
def recovery(c):
    name = b'system/etc/security/otacerts.zip\0'; pad = lambda b: b + bytes(-len(b) % 4)
    cpio = pad(b'070701' + b''.join(b'%08X' % n for n in [1, 33188, 0, 0, 1, 0, len(c), 0, 0, 0, 0, len(name), 0]) + name) + pad(c)
    r = subprocess.run(['lz4', '-lc'], input=cpio, capture_output=True, check=True).stdout
    return (b'ANDROID!' + struct.pack('<8I', 1, 0, len(r), 0, 0, 0, 0, 2048)).ljust(2048, b'\0') + b'k'.ljust(2048, b'\0') + r
ours = certs('keys/releasekey.x509.pem', 'spare.x509.pem', 'lineage.x509.pem')
for out, inside in (('new', ours), ('old', certs('lineage.x509.pem', 'testkey.x509.pem'))):
    with zipfile.ZipFile(d + out + '.zip', 'w') as z:
        for f in ('SYSTEM/etc/security/otacerts.zip', 'RECOVERY/RAMDISK/system/etc/security/otacerts.zip'): z.writestr(f, ours)
        for f in ('IMAGES/recovery.img', 'VENDOR/etc/recovery.img'): z.writestr(f, recovery(inside))
P
}
t_recovery() { key_world; sign; }
brake "the recovery is built anew with our key" t_recovery sign.sh '/^cp "\$TF" "\$W\/tf.zip"/s/; zip .*//'
t_foreign() { key_world; cp "$FAKE/old.zip" "$FAKE/new.zip"; ! sign; }
brake "a recovery that trusts Android's public test key, or not ours, is never signed off" t_foreign sign.sh '/trusts the wrong keys/d'

echo "== the home PC (stand-ins for hcloud, the notice and GitHub's answer; the environment is that of cron)"
home() {  # ANY: hours since anybody started the workflow; $1: age of GitHub's last look in hours, or "none" (no answer), or "never/AGE" (only started by hand, workflow made so long ago); the rest: more of the environment
    local b=$FAKE/home/bin; mkdir -p "$b"; cp "$C/test/fake/hcloud" "$b/"; printf '#!/bin/bash\necho "$DBUS_SESSION_BUS_ADDRESS $*" >> %s/notices\n' "$FAKE" > "$b/notify-send"
    printf '#!/bin/bash\necho "$*" >> %s/started; [ ! -e %s/gh-fails ]\n' "$FAKE" "$FAKE" > "$b/gh"
    cat > "$b/curl" <<P
#!/bin/bash
echo "\$*" >> $FAKE/asked; [ "$1" != none ] || exit 22; run="{\\"created_at\\": \\"\$(date -u -d "-${1#*/} hours" +%FT%TZ)\\"}"
case \$* in *issues*creator=github-actions*) cat $FAKE/open 2> /dev/null || echo '[]' ;; *event=schedule*) case $1 in never*) echo '{"workflow_runs": []}' ;; *) echo "{\\"workflow_runs\\": [\$run]}" ;; esac ;; *runs*) echo "{\\"workflow_runs\\": [{\\"created_at\\": \\"\$(date -u -d "-${ANY:-4} hours" +%FT%TZ)\\"}]}" ;; *) echo "\$run" ;; esac
P
    chmod +x "$b"/*
    ( cd /; env -i HOME="$FAKE/home" LOGNAME=x SHELL=/bin/sh PATH=/usr/bin:/bin FAKE="$FAKE" HC_TIMEOUT=5 PAUSE=0 STATE_DIR="$FAKE/st" REPO=$REPO "${@:2}" "$C/home-brake.sh" ${ONLY:-} ); }
t_home() { fresh; echo "11 rom-build purpose=rom-build $(date -u -d '-8 hours' +%FT%TZ)" > "$FAKE/servers"; ! home 1 || return 1; nothing_runs && grep -q "^unix:path=/run/user/$(id -u)/bus .*older than 6 h" "$FAKE/notices" && grep -q "PROBLEM.*older than 6 h" "$FAKE/home/.local/state/rom-home-brake.log" || return 1
    : > "$FAKE/notices"; home 1 && [ ! -s "$FAKE/notices" ] && tail -1 "$FAKE/home/.local/state/rom-home-brake.log" | grep -q "OK$"; }
brake "cron on a home PC: hcloud is found, the old server is deleted, the notice reaches the desktop" t_home home-brake.sh '/^export PATH/d'
brake "without the address of the desktop the notice would be lost" t_home home-brake.sh '/^export DBUS/d'
t_blind_home() { fresh; echo "server-list * fail" > "$FAKE/behave"; ! home 1 && grep -q "list cannot be read" "$FAKE/notices"; }
( t_blind_home ) > "$T/log" 2>&1; say $? "the list cannot be read three times: a notice"
t_quiet() { fresh; touch "$FAKE/gh-fails"; ! home 60 && grep -q "has not looked" "$FAKE/notices" && ! home none && tail -1 "$FAKE/notices" | grep -q "does not say"; }
t_clock() { fresh; home 1 && home never/5 && ANY=1 home never/60 && [ ! -e "$FAKE/started" ] && home never/60 && [ "$(cat "$FAKE/started")" = "workflow run rom.yml -R $REPO" ] && home 60 && [ "$(wc -l < "$FAKE/started")" = 2 ] && [ ! -e "$FAKE/notices" ]; }
( fresh; touch "$FAKE/gh-fails"; home never/20 && [ ! -e "$FAKE/notices" ] && ! home never/60 && grep -q "has not looked" "$FAKE/notices" ) > "$T/log" 2>&1; say $? "nor can this PC start it: a notice, but not on the first day"
brake "GitHub's clock does not start the workflow: the home PC does, but only if nobody looked for three hours" t_clock home-brake.sh 's/event=schedule&//'
t_open() { fresh; echo '[{"title": "Test release x waits"}, {"title": "No build of y"}]' > "$FAKE/open"; home 1; home 1; [ "$(grep -c "Test release x waits; No build of y" "$FAKE/notices")" = 1 ] || return 1; echo 2026-01-01 > "$FAKE/home/.local/state/rom-home-brake.log.shown"; home 1; [ "$(wc -l < "$FAKE/notices")" = 2 ]; }
brake "what waits for a person at GitHub is shown at home, once a day" t_open home-brake.sh '/^    note "waits for a person/d'
( t_quiet ) > "$T/log" 2>&1; say $? "GitHub has not looked for two days, or does not answer: two different notices"
( fresh; ONLY=alive home 1 GH_TOKEN=abc GITHUB_ACTIONS=true && grep -q -- "--oauth2-bearer abc" "$FAKE/asked" && [ ! -e "$FAKE/n.server-list" ] ) > "$T/log" 2>&1; say $? "the sweeper at GitHub asks with its token, not with the shared limit of 60 an hour"
t_one() { fresh; printf '%s' "$1" > "$FAKE/ssh-fail"; sed -i 's#^export FAKE=[^ ]* #export #' "$C/test/one-server.sh"; "$C/test/one-server.sh"; }
( t_one '' && nothing_runs && [ "$(wc -l < "$FAKE/ever")" = 1 ] ) > "$T/log" 2>&1; say $? "test/one-server.sh, the first test that costs money: creates one, logs in, deletes it"
( ! t_one uname && nothing_runs ) > "$T/log" 2>&1; say $? "and deletes it too when the login does not work"

echo "== comparing with the official build (real ext4 images, real archives; needs brotli and mke2fs)"
P=$PATH:/usr/sbin; mkdir -p "$T/tools/bin"; ln -s "$(PATH=$P command -v brotli)" "$T/tools/bin/brotli"; ln -s "$(PATH=$P command -v debugfs)" "$T/tools/bin/debugfs_static"
builds() {  # $1: python line that changes our side
    o=$(mktemp -d -p "$T"); O=$o/ LINE=${1:-pass} PATH=$P python3 - <<'P'
import gzip, io, os, struct, subprocess, zipfile
T = os.environ['O']
def pack(files): b = io.BytesIO(); z = zipfile.ZipFile(b, 'w'); [z.writestr(k, v) for k, v in files.items()]; z.close(); return b.getvalue()
def image(files, img):
    d = img + '.d/'
    for k, v in files.items(): os.makedirs(os.path.dirname(d + k), exist_ok=True); open(d + k, 'wb').write(v)
    subprocess.run(['mke2fs', '-q', '-t', 'ext4', '-O', '^has_journal', '-d', d, img, '8M'], check=True, stdout=subprocess.DEVNULL); return open(img, 'rb').read()
def boot(init, config=b'CONFIG_A=y'):
    cpio = b''.join(b'070701' + b''.join(b'%08x' % x for x in (1, 0o100644 if d else 0, 0, 0, 1, 0, len(d), 0, 0, 0, 0, len(n) + 1, 0)) + n + bytes(1 + (-(len(n) + 111) % 4)) + d + bytes(-len(d) % 4) for n, d in ((b'init', init), (b'TRAILER!!!', b'')))
    k = b'Linux version 4.19 (a@' + init + b') (clang 12) #1 SMP ' + init + b'IKCFG_ST' + gzip.compress(config) + b'IKCFG_ED'; parts = [k, gzip.compress(cpio), b'', b'dtbo', b'dtb']; head = bytearray(2048); head[:8] = b'ANDROID!'
    for at, n in ((8, len(k)), (16, len(parts[1])), (36, 2048), (40, 2), (1632, 4), (1648, 3)): struct.pack_into('<I', head, at, n)
    return bytes(head) + b''.join(x + bytes(-len(x) % 2048) for x in parts)
def side(key):
    apex = pack({'apex_payload.img': image({'lib64/art.so': b'art'}, T + 'apex' + key.decode()), 'apex_pubkey': key, 'apex_manifest.pb': key})
    return {'system': {'system/build.prop': b'ro.build.date.utc=%s\nro.a=1\n' % key, 'system/app/A.apk': pack({'classes.dex': b'code', 'META-INF/C.RSA': key}), 'system/apex/x.apex': apex},
            'system_ext': {'priv-app/SystemUI/SystemUI.apk': pack({'classes.dex': b'ui' + key})}, 'product': {'a': b'1'}, 'vendor': {'lib/l.so': b'2'}}
off, own = side(b'1'), side(b'2'); off_i, own_i = [{'boot.img': boot(b'i'), 'recovery.img': boot(b'i'), 'dtbo.img': b'd' * 99 + k + b'AVBf' + bytes(8) + struct.pack('>Q', 99) + bytes(44)} for k in (b'1', b'2')]; exec(os.environ['LINE'])
with zipfile.ZipFile(T + 'official.zip', 'w') as z:
    for k, v in off_i.items(): z.writestr(k, v)
    for p, files in off.items():
        raw = image(files, T + p); n = len(raw) // 4096; z.writestr(p + '.transfer.list', '4\n%d\n0\n0\nerase 2,0,%d\nnew 2,0,%d\n' % (n, n, n)); z.writestr(p + '.new.dat.br', subprocess.run(['brotli', '-1c'], input=raw, capture_output=True, check=True).stdout)
with zipfile.ZipFile(T + 'ours.zip', 'w') as z:
    for k, v in own_i.items(): z.writestr('IMAGES/' + k, v)
    for p, files in own.items():
        for k, v in files.items(): z.writestr(p.upper() + '/' + (k[7:] if p == 'system' else k), v)
P
}
cmpr() { local r; builds "$1"; python3 "$HERE/check_rom.py" "$o/ours.zip" "$o/official.zip" "$T/tools" "$o/diff" > "$T/log" 2>&1; r=$?; [ $r = "$2" ] && { [ $r = 1 ] || grep -q "^  $3" "$o/diff"; }; }
cmpr pass 0 "differs: SYSTEM_EXT/priv-app/SystemUI/SystemUI.apk!classes.dex"; say $? "other keys, other date, patched SystemUI: only expected differences"
cmpr "own['system']['system/priv-app/Foreign/Foreign.apk'] = pack({'classes.dex': b'x'})" 3 "only ours: SYSTEM/priv-app/Foreign/Foreign.apk!classes.dex"; say $? "one foreign app is found"
cmpr "own['system']['system/app/A.apk'] = pack({'classes.dex': b'other'})" 3 "differs: SYSTEM/app/A.apk!classes.dex"; say $? "changed code inside an APK is found"
cmpr "own['system']['system/apex/x.apex'] = pack({'apex_payload.img': image({'lib64/art.so': b'bad'}, T + 'b')})" 3 "differs: SYSTEM/apex/x.apex!lib64/art.so"; say $? "a changed file inside an APEX is found"
cmpr "off['system']['system/apex/e.apex'] = own['system']['system/apex/e.apex'] = pack({'apex_payload.img': image({'apex_manifest.pb': b'm'}, T + 'e')})" 0 "differs: SYSTEM_EXT"; say $? "an APEX that holds only its manifest is no error"
cmpr "own['system']['system/apex/x.apex'] = pack({'apex_payload.img': bytes(1080) + bytes([0x53, 0xef]) + bytes(9000)})" 1; say $? "an image that cannot be read is an error, not \"no difference\""
lib() { echo "int f(){return $2;}" | gcc -shared -fPIC -g "-Wl,--build-id=0x$1" $3 -x c -o "$T/lib-$1.so" -; }; lib aaaa 1 ""; lib bbbb 1 -DX=1; lib cccc 2 ""
cmpr "off['vendor']['lib/m.so'], own['vendor']['lib/m.so'] = [open('$T/lib-%s.so' % x, 'rb').read() for x in ('aaaa', 'bbbb')]; assert off['vendor']['lib/m.so'] != own['vendor']['lib/m.so']" 0 "differs: SYSTEM_EXT"; say $? "a library with another build number and other debug data only is the same"
cmpr "off['vendor']['lib/m.so'], own['vendor']['lib/m.so'] = [open('$T/lib-%s.so' % x, 'rb').read() for x in ('aaaa', 'cccc')]" 3 "differs: VENDOR/lib/m.so"; say $? "one changed number in a library is found"
grep -vE '^differs +\*\.(odex|vdex|art|oat)$' "$HERE/expected.txt" > "$T/strict"      # these lines are only there while a patch changes the framework
EXPECTED=$T/strict cmpr "off['system']['system/app/oat/A.odex'], own['system']['system/app/oat/A.odex'] = b'1', b'2'" 3 "differs: SYSTEM/app/oat/A.odex"; say $? "changed precompiled code is found"
cmpr "own_i['boot.img'] = boot(b'i', b'# CONFIG_A is not set')" 3 "differs: BOOT/kernel!CONFIG_A"; say $? "another kernel setting is found"
cmpr "own_i['recovery.img'] = boot(b'other')" 3 "differs: RECOVERY/init"; say $? "a changed file in the recovery is found, other dates in the kernel are no difference"
cmpr "own_i['dtbo.img'] = b'e' + own_i['dtbo.img'][1:]" 3 "differs: dtbo.img"; say $? "a changed device tree file is found"
cmpr "own['vendor'].pop('lib/l.so'); own['vendor']['b'] = b'1'" 3 "only official: VENDOR/lib/l.so"; say $? "a missing file is found"

echo "== this folder"
cd "$HERE" || exit 1; if command -v actionlint > /dev/null; then actionlint -shellcheck= .github/workflows/*.yml; say $? "workflow files are valid (actionlint)"; fi
! grep -rnE '/home/|/mnt/|ghp_|github_pat_|BEGIN [A-Z ]*PRIVATE' --exclude-dir=.git --exclude=test.sh .; say $? "no private paths and no keys"
if [ -n "${WORDS:-}" ]; then ! grep -rniEf "$WORDS" --exclude-dir=.git .; say $? "none of the $(grep -c . "$WORDS") private words"; else echo "--    WORDS is not set: private words were not looked for"; fi

if [ "${1:-}" = live ]; then
    echo "== live: LineageOS, GitHub, Gerrit (reads only)"
    export PATH=${PATH##*test/fake:} ONLY_PATCHES=1; unset GH_TOKEN BUILD_LIST; L=$T/live; mkdir "$L"
    read -r left reset <<< "$(curl -fsS https://api.github.com/rate_limit | jq -r '"\(.rate.remaining) \(.rate.reset | localtime | strftime("%H:%M"))"')"
    if [ "${left:-0}" -lt 20 ]; then echo "NOT RUN: GitHub answers only 60 questions an hour without a login, and ${left:-none} are left. Try again after ${reset:-an hour}."; echo "$count tests, $bad failed, the live part is missing"; exit 1; fi
    days=$(curl -fsS https://download.lineageos.org/api/v2/devices/x1s/builds | jq -r 'sort_by(.datetime) | .[].datetime | todate[:10] | gsub("-"; "")')
    for d in $days; do python3 plan.py prepare "$d" "$L/$d" > "$L/$d.txt" 2>&1; say $? "official build $d: $(jq -r '"\(.projects) projects, \([.patches[] | select(startswith("applies"))] | length) patches apply, \([.patches[] | select(startswith("merged"))] | length) merged"' "$L/$d/plan.json")"; done
    python3 - "$L" <<'P'
import sys, glob, xml.etree.ElementTree as ET
files = glob.glob(sys.argv[1] + '/*/pinned.xml') + glob.glob(sys.argv[1] + '/*/extras.xml'); assert files
for f in files:
    p = list(ET.parse(f).getroot().iter('project')); assert p and all(len(x.get('revision')) == 40 for x in p), f
P
    say $? "every revision has 40 characters"
    fresh; export PATH=${PATH##*test/fake:}; unset BUILD_LIST; d=${days##*$'\n'}; m=$L/$d/pinned.xml
    rev() { python3 -c 'import sys, xml.etree.ElementTree as ET; print(next(p.get("revision") for p in ET.parse(sys.argv[1]).getroot().iter("project") if p.get("path") == sys.argv[2]))' "$m" "$1"; }
    try_patch() { echo "on frameworks/base $1 - $2" > "$C/patches.txt"; (cd "$C"; python3 plan.py prepare "$d" "$L/$1.$2" > "$T/log" 2>&1); }
    up=$(rev frameworks/base); curl -fsS "https://github.com/LineageOS/android_frameworks_base/commit/$up.diff" > "$C/patches/merged"      # a real change that LineageOS merged
    sed -E 's/^([- ]).*[a-z].*/\1this line was never there/' "$C/patches/frameworks_base/0001-SystemUI-header-cutout-guides.patch" | sed -E 's/^-this.*(packages.*)/--- a\/\1/' > "$C/patches/broken"
    try_patch merged stop && [ "$(jq -r '.patches.merged' "$L/merged.stop/plan.json")" = "merged by LineageOS, dropped" ] && [ -z "$(ls "$L/merged.stop/patches")" ]; say $? "a change that LineageOS already has (${up:0:10}) is dropped"
    try_patch broken stop; [ $? = 4 ]; say $? "a patch that does not fit stops the build before a server exists"
    try_patch broken drop && [ "$(jq -r '.patches.broken' "$L/broken.drop/plan.json")" = "does not fit, left out" ]; say $? "or is left out, if patches.txt says so"
    ( cd "$C"; python3 -c 'import sys, plan, xml.etree.ElementTree as ET
real = plan.fetch; plan.fetch = lambda url, **k: b"1" if url.endswith("/FDroid/.version_code") else real(url, **k)
try: plan.apps(ET.parse(sys.argv[1]).getroot())
except plan.Person as e: print(e); sys.exit(4)' "$L/$d/extras.xml" > "$T/log" 2>&1 ); [ $? = 4 ]; say $? "an app that F-Droid does not have any more stops the build before a server exists"
    ( cd "$C"; PAUSE=0 python3 -c 'import sys, plan, xml.etree.ElementTree as ET
r = ET.parse(sys.argv[1]).getroot(); plan.reachable(r); print("all there"); r.findall("project")[-1].set("revision", "1" * 40)
try: plan.reachable(r)
except RuntimeError as e: print(e); sys.exit(4)' "$L/$d/extras.xml" > "$T/log" 2>&1 ); [ $? = 4 ] && grep -q "all there" "$T/log"; say $? "an addition whose source does not answer stops the build before a server exists"
    pin=$(python3 -c 'import sys, xml.etree.ElementTree as ET; print(next(p.get("revision") for p in ET.parse(sys.argv[1]).getroot().iter("project") if p.get("path") == "vendor/partner_gms"))' extras.xml)
    APPS=$L/apps; mkdir "$APPS"; curl -fsS "https://raw.githubusercontent.com/lineageos4microg/android_vendor_partner_gms/$pin/vendorsetup.sh" > "$APPS/vendorsetup.sh"; export APPS
    cat > "$APPS/java" <<'P'
#!/bin/bash
# stand-in for apksigner: knows a good file by its first word
a=${@: -1}; grep -q ^APK "$a" || exit 1; case $a in FDroid*) k=FDROID ;; *) k=MICROG ;; esac; echo "Signer #1 certificate SHA-256 digest: $(sed -n "s/^${k}_SIGNER=//p" vendorsetup.sh)"
P
    ( t_app ) > "$T/log" 2>&1; say $? "the real script of the pinned microG commit (${pin:0:10}): an error page is loaded again, and is never a compile error"; unset APPS
    r=$(rev packages/apps/Updater); s=''
    for f in data/source/network/NetworkUpdate.kt data/UpdatesRepository.kt data/source/network/UpdatesNetworkDataSource.kt; do s="$s$(curl -fsS "https://raw.githubusercontent.com/LineageOS/android_packages_apps_Updater/$r/app/src/main/java/org/lineageos/updater/$f" | sha256sum | cut -c-8) "; done
    [ "$s" = "$(cat test/updater-source)" ]; say $? "the Updater app in the newest official build has the source that updates.py was written for ($s)"
fi
echo; echo "$count tests, $bad failed"; [ $bad = 0 ]
