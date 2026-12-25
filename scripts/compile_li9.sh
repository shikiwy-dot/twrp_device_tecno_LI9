#!/usr/bin/env bash
# Run from the synced, patched TWRP root. Keep out/ for incremental rebuilds.
set -eo pipefail
# Soong runs Ninja in a read-only mount namespace except for out/.
unset USE_CCACHE CCACHE_EXEC CC_WRAPPER CXX_WRAPPER CCACHE_TEMPDIR
export CCACHE_DIR="$PWD/out/li9-ccache"
if [[ ${LI9_NO_CACHE:-0} != 1 ]]; then
    if mkdir -p "$CCACHE_DIR/tmp" &&
        /usr/bin/ccache -M "${LI9_CACHE_SIZE:-3G}" &&
        /usr/bin/ccache -z; then
        export USE_CCACHE=1 CCACHE_EXEC=/usr/bin/ccache
        export CC_WRAPPER="$CCACHE_EXEC" CXX_WRAPPER="$CCACHE_EXEC"
        export CCACHE_COMPILERCHECK=content
        echo "Using ccache in $CCACHE_DIR"
    else
        echo "::warning::Compiler cache setup failed, continuing without it."
    fi
fi
export ALLOW_MISSING_DEPENDENCIES=true
export GOGC=50 GOMEMLIMIT="${GOMEMLIMIT:-14GiB}"
source build/envsetup.sh
lunch twrp_LI9-ap2a-eng \
    || lunch twrp_LI9-ap1a-eng \
    || lunch twrp_LI9-trunk_staging-eng \
    || lunch twrp_LI9-eng \
    || lunch twrp_LI9-userdebug
if command -v mka >/dev/null 2>&1; then
    mka vendorbootimage -j"${LI9_JOBS:-4}"
else
    m vendorbootimage -j"${LI9_JOBS:-4}"
fi
