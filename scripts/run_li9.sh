#!/usr/bin/env bash
# Retry only ccache-specific failures. Preserve the current checkout and Ninja output.
set -euo pipefail
script="$(dirname "$0")/compile_li9.sh"
mkdir -p out
log=out/li9-build.log
if bash "$script" 2>&1 | tee "$log"; then
    exit 0
else
    rc=$?
fi
if [[ ${LI9_NO_CACHE:-0} != 1 ]] && grep -Eq 'ccache: (error|fatal):' "$log"; then
    echo "::warning::ccache failed. Retrying once without compiler wrappers on this runner."
    LI9_NO_CACHE=1 bash "$script"
else
    exit "$rc"
fi
