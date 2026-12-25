#!/system/bin/sh

LOG=/tmp/twrp_trustonic_setup.log
TOUCH_LOG=/tmp/twrp_touch_setup.log

log() {
    echo "twrp_trustonic_setup: $*" > /dev/kmsg 2>/dev/null
    echo "$(cut -d' ' -f1 /proc/uptime) $*" >> "$LOG"
}

touch_log() {
    echo "twrp_touch_setup: $*" > /dev/kmsg 2>/dev/null
    echo "$(cut -d' ' -f1 /proc/uptime) $*" >> "$TOUCH_LOG"
}

umask 077

start_service() {
    service_name=$1
    shift
    : > "/tmp/${service_name}.log"
    setsid "$@" </dev/null >> "/tmp/${service_name}.log" 2>&1 &
    last_service_pid=$!
    sleep 0.5
    if ! kill -0 "$last_service_pid" 2>/dev/null; then
        log "$service_name direct start failed; see /tmp/${service_name}.log"
        return 1
    fi
    log "$service_name stable direct pid $last_service_pid"
    return 0
}

wait_property() {
    property_name=$1
    expected_value=$2
    limit=$3
    attempts=0
    while [ "$attempts" -lt "$limit" ]; do
        property_value=$(getprop "$property_name")
        if [ -n "$property_value" ] && { [ -z "$expected_value" ] || [ "$property_value" = "$expected_value" ]; }; then
            log "$property_name=$property_value after ${attempts}00ms"
            return 0
        fi
        sleep 0.1
        attempts=$((attempts + 1))
    done
    log "timeout waiting for $property_name (now '$(getprop "$property_name")')"
    return 1
}

try_insmod() {
    ko_path=$1
    [ -f "$ko_path" ] || return 1
    out=$(insmod "$ko_path" 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ] || echo "$out" | grep -qi "file exists"; then
        return 0
    fi
    touch_log "insmod $ko_path rc=$rc out=$out"
    return 1
}

touch_setup() {
    : > "$TOUCH_LOG"
    touch_log "start pid $$"
    touch_log "initial input devices:"
    cat /proc/bus/input/devices >> "$TOUCH_LOG" 2>&1 || true

    if grep -qiE "mtk-tpd|focal|ft3683|gt9896" /proc/bus/input/devices 2>/dev/null; then
        touch_log "touch input already registered by patched platform ramdisk"
        return 0
    fi

    for ko in /lib/modules/adaptive-ts.ko /lib/modules/focaltech_ft3683g.ko /lib/modules/gt9896s.ko; do
        if try_insmod "$ko"; then
            touch_log "loaded $ko from /lib/modules"
        fi
    done

    if grep -qiE "mtk-tpd|focal|ft3683|gt9896" /proc/bus/input/devices 2>/dev/null; then
        touch_log "touch registered after /lib/modules insmod"
        return 0
    fi

    slot_suffix=$(getprop ro.boot.slot_suffix)
    dlkm_device="/dev/block/mapper/vendor_dlkm${slot_suffix}"
    dlkm_attempts=0
    while [ ! -e "$dlkm_device" ] && [ "$dlkm_attempts" -lt 600 ]; do
        sleep 0.1
        dlkm_attempts=$((dlkm_attempts + 1))
    done
    if [ -e "$dlkm_device" ]; then
        mkdir -p /mnt/vendor_dlkm_real
        mount -t erofs -o ro "$dlkm_device" /mnt/vendor_dlkm_real 2>/dev/null || \
            mount -t ext4 -o ro "$dlkm_device" /mnt/vendor_dlkm_real 2>/dev/null
        for ko in /mnt/vendor_dlkm_real/lib/modules/adaptive-ts.ko /mnt/vendor_dlkm_real/lib/modules/focaltech_ft3683g.ko /mnt/vendor_dlkm_real/lib/modules/gt9896s.ko; do
            try_insmod "$ko" && touch_log "loaded $ko from vendor_dlkm"
        done
    fi
    touch_log "final input devices:"
    cat /proc/bus/input/devices >> "$TOUCH_LOG" 2>&1 || true
    touch_log "touch_setup done"
}

: > "$LOG"
log "start pid $$"

touch_setup &
setprop recovery.trustonic.ready 0

