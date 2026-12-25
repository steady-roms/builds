#!/bin/bash
# The smallest test that costs money, about one cent: creates the cheapest server with the real server.sh, logs in once, deletes it.
# Needs hcloud with a context named "rom" for an empty project. The GitHub part is a stand-in: nothing is written there.
set -uo pipefail
export HCLOUD_CONTEXT=${HCLOUD_CONTEXT:-rom}; unset HCLOUD_TOKEN
[ -z "$(hcloud server list -o noheader 2>&1)" ] || { echo "the context \"$HCLOUD_CONTEXT\" is missing, or its project is not empty: nothing done"; exit 1; }
HERE=$(cd "$(dirname "$0")/.." && pwd); X=$(mktemp -d); mkdir "$X/bin" "$X/f"; cp "$HERE/test/fake/gh" "$X/bin/"
export FAKE=$X/f PATH=$X/bin:$PATH REPO=ORG/x GITHUB_SHA=0 STATE_DIR=$X/state SERVER_TYPE=cx23 PRICE_EUR=0.012
trap '"$HERE/server.sh" down; echo "servers in this project now:"; hcloud server list; rm -rf "${X:?}"' EXIT
"$HERE/server.sh" up "$(python3 "$HERE/plan.py" decide | jq -r .build)" || exit 1
for _ in $(seq 1 20); do "$HERE/server.sh" s uname -a && { echo "login works, and the server showed the host key that was made here"; exit 0; }; sleep "${PAUSE:-10}"; done
echo "NO LOGIN"; exit 1
