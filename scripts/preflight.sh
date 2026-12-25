#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n recovery/root/system/bin/twrp_trustonic_setup.sh
bash -n scripts/compile_li9.sh
bash -n scripts/run_li9.sh
bash scripts/test_retry.sh
for patch in patches/recovery.patch patches/vold.patch; do
    git apply --numstat "$patch" >/dev/null
done
if [[ -n "${1:-}" ]]; then
    releases=$1
else
    releases=$(mktemp)
    trap 'rm -f "$releases"' EXIT
    curl --retry 3 --connect-timeout 15 --max-time 45 -fsSL \
        https://raw.githubusercontent.com/TeamWin/android_cts/android-14.1/tests/tests/os/assets/platform_releases.txt \
        -o "$releases"
fi
id=$(awk '/^PLATFORM_VERSION := / {print $3}' BoardConfig.mk)
test -n "$id"
grep -Fxq "$id" "$releases" || { echo "CTS release not supported: $id"; exit 1; }
python3 - <<'PY'
from pathlib import Path
import xml.etree.ElementTree as ET
for xml in Path('recovery/root').glob('*/etc/vintf/**/*.xml'):
    ET.parse(xml)
for file in Path('recovery/root').rglob('*'):
    if file.suffix in ('.sh', '.rc') and b'/cmode' in file.read_bytes():
        raise SystemExit('Unexpected USB mode change: '+str(file))
PY
echo "Preflight passed for TeamWin $id"