# Ensure mcDrvModule is loaded
if [ ! -e /dev/mobicore ]; then
    try_insmod /lib/modules/mcDrvModule.ko && log "loaded /lib/modules/mcDrvModule.ko"
fi

slot_suffix=$(getprop ro.boot.slot_suffix)
case "$slot_suffix" in
    _a|_b) ;;
    *) log "Unknown slot"; exit 1 ;;
esac
vendor_device="/dev/block/mapper/vendor${slot_suffix}"
attempts=0
while [ ! -e "$vendor_device" ] && [ "$attempts" -lt 1200 ]; do
    sleep 0.1
    attempts=$((attempts + 1))
done

if [ ! -e "$vendor_device" ]; then
    log "fatal: no logical vendor device after ${attempts}00ms"
    exit 1
fi
log "using $vendor_device after ${attempts}00ms"

mkdir -p /mnt/vendor_real
if ! grep -q ' /mnt/vendor_real ' /proc/mounts; then
    mount -t erofs -o ro "$vendor_device" /mnt/vendor_real || \
        mount -t ext4 -o ro "$vendor_device" /mnt/vendor_real
    log "mounted vendor payload rc=$?"
fi

# This port was tested against the LI9 Android 15 October SPL only.
grep -qx 'ro.vendor.build.security_patch=2025-10-01' /mnt/vendor_real/build.prop || {
    log "Unsupported vendor security patch"; exit 1
}
# Mount persist RW with exact stock Android 15 options so Trustonic Gatekeeper
# can update failure_records.dat in-place without changing owner/mode/SELinux label.
# Never create files/directories under userdata or chown/chmod persist.
mkdir -p /mnt/vendor/persist
if ! grep -q ' /mnt/vendor/persist ' /proc/mounts; then
    mount -t ext4 -o rw,nosuid,nodev,noatime,nodelalloc,noauto_da_alloc,commit=1 /dev/block/by-name/persist /mnt/vendor/persist || exit 1
elif grep -qE ' /mnt/vendor/persist [^ ]+ [^ ]*\bro\b' /proc/mounts; then
    mount -o remount,rw /mnt/vendor/persist || exit 1
fi
log "persist mount: $(grep ' /mnt/vendor/persist ' /proc/mounts)"
[ -d /mnt/vendor/persist/mcRegistry ] || { log "fatal: missing /mnt/vendor/persist/mcRegistry"; exit 1; }
[ -f /mnt/vendor/persist/mcRegistry/Store_1.tf ] || log "warn: Store_1.tf missing"
[ -f /mnt/vendor/persist/mcRegistry/failure_records.dat ] || log "warn: failure_records.dat missing"

for node in /dev/mobicore /dev/mobicore-user /dev/t-base-tui /dev/teeperf; do
    if [ -e "$node" ]; then
        chown system:system "$node" 2>/dev/null
    fi
done
[ -e /dev/mobicore ] && chmod 0600 /dev/mobicore 2>/dev/null
[ -e /dev/mobicore-user ] && chmod 0666 /dev/mobicore-user 2>/dev/null
[ -e /dev/t-base-tui ] && chmod 0666 /dev/t-base-tui 2>/dev/null
[ -e /dev/teeperf ] && chmod 0660 /dev/teeperf 2>/dev/null

# Use the same libbinder as recovery's service manager.
mkdir -p /tmp/vlibs || exit 1
chmod 0755 /tmp/vlibs || exit 1
ln -sf /system/lib64/libbinder.so /tmp/vlibs/libbinder.so || exit 1
export LD_LIBRARY_PATH="/tmp/vlibs:/mnt/vendor_real/lib64:/system/lib64"
log "LD_LIBRARY_PATH=$LD_LIBRARY_PATH"

# mcDriverDaemon hardcodes /vendor/app/mcRegistry; bind-mount only if missing
if [ ! -d /vendor/app/mcRegistry ]; then
    mkdir -p /vendor/app
    mount -o bind /mnt/vendor_real/app /vendor/app || exit 1
    log "bind-mounted /vendor/app rc=$?"
fi

