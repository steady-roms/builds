# Settings for every script here. Money and safety limits first.
MAX_STARTS_PER_BUILD=2      # servers started for one official build
MAX_STARTS_PER_MONTH=7      # servers started in one calendar month
MAX_WAIT_MIN=330            # the runner stops waiting for the build after this; then the server is deleted
SWEEP_HOURS=6               # the sweepers delete any build server older than this; GitHub ends the build job after 355 minutes

DEVICE=x1s
VERSION=24.0                # another LineageOS version is never built by itself
SERVER_NAME=rom-build
SERVER_LABEL=purpose=rom-build
SERVER_TYPE=${SERVER_TYPE:-cpx62}   # 16 vCPU, 32 GB RAM, 640 GB disk
SERVER_PLACES="hel1 nbg1 fsn1"   # cheapest first
PRICE_EUR=${PRICE_EUR:-0.232}   # EUR for one started hour in hel1 with VAT; nbg1 and fsn1 cost 0.273. hcloud may show US dollars (0.248)
FAST_SWITCHES=yes           # compressed memory, faster settings for the build tools, the linker's cache. No difference in the ROM. Numbers in README
AUTO_RELEASE=no             # yes: a ROM with unchanged patches goes out by itself. Only after expected.txt was made from a ROM tested on a phone

# The signing tools: otatools.zip of one build that was looked at, kept in the release "tools-1". Change only on purpose.
OTATOOLS_SHA256=818a0f75694b2f9973a756cc4c192b4906fddd795de56fa5a231d8ca4eb57066
