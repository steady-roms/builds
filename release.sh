#!/bin/bash
# Everything that is written to GitHub: starts, problems, the compiler cache, the ROMs. Needs gh, GH_TOKEN and REPO=owner/name.
#   started BUILD | unstarted MARK        counts servers, as tags started/BUILD/TIME
#   failed BUILD OUT                      after a failed build: opens an issue; for a compile error also stops further tries
#   ask TITLE [TEXT]                      opens an issue (GitHub mails it), unless the same one is open already
#   cache-find                            prints "URL AGE_IN_DAYS" of the newest saved compiler cache
#   cache-put DIR                         saves a new one, then deletes the older ones
#   put TAG FILE SMALL...                 the server's result into the draft release TAG: small files, then FILE in pieces, their SHA-256 last
#   get TAG FILE DIR                      puts the pieces together again and checks them
#   finish TAG                            starts the workflow "Finish", which signs, compares and publishes that draft
#   add TAG FILE...                       more files into the release TAG
#   publish TAG DIR SAME                  draft -> test release; SAME is ok or not
#   due | auto                            prints the test release that may go to the phones by itself now (AUTO_RELEASE, WAIT_DAYS) | releases it
#   release TAG | pull TAG                puts a ROM into the update list of the phones, or takes it out
#   stale                                 opens an issue if the phones have had no new ROM for STALE_DAYS
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); . "$HERE/config.sh"
R=(-R "$REPO")
again() { for n in 1 2 4 8 16 0; do "$@" && return 0; sleep $((${PAUSE:-20} * n)); done; return 1; }       # about ten minutes: GitHub may be away for a while, and a ROM was paid for
upload() { again gh release upload "${R[@]}" "$1" "${@:2}" --clobber; }
LIST=$HERE/docs/$DEVICE.json URL=${UPDATES_URL:-https://$(tr '[:upper:]' '[:lower:]' <<< "${REPO%%/*}").github.io/${REPO#*/}/$DEVICE.json}      # plan.py builds the same address into the ROM

started() { local t; t=started/$1/$(date +%s); gh api "repos/$REPO/git/refs" -f "ref=refs/tags/$t" -f "sha=$GITHUB_SHA" > /dev/null; echo "$t"; }
unstarted() { again gh api -X DELETE "repos/$REPO/git/refs/tags/$1" > /dev/null; }
ask() {
    gh issue list "${R[@]}" --state open --limit 100 --json title --jq '.[].title' | grep -qxF "$1" && return 0
    gh issue create "${R[@]}" --title "$1" --body "${2:-See the last run of the workflow \"ROM\".}"; }
failed() {
    local why; why=$(cat "$2/failed" 2> /dev/null || echo "no server or no answer")
    case $why in build | patch) gh api "repos/$REPO/git/refs" -f "ref=refs/tags/stop/$1/${GITHUB_SHA:0:12}" -f "sha=$GITHUB_SHA" > /dev/null || true ;; esac     # brake: compile error
    ask "Build of $1 failed: $why" "$(printf 'The end of the log:\n```\n%s\n```\nA compile error is not tried again until something in this repository changes. Everything else is tried once more by itself.' "$(tail -n 60 "$2/run.log" 2> /dev/null | tail -c 20000)")"; }