# Only ROM-configured drivers present on this LI9, in OEM order.
set -- /mnt/vendor_real/bin/mcDriverDaemon --P1 /mnt/vendor/persist/mcRegistry
[ -f "/mnt/vendor_real/app/mcRegistry/06090000000000000000000000000000.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/06090000000000000000000000000000.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/06090000000000000000000000000000.drbin"
[ -f "/mnt/vendor_real/app/mcRegistry/020f0000000000000000000000000000.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/020f0000000000000000000000000000.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/020f0000000000000000000000000000.drbin"
[ -f "/mnt/vendor_real/app/mcRegistry/05120000000000000000000000000001.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/05120000000000000000000000000001.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/05120000000000000000000000000001.drbin"
[ -f "/mnt/vendor_real/app/mcRegistry/05070000000000000000000000000000.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/05070000000000000000000000000000.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/05070000000000000000000000000000.drbin"
[ -f "/mnt/vendor_real/app/mcRegistry/030c0000000000000000000000000000.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/030c0000000000000000000000000000.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/030c0000000000000000000000000000.drbin"
[ -f "/mnt/vendor_real/app/mcRegistry/40188311faf343488db888ad39496f9a.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/40188311faf343488db888ad39496f9a.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/40188311faf343488db888ad39496f9a.drbin"
[ -f "/mnt/vendor_real/app/mcRegistry/5020170115e016302017012521300000.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/5020170115e016302017012521300000.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/5020170115e016302017012521300000.drbin"
[ -f "/mnt/vendor_real/app/mcRegistry/07210000000000000000000000000000.drbin" ] && [ ! -L "/mnt/vendor_real/app/mcRegistry/07210000000000000000000000000000.drbin" ] || exit 1
set -- "$@" -r "/mnt/vendor_real/app/mcRegistry/07210000000000000000000000000000.drbin"

if ! start_service mobicore "$@"; then
    log "fatal: mobicore direct service failed"
    exit 1
fi
mobicore_pid=$last_service_pid

if ! wait_property ro.vendor.trustonic.ready true 300; then
    log "fatal: Trustonic daemon did not become ready"
    exit 1
fi

# Start Trustonic TEE, KeyMint 3.0, and Gatekeeper directly from /mnt/vendor_real
# (no deadlock waiting for /tmp/recovery.log, and immune to /vendor mount churn)
if [ -x /mnt/vendor_real/bin/hw/vendor.trustonic.tee-service ]; then
    start_service vendor.trustonic.tee /mnt/vendor_real/bin/hw/vendor.trustonic.tee-service || exit 1
fi

KEYMINT_BIN=""
for km in \
    /mnt/vendor_real/bin/hw/android.hardware.security.keymint@3.0-service.trustonic_norkp \
    /mnt/vendor_real/bin/hw/android.hardware.security.keymint@3.0-service.trustonic; do
    if [ -x "$km" ]; then
        KEYMINT_BIN="$km"
        break
    fi
done

if [ -z "$KEYMINT_BIN" ] || ! start_service vendor.keymint-trustonic "$KEYMINT_BIN"; then
    log "fatal: KeyMint direct service failed ($KEYMINT_BIN)"
    exit 1
fi
keymint_pid=$last_service_pid

GATEKEEPER_BIN=""
for gk in \
    /mnt/vendor_real/bin/hw/android.hardware.gatekeeper-service.trustonic; do
    if [ -x "$gk" ]; then
        GATEKEEPER_BIN="$gk"
        break
    fi
done

if [ -z "$GATEKEEPER_BIN" ] || ! start_service vendor.gatekeeper-default "$GATEKEEPER_BIN"; then
    log "fatal: Gatekeeper direct service failed ($GATEKEEPER_BIN)"
    exit 1
fi
gatekeeper_pid=$last_service_pid

sleep 1
for service_pid in "$mobicore_pid" "$keymint_pid" "$gatekeeper_pid"; do
    if ! kill -0 "$service_pid" 2>/dev/null; then
        log "fatal: Trustonic process $service_pid exited during stabilization"
        exit 1
    fi
done

setprop recovery.trustonic.ready 1
log "complete: mobicore=$mobicore_pid keymint=$keymint_pid gatekeeper=$gatekeeper_pid"

while kill -0 "$mobicore_pid" 2>/dev/null && \
      kill -0 "$keymint_pid" 2>/dev/null && \
      kill -0 "$gatekeeper_pid" 2>/dev/null; do
    sleep 5
done
setprop recovery.trustonic.ready 0
log "fatal: a required Trustonic process exited after startup"
exit 1
