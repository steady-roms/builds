#!/bin/bash
# The brake that does not depend on GitHub. On a home PC, once an hour with cron:  7 * * * * REPO=owner/name /path/to/home-brake.sh
#   home-brake.sh        deletes old build servers, and warns if GitHub has not looked for two days
#   home-brake.sh test   the same, and shows a notice, so that you see whether warnings reach you
#   home-brake.sh alive  only the part about GitHub
# Every run writes one line into $LOG. Needs the program hcloud with a context named "rom", which points to the build project only.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); rc=0
# cron knows only /usr/bin and /bin, and nothing about the desktop
export PATH=$HOME/bin:$HOME/.local/bin:/usr/local/bin:$PATH:/snap/bin
export DBUS_SESSION_BUS_ADDRESS=${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}
LOG=${LOG:-$HOME/.local/state/rom-home-brake.log}; mkdir -p "$(dirname "$LOG")"
note() { echo "$(date '+%F %T') $1" | tee -a "$LOG"; tail -n 1000 "$LOG" > "$LOG.new" && mv "$LOG.new" "$LOG"; }
show() { [ -n "${GITHUB_ACTIONS:-}" ] || notify-send -u critical "ROM build" "$1" 2> /dev/null || note "no notice could be shown on this PC"; }
warn() { rc=1; note "PROBLEM: $1"; show "$1"; }

if [ "${1:-}" != alive ]; then
    for _ in 1 2 3; do said=$(HCLOUD_CONTEXT=rom "$HERE/server.sh" sweep 2>&1); swept=$?; [ $swept = 1 ] || break; sleep "${PAUSE:-60}"; done
    [ $swept = 0 ] || warn "Look at console.hetzner.cloud: ${said//$'\n'/; }"
fi
last=$(curl -fsS --retry 5 ${GH_TOKEN:+--oauth2-bearer "$GH_TOKEN"} "https://api.github.com/repos/$REPO/actions/workflows/rom.yml/runs?per_page=1" | python3 -c 'import json, sys; print(json.load(sys.stdin)["workflow_runs"][0]["created_at"])' 2> /dev/null) || last=''
if [ -z "$last" ]; then warn "GitHub does not say when it last looked for a new LineageOS build"
elif [ $(( $(date +%s) - $(date -d "$last" +%s) )) -ge 172800 ]; then warn "GitHub has not looked for a new LineageOS build since $last"; fi
[ "${1:-}" != test ] || show "This is a test. Warnings about the build server look like this."
[ $rc != 0 ] || note OK
exit $rc