cache-find() {
    gh api "repos/$REPO/releases?per_page=100" --jq '[.[] | select((.tag_name | startswith("ccache-")) and (.draft | not) and any(.assets[]; .name == "SHA256SUMS"))]
        | sort_by(.tag_name) | last // empty | "\(.tag_name) \(((now - (.published_at | fromdate)) / 86400) | floor)"' | sed "s#^#https://github.com/$REPO/releases/download/#"; }
cache-put() {
    local new old; new=ccache-$(date -u +%Y%m%d-%H%M)
    old=$(gh release list "${R[@]}" --limit 100 --json tagName --jq '.[].tagName' | grep '^ccache-' || true)
    gh release create "${R[@]}" "$new" --prerelease --latest=false --title "Compiler cache (not a ROM)" --notes "Compiled pieces of open source code that make the next build cheaper. Nothing for phones."
    for f in "$1"/ccache.tar.*; do upload "$new" "$f"; done; upload "$new" "$1/SHA256SUMS"       # last: only a complete cache has it
    for t in $old; do gh release delete "${R[@]}" "$t" --yes --cleanup-tag; done; }

draft() { gh release view "${R[@]}" "$1" > /dev/null 2>&1 || gh release create "${R[@]}" "$1" --draft --title "$1" --notes "in work" --target "$GITHUB_SHA"; }
put() {
    local d; d=$(mktemp -d); again draft "$1"
    split -b "${PIECE:-1900M}" -d "$2" "$d/unsigned."; (cd "$d" && sha256sum unsigned.0* > unsigned.sha256); upload "$1" "${@:3}"
    for f in "$d"/unsigned.0* "$d/unsigned.sha256"; do upload "$1" "$f"; done; rm -r "$d"; }       # last: only a complete result has it
finish() { again gh workflow run finish.yml "${R[@]}" -f "tag=$1"; }
get() { local d; d=$(mktemp -d); again gh release download "${R[@]}" "$1" -p 'unsigned.*' -D "$d" --clobber; (cd "$d" && sha256sum -c --quiet unsigned.sha256); cat "$d"/unsigned.0* > "$3/$2"; rm -r "$d"; }
add() { upload "$@"; }

why_not() {     # PLAN.json SAME: why a person has to release this ROM. Says nothing if it may go out by itself
    local new; new=$(jq -r --rawfile good <(cat "$HERE/docs/last-good" 2> /dev/null) '(.ours // ["everything"]) - ($good | split("\n")) | join(", ")' "$1") || new="plan.json cannot be read"
    if [ "$AUTO_RELEASE" != yes ]; then echo "AUTO_RELEASE in config.sh is not yes."                                                   # gate: switched on
    elif [ "$2" != ok ]; then echo "It differs from the official build in a way that nobody has looked at, see differences.txt."       # gate: compared
    elif [ -n "$new" ]; then echo "The last good ROM did not have this from us: $new."; fi; }                                          # gate: only LineageOS's own changes are new
waits() { ask "Test release $1 waits" "$2 Install it on a test phone. Then start the workflow \"Release or withdraw\" with this tag. Phones do not see it before. To refuse it, choose \"pull\" there: closing this issue alone does not stop anything."; }
publish() {
    local tag=$1 d=$2 same=$3 have why left; have=$(gh release view "${R[@]}" "$tag" --json assets --jq '.assets[] | "\(.digest)  \(.name)"'); why=$(why_not "$d/plan.json" "$same")
    while read -r sum name; do grep -qxF "sha256:$sum  $name" <<< "$have" || { echo "$name at GitHub is not the file that was signed" >&2; return 1; }; done < "$d/SHA256SUMS"
    [ "$(grep -c '\.zip$' <<< "$have")" = 1 ] || { echo "more than one ZIP in $tag: delete the wrong one there, then start \"Finish\" again" >&2; return 1; }
    { echo "Unofficial LineageOS $VERSION for the Galaxy S20 5G ($DEVICE, SM-G981B). Not made or supported by LineageOS."
      jq -r '"\nCompiled completely from source: the revisions of the official build of \(.build), security patch level \(.patch_level), plus:",
             (.patches | to_entries[] | "- \(.key | split("/") | last): \(.value)"), "- microG, F-Droid and OpenEUICC as system apps",
             (.newer // [] | select(length > 0) | "\nFor the maintainer: these additions have newer source, see extras.xml: " + join(", "))' "$d/plan.json"
      echo; echo "**Installing erases the phone, see README. Tested on a phone when this was published: no. Emergency calls: never tested. We cannot say whether they work. Do not rely on this phone alone.**"
      echo; echo "Files compared with the official build: $([ "$same" = ok ] && echo "only expected differences" || echo "differences that nobody has looked at yet, see differences.txt"). Source: build-manifest.xml and plan.tar.gz. Installing: see README."
      echo; echo "Phones do not see it while it is marked \"Pre-release\". $([ -n "$why" ] && echo "A person has to release it: $why" || echo "That ends by itself $WAIT_DAYS days after it appeared here. To stop it, start \"Release or withdraw\" with \"pull\" before.")"; } > "$d/notes.md"
    gh release edit "${R[@]}" "$tag" --draft=false --prerelease --notes-file "$d/notes.md"
    [ -z "$why" ] || waits "$tag" "$why"
    left=$(jq -r '[.patches | to_entries[] | select(.value | endswith("left out")) | .key | split("/") | last] | join(", ")' "$d/plan.json")
    [ -z "$left" ] || ask "Left out, because it does not fit any more: $left" "The ROMs are built without it until the file in patches/ is corrected."
    for f in $(grep -o 'unsigned\..*' <<< "$have"); do gh release delete-asset "${R[@]}" "$tag" "$f" --yes; done; }      # last: until here "Finish" can start again
due() {
    local day tag d why same=no code=0; [ "$AUTO_RELEASE" = yes ] || return 0
    day=$(jq -r '[.[].files[0].filename | split("-")[2]] | max // ""' "$LIST") || return 1
    # only a ROM from a newer official build than the phones have, that still has its file (a withdrawn one has none), and that waited long enough
    tag=$(gh api "repos/$REPO/releases?per_page=100" --jq "[.[] | select((.draft | not) and .prerelease and (.tag_name | startswith(\"$DEVICE-$VERSION-\")) and any(.assets[]; .name | endswith(\".zip\"))
        and (.tag_name | split(\"-\")[2]) > \"$day\" and (.published_at | fromdate) < now - $WAIT_DAYS * 86400)] | sort_by(.tag_name) | last // empty | .tag_name") || return 1      # gate: waited
    [ -n "$tag" ] || return 0
    d=$(mktemp -d); gh release download "${R[@]}" "$tag" -p plan.json -p differences.txt -D "$d" || return 1
    ! grep -qx 'NOT expected: 0' "$d/differences.txt" || same=ok
    why=$(why_not "$d/plan.json" "$same"); [ -z "$why" ] || { waits "$tag" "$why" >&2; return 0; }      # also if that changed while it waited
    python3 "$HERE/plan.py" offered "$(cut -d- -f3 <<< "$tag")" >&2 || code=$?
    case $code in 0) echo "$tag" ;; 4) ask "$tag stays a test release: LineageOS took back the official build" "Look for the reason. The next official build goes its normal way. To offer this one all the same, start \"Release or withdraw\"." >&2 ;; *) return 1 ;; esac; }      # gate: still official
auto() { local tag; tag=$(due); [ -z "$tag" ] || release "$tag"; }
stale() {       # whatever is broken on the way, silence for too long is a message
    local last day=never; last=$(jq 'map(.datetime) | max // 0' "$LIST"); [ $(($(date +%s) - last)) -ge $((STALE_DAYS * 86400)) ] || return 0
    [ "$last" = 0 ] || day=$(date -u -d "@$last" +%F)
    ask "Phones get no new ROM. The newest one is from: $day" "Look at the test releases that wait, at the last runs of \"ROM\" and \"Finish\", and whether LineageOS still brings builds for $DEVICE."; }
settled() {     # closes the issues that are done, so that the open ones are worth reading. $1: which titles (jq)
    local n; for n in $(gh issue list "${R[@]}" --state open --limit 100 --json number,title,author --jq ".[] | select(.author.is_bot and (.title | $1)) | .number"); do gh issue close "${R[@]}" "$n"; done; }
save_list() { cd "$HERE"; git add docs; git diff --cached --quiet && return 0; git -c user.name=steady-roms -c user.email=steady-roms@users.noreply.github.com commit -qm "$1"; again git push -q; }
online() {     # is the new list really where the phones look?
    for _ in $(seq 1 "${ONLINE_TRIES:-50}"); do curl -fsS "$URL?$(date +%s)" 2> /dev/null | cmp -s - "$LIST" && return 0; sleep "${PAUSE:-20}"; done
    echo "$URL still shows the old list. Look at Settings, Pages, and at the runs of \"pages build and deployment\"" >&2; return 1; }
release() {
    local d have; d=$(mktemp -d); gh release download "${R[@]}" "$1" -p update.json -p plan.json -D "$d"; have=$(gh release view "${R[@]}" "$1" --json assets --jq '.assets[] | "\(.digest) \(.name)"')
    grep -qxF "$(jq -r '"sha256:\(.files[0].sha256) \(.files[0].filename)"' "$d/update.json")" <<< "$have" || { echo "the ROM in update.json is not in $1 (withdrawn?): not offered to phones" >&2; return 1; }      # gate: the file is there
    python3 "$HERE/updates.py" add "$LIST" "$d/update.json"; jq -r '.ours[]' "$d/plan.json" > "$HERE/docs/last-good"
    save_list "$1 is out"; again gh release edit "${R[@]}" "$1" --prerelease=false --latest; rm -r "$d"      # in this order: if the list cannot be saved, "auto" finds this ROM again
    settled "(startswith(\"Left out\") | not) and (([scan(\"20[0-9]{6}\")] | max // \"\") <= \"$(cut -d- -f3 <<< "$1")\")"; online; }
pull() {
    local d zip; d=$(mktemp -d); gh release download "${R[@]}" "$1" -p update.json -D "$d"; zip=$(jq -r '.files[0].filename' "$d/update.json"); rm -r "$d"
    python3 "$HERE/updates.py" remove "$LIST" "$zip"; rm -f "$HERE/docs/last-good"; save_list "$1 withdrawn"
    for zip in $(gh release view "${R[@]}" "$1" --json assets --jq '.assets[].name | select(endswith(".zip"))'); do gh release delete-asset "${R[@]}" "$1" "$zip" --yes; done
    gh release edit "${R[@]}" "$1" --prerelease --title "$1 WITHDRAWN"
    echo "Phones forget it only when a newer good ROM is in the list. Correct the patches, then start the workflow \"ROM\" with force."; settled ". == \"Test release $1 waits\""; online; }

"$@"
