#!/usr/bin/env bash
# Run from the synced, patched TWRP root. Keep out/ for incremental rebuilds.
set -eo pipefail
export USE_CCACHE=1
export CCACHE_EXEC=/usr/bin/ccache
export CC_WRAPPER="$CCACHE_EXEC" CXX_WRAPPER="$CCACHE_EXEC"
export CCACHE_DIR="$HOME/.cache/li9-ccache"
export CCACHE_COMPILERCHECK=content
mkdir -p "$CCACHE_DIR"
"$CCACHE_EXEC" -M "${LI9_CACHE_SIZE:-3G}"
"$CCACHE_EXEC" -z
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
