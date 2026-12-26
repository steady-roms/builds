#!/bin/bash
# The brake that does not depend on GitHub. On a home PC, once an hour with cron:  7 * * * * REPO=owner/name /path/to/home-brake.sh
#   home-brake.sh        deletes old build servers, starts the check at GitHub if the clock there is silent, warns if nobody has looked for two days,
#                        and shows once a day what waits for a person there
#   home-brake.sh test   the same, and shows a notice, so that you see whether warnings reach you
#   home-brake.sh alive  only the part about GitHub
# Every run writes one line into $LOG. Needs the program hcloud with a context named "rom", which points to the build project only,
# and for starting the check the program gh, logged in.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); rc=0
# cron knows only /usr/bin and /bin, and nothing about the desktop
export PATH=$HOME/bin:$HOME/.local/bin:/usr/local/bin:$PATH:/snap/bin:$HOME/.local/share/mise/shims
export DBUS_SESSION_BUS_ADDRESS=${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}
LOG=${LOG:-$HOME/.local/state/rom-home-brake.log}; mkdir -p "$(dirname "$LOG")"
note() { echo "$(date '+%F %T') $1" | tee -a "$LOG"; tail -n 1000 "$LOG" > "$LOG.new" && mv "$LOG.new" "$LOG"; }
show() { [ -n "${GITHUB_ACTIONS:-}" ] || notify-send -u critical "ROM build" "$1" 2> /dev/null || { note "no notice could be shown on this PC"; return 1; }; }
warn() { rc=1; note "PROBLEM: $1"; show "$1" || true; }

if [ "${1:-}" != alive ]; then
    for _ in 1 2 3; do said=$(HCLOUD_CONTEXT=rom "$HERE/server.sh" sweep 2>&1); swept=$?; [ $swept = 1 ] || break; sleep "${PAUSE:-60}"; done
    [ $swept = 0 ] || warn "Look at console.hetzner.cloud: ${said//$'\n'/; }"
fi
ask() { curl -fsS --retry 5 ${GH_TOKEN:+--oauth2-bearer "$GH_TOKEN"} "https://api.github.com/repos/$REPO/$1" | python3 -c "import json, sys; a = json.load(sys.stdin); print($2)" 2> /dev/null; }
# only runs that the clock started: one that a person started says nothing about the clock. None yet: count from the day the workflow was made
last=$(ask "actions/workflows/rom.yml/runs?event=schedule&per_page=1" '(a["workflow_runs"] or [{"created_at": "never"}])[0]["created_at"]') || last=''
[ "$last" != never ] || last=$(ask actions/workflows/rom.yml 'a["created_at"]') || last=''
if [ -z "$last" ]; then warn "GitHub does not say when it last looked for a new LineageOS build"
else
    age() { echo $(( $(date +%s) - $(date -d "$1" +%s) )); }; silent=$(age "$last"); looked=''
    # in its first day GitHub's clock did not start one run. The check costs nothing, and the limits for servers stay what they are
    if [ "${1:-}" != alive ] && [ "$silent" -ge 21600 ] && any=$(ask "actions/workflows/rom.yml/runs?per_page=1" '(a["workflow_runs"] or [{"created_at": "2020-01-01"}])[0]["created_at"]'); then
        if [ "$(age "$any")" -lt 10800 ]; then looked=1
        elif gh workflow run rom.yml -R "$REPO" > /dev/null 2>&1; then looked=1; note "GitHub's clock is silent, so this PC started the check"
        else note "GitHub's clock is silent, and the check could not be started from here"; fi
    fi
    [ -n "$looked" ] || [ "$silent" -lt 172800 ] || warn "GitHub has not looked for a new LineageOS build since $last"
fi
if [ "${1:-}" != alive ] && open=$(ask "issues?state=open&creator=github-actions%5Bbot%5D" '"; ".join(i["title"] for i in a)') && [ -n "$open" ]; then
    note "waits for a person at GitHub: $open"; [ "$(cat "$LOG.shown" 2> /dev/null)" = "$(date +%F)" ] || ! show "github.com/$REPO/issues: $open" || date +%F > "$LOG.shown"
fi
[ "${1:-}" != test ] || show "This is a test. Warnings about the build server look like this." || true
[ $rc != 0 ] || note OK
exit $rc
