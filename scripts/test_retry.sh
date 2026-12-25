#!/usr/bin/env bash
# Exercise retry behavior using a dummy build in an isolated temporary folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp "$src/run_li9.sh" "$tmp/"
cd "$tmp"
cat >compile_li9.sh <<'TEST'
echo "${LI9_NO_CACHE:-0}" >> calls
if [[ ${LI9_NO_CACHE:-0} == 1 ]]; then
    [[ -f out/partial ]] || exit 99
    exit "${RETRY_RC:-0}"
fi
touch out/partial
echo "$MESSAGE" >&2
exit "$RESULT"
TEST
check() {
    local rc=0
    : >calls
    MESSAGE="$1" RESULT="$2" RETRY_RC="$3" bash run_li9.sh >test.log 2>&1 || rc=$?
    [[ "$rc" == "$4" && "$(tr -d '\r\n' <calls)" == "$5" ]] || {
        cat test.log calls; echo "Unexpected exit $rc"; exit 1
    }
}
unset LI9_NO_CACHE
check 'ok' 0 0 0 0
check 'clang: error: compile failure' 8 0 8 0
check 'ccache: error: Failed to create directory: Read-only file system' 1 0 0 01
check 'ccache: error: write failed' 1 7 7 01
echo 'Build retry tests passed.'
