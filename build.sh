#!/bin/bash
# Runs as root on the rented Ubuntu 24.04 server, in /root. There is no secret on this machine.
# Compiles the complete ROM from source. out/ is always empty at the start; only the compiler cache comes from an earlier build.
# The file "state" always says where it is; its last line is OK or FAILED <step>.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1; R=$PWD JOB=$R/job L=$R/los
. "$JOB/config.sh"; . "$JOB/cache.env"       # CACHE_URL, or nothing
mkdir -p "$R/result" "$R/bin"; exec > "$R/run.log" 2>&1 < /dev/null
export HOME=$R PATH=$R/bin:$PATH DEBIAN_FRONTEND=noninteractive USE_CCACHE=1 CCACHE_EXEC=$R/bin/cc-cache CCACHE_DIR=$R/ccache WITH_GMS=true
export BUILD_USERNAME=rom BUILD_HOSTNAME=server
STEP=setup LTO=thinlto-cache       # the linker's own cache in out/soong; it is kept inside the compiler cache
state() { echo "$*" > "$R/state.new"; mv "$R/state.new" "$R/state"; echo "$(date +%s) $(date -u +%T) $*" >> "$R/result/times.txt"; }
step() { STEP=$1; state "RUNNING $1"; }
trap '[ "$(cat "$R/state")" = OK ] || state "FAILED $STEP"' EXIT      # also when a script of the source tree ends this shell

load_cache() {
    [ -n "$CACHE_URL" ] || return 1
    mkdir -p "$R/cc" && cd "$R/cc" && curl -fsSL --retry 5 --retry-all-errors -O "$CACHE_URL/SHA256SUMS" \
        && cut -c67- SHA256SUMS | xargs -P 8 -I{} curl -fsSL --retry 5 --retry-all-errors --speed-limit 500000 --speed-time 60 --max-time 1500 -O "$CACHE_URL/{}" \
        && sha256sum -c --quiet SHA256SUMS && cut -c67- SHA256SUMS | xargs cat | tar -C "$R" -xf - && touch "$R/cache-loaded" || return 1
    [ ! -f "$R/ccache/$LTO.tar.zst" ] || { tar -C "$R" -I zstd -xf "$R/ccache/$LTO.tar.zst" || rm -rf "${R:?}/$LTO"; rm "$R/ccache/$LTO.tar.zst"; }
    echo "$(date +%s) $(date -u +%T) cache loaded" >> "$R/result/times.txt"; }
try() { for _ in $(seq 1 "${TRIES:-15}"); do "$@" && return 0; sleep "${PAUSE:-20}"; done; return 1; }

step setup
swapon --show | grep -q . || { fallocate -l 64G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile; } || exit 1
if [ "$FAST_SWITCHES" = yes ]; then
    # Not SKIP_ABI_CHECKS and DISABLE_STUB_VALIDATION: they save 4 minutes, but then 40 files are no longer the same as in the official ROM.
    export SOONG_INCREMENTAL_ANALYSIS=false NINJA_HIGHMEM_NUM_JOBS=4 USE_THINLTO_CACHE=true
fi
try apt-get update -q; try apt-get install -yq bc bison build-essential ccache curl flex g++-multilib gcc-multilib git git-lfs gnupg gperf imagemagick protobuf-compiler python3-protobuf \
    lib32readline-dev lib32z1-dev libdw-dev libelf-dev lz4 libsdl1.2-dev libssl-dev libxml2 libxml2-utils lzop pngcrush rsync schedtool squashfs-tools xsltproc zip zlib1g-dev \
    openjdk-21-jdk-headless python-is-python3 unzip zstd || exit 1
if [ "$FAST_SWITCHES" = yes ]; then       # compressed RAM as the first swap; without it the build is only slower
    TRIES=3 try apt-get install -yq "linux-modules-extra-$(uname -r)" && modprobe zram && dev=$(zramctl --find --size 24G --algorithm lz4) && mkswap "$dev" && swapon -p 100 "$dev" \
        && sysctl -w vm.page-cluster=0 vm.swappiness=180 vm.watermark_boost_factor=0 vm.watermark_scale_factor=125      # only for swap in memory: read single pages, start early
fi
# ccache gives up on every file that is compiled with -fprofile-list: all of external/cronet, about 17 minutes in each build. The option only
# says what a coverage build counts, and this is none. So it is left out; the compiled files are the same (compared on 25 Dec 2026).
printf '#!/bin/bash\na=(); for x; do [[ $x == -fprofile-list=* ]] || a+=("$x"); done; exec /usr/bin/ccache "${a[@]}"\n' > "$R/bin/cc-cache" && chmod +x "$R/bin/cc-cache" || exit 1
try curl -fsS -o "$R/bin/repo" https://storage.googleapis.com/git-repo-downloads/repo && chmod +x "$R/bin/repo" || exit 1
git config --global user.name rom; git config --global user.email rom@localhost; git config --global color.ui false; git lfs install
git config --global http.lowSpeedLimit 1; git config --global http.lowSpeedTime 300       # a download that has gone silent ends after 5 minutes and is tried again

step source
load_cache & cache=$!
mkdir -p "$L"; cd "$L" || exit 1
try repo init -q -u https://github.com/LineageOS/android.git -b "lineage-$VERSION" --git-lfs --depth=1 || exit 1
mkdir -p .repo/local_manifests && cp "$JOB/extras.xml" .repo/local_manifests/ && cp "$JOB/pinned.xml" .repo/manifests/pinned.xml || exit 1
repo init -q -m pinned.xml --depth=1 --git-lfs || exit 1
# The compiler package alone is 4.7 GB and takes 11 minutes, so repo is told to start with the three biggest projects ("seconds they took last
# time"), loads eight at a time and unpacks alongside: 10 to 14 instead of 18.5 minutes. More at a time only brings refusals (429) from Google.
printf '{"platform/prebuilts/clang/host/linux-x86": 1e9, "platform/prebuilts/rust-toolchain/linux-x86": 1e8, "platform/prebuilts/sdk": 1e7}' > .repo/.repo_fetchtimes.json
try repo sync --no-manifest-update --interleaved -c -j8 --no-tags --no-clone-bundle || exit 1
try git -C external/openeuicc submodule update --init --recursive || exit 1
repo manifest -r -o "$R/result/build-manifest.xml"
rm -rf vendor/extra; mkdir -p vendor && cp -r "$JOB/vendor_extra" vendor/extra || exit 1
wait $cache || { echo "no compiler cache: the build takes longer, the result is the same"; rm -rf "$R/ccache"; }
rm -rf "$R/cc"; ccache -M 60G; ccache -z

step patch
while read -r f; do p=${f#"$JOB/patches/"}; git -C "$L/$(dirname "$p")" apply "$f" || exit 1; done < <(find "$JOB/patches" -name ours.patch)
# Settings of the build tools that make no difference to the ROM (measured, and every result compared, on 25 Dec 2026). If one of these lines looks
# different in the source one day, nothing breaks; that part is only slower again.
if [ "$FAST_SWITCHES" = yes ]; then
    # The analysis needs 28 GB, but lets its memory grow to 50 before it tidies up, and the server has 32: with this and the swap settings above 5 instead of 12 minutes
    sed -i 's/^\tinvocationEnv := make(map\[string\]string)$/&\n\tinvocationEnv["GOGC"] = "40"/' build/soong/ui/build/soong.go
    # Java tools: one thread tidies up instead of many (R8 -20 % of its computing time, Kotlin -15 %), and thousands of short steps (turbine, jarjar)
    # no longer optimise themselves (-60 %). Not in javaVmFlagsList: Make has the same list and stops the build when they differ.
    sed -i 's/"-J-XX:+UseDynamicNumberOfGCThreads",/"-J-XX:+UseSerialGC",/; s/"-JXX:+UseDynamicNumberOfGCThreads",/"-JXX:+UseSerialGC", "-JXX:+UseTransparentHugePages",/' build/soong/java/config/config.go
    sed -i -E 's/ -jar \$\{config\.(TurbineJar|JarjarCmd)\}/ -XX:+UseSerialGC -XX:TieredStopAtLevel=1&/' build/soong/java/builder.go
    sed -i 's/"-J-Xmx${KotlincHeapSize}"/"-J-Xmx${KotlincHeapSize} -J-XX:+UseSerialGC"/' build/soong/java/config/kotlin.go
    sed -i 's/cache_size=10%:cache_size_bytes=10g/cache_size=50%:cache_size_bytes=40g/' build/soong/cc/lto.go       # room for the linker's cache
    [ "$(git -C build/soong diff --numstat | awk '{n+=$1} END{print n+0}')" = 7 ] || echo "NOTE: a speed setting no longer fits build/soong, see build.sh" >> "$R/result/times.txt"
fi

# This also downloads the microG apps. Their script saves an error page as if it were an app, keeps files that are there already, and
# stops only through "set -e", which bash ignores in front of && and || and after if. So: nothing of that kind here, and fresh files each time.
step prepare
for _ in 1 2 3 4 5; do
    rm -f vendor/partner_gms/*/*.apk
    ( set +u; . build/envsetup.sh; breakfast "$DEVICE" ); rc=$?
    [ $rc != 0 ] || break; sleep "$((${PAUSE:-20} * 3))"
done
[ $rc = 0 ] || exit 1

step build
start=$(date +%s); had=$(ls -d "$R/$LTO" 2> /dev/null); [ ! -d "$R/$LTO" ] || { mkdir -p out/soong && mv "$R/$LTO" out/soong/; }
( set +u; . build/envsetup.sh; breakfast "$DEVICE" && m target-files-package ); rc=$?
cp out/{build.trace.gz,soong.log,siso_metrics.json,error.log} "$R/result/" 2> /dev/null; df -BG "$R" > "$R/result/df.txt"; ccache --print-stats > "$R/result/ccache.txt"
[ $rc = 0 ] || { tail -c 20000 out/error.log; exit 1; }
[ ! -f "$R/cache-loaded" ] || awk '/^(direct|preprocessed)_cache_hit/{h+=$2} /^cache_miss/{m+=$2} END{if (h+m) printf "%d\n", 100*h/(h+m)}' "$R/result/ccache.txt" > "$R/result/hit"
ccache --evict-older-than "$(( $(date +%s) - start + 60 ))s"        # keep only what this build used
[ ! -d out/soong/$LTO ] || { [ -n "$had" ] || rm -f "$R/result/hit"; find out/soong/$LTO -type f ! -newerat "@$start" -delete; tar -C out/soong -I 'zstd -T0' -cf "$CCACHE_DIR/$LTO.tar.zst" $LTO; }

step result
tf=out/target/product/$DEVICE/obj/PACKAGING/target_files_intermediates/lineage_$DEVICE-target_files.zip
unzip -tq "$tf" META/misc_info.txt && ln "$tf" "$R/result/target_files.zip" && cd "$R/result" && sha256sum target_files.zip > target_files.sha256 || exit 1
state OK
