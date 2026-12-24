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
    return 1
}

touch_setup() {
    : > "$TOUCH_LOG"
    touch_log "start pid $$"

    if grep -qiE "mtk-tpd|touch|focal|ft3683|gt9896" /proc/bus/input/devices 2>/dev/null; then
        touch_log "touch input already registered by platform ramdisk"
        return 0
    fi

    for ko in /lib/modules/adaptive-ts.ko /lib/modules/focaltech_ft3683g.ko /lib/modules/gt9896s.ko; do
        if try_insmod "$ko"; then
            touch_log "loaded $ko from /lib/modules"
        fi
    done

    if grep -qiE "mtk-tpd|touch|focal|ft3683|gt9896" /proc/bus/input/devices 2>/dev/null; then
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
    if [ ! -e "$dlkm_device" ]; then
        for cand in /dev/block/mapper/vendor_dlkm /dev/block/mapper/vendor_dlkm_a /dev/block/mapper/vendor_dlkm_b; do
            [ -e "$cand" ] && dlkm_device="$cand" && break
        done
    fi
    if [ -e "$dlkm_device" ]; then
        mkdir -p /mnt/vendor_dlkm_real
        mount -t erofs -o ro "$dlkm_device" /mnt/vendor_dlkm_real 2>/dev/null || \
            mount -t ext4 -o ro "$dlkm_device" /mnt/vendor_dlkm_real 2>/dev/null
        for ko in /mnt/vendor_dlkm_real/lib/modules/adaptive-ts.ko /mnt/vendor_dlkm_real/lib/modules/focaltech_ft3683g.ko /mnt/vendor_dlkm_real/lib/modules/gt9896s.ko; do
            try_insmod "$ko" && touch_log "loaded $ko from vendor_dlkm"
        done
    fi
    touch_log "touch_setup done"
}

: > "$LOG"
log "start pid $$"

touch_setup &

# Ensure mcDrvModule is loaded
if [ ! -e /dev/mobicore ]; then
    try_insmod /lib/modules/mcDrvModule.ko && log "loaded /lib/modules/mcDrvModule.ko"
fi

slot_suffix=$(getprop ro.boot.slot_suffix)
vendor_device="/dev/block/mapper/vendor${slot_suffix}"
attempts=0
while [ ! -e "$vendor_device" ] && [ "$attempts" -lt 1200 ]; do
    sleep 0.1
    attempts=$((attempts + 1))
done

if [ ! -e "$vendor_device" ]; then
    for candidate in /dev/block/mapper/vendor_a /dev/block/mapper/vendor_b /dev/block/mapper/vendor; do
        if [ -e "$candidate" ]; then
            vendor_device="$candidate"
            break
        fi
    done
fi

if [ ! -e "$vendor_device" ]; then
    log "fatal: no logical vendor device after ${attempts}00ms"
    exit 1
fi
log "using $vendor_device after ${attempts}00ms"

mkdir -p /mnt/vendor_real
if ! mountpoint -q /mnt/vendor_real 2>/dev/null; then
    mount -t erofs -o ro "$vendor_device" /mnt/vendor_real || \
        mount -t ext4 -o ro "$vendor_device" /mnt/vendor_real
    log "mounted vendor payload rc=$?"
fi

# Sync real ROM security patch & device props for KeyMint rollback checks
if command -v resetprop >/dev/null 2>&1; then
    if [ -f /mnt/vendor_real/build.prop ]; then
        real_vpatch=$(grep -m1 '^ro.vendor.build.security_patch=' /mnt/vendor_real/build.prop | cut -d= -f2)
        if [ -n "$real_vpatch" ]; then
            resetprop ro.vendor.build.security_patch "$real_vpatch"
            resetprop ro.build.version.security_patch "$real_vpatch"
            log "applied real security_patch=$real_vpatch"
        fi
    fi
    resetprop ro.product.device "TECNO-LI9"
    resetprop ro.product.model "TECNO LI9"
    resetprop ro.product.brand "TECNO"
    resetprop ro.product.manufacturer "TECNO"
    resetprop ro.product.name "LI9-OP"
    resetprop ro.hardware.gatekeeper "trustonic"
fi

# Mount persist RW for Trustonic mcRegistry
mkdir -p /mnt/vendor/persist
if ! mountpoint -q /mnt/vendor/persist 2>/dev/null; then
    mount -t ext4 /dev/block/by-name/persist /mnt/vendor/persist
    log "mounted persist read-write rc=$?"
fi

mkdir -p /mnt/vendor/persist/mcRegistry /data/vendor/mcRegistry
chown system:system /mnt/vendor/persist /mnt/vendor/persist/mcRegistry /data/vendor/mcRegistry 2>/dev/null
chmod 0771 /mnt/vendor/persist /mnt/vendor/persist/mcRegistry 2>/dev/null
chmod 0775 /data/vendor/mcRegistry 2>/dev/null

for node in /dev/mobicore /dev/mobicore-user /dev/t-base-tui /dev/teeperf; do
    if [ -e "$node" ]; then
        chown system:system "$node" 2>/dev/null
    fi
done
[ -e /dev/mobicore ] && chmod 0600 /dev/mobicore 2>/dev/null
[ -e /dev/mobicore-user ] && chmod 0666 /dev/mobicore-user 2>/dev/null
[ -e /dev/t-base-tui ] && chmod 0666 /dev/t-base-tui 2>/dev/null
[ -e /dev/teeperf ] && chmod 0660 /dev/teeperf 2>/dev/null

export LD_LIBRARY_PATH="/system/lib64:/mnt/vendor_real/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
log "LD_LIBRARY_PATH=$LD_LIBRARY_PATH"

mkdir -p /vendor/bin
if ! mountpoint -q /vendor/bin 2>/dev/null; then
    mount -o bind /mnt/vendor_real/bin /vendor/bin 2>/dev/null || true
fi

# Collect all .drbin files from vendor mcRegistry
set -- /mnt/vendor_real/bin/mcDriverDaemon --P1 /mnt/vendor/persist/mcRegistry
for drbin in /mnt/vendor_real/app/mcRegistry/*.drbin; do
    [ -f "$drbin" ] && set -- "$@" -r "$drbin"
done

if ! start_service mobicore "$@"; then
    log "fatal: mobicore direct service failed"
    exit 1
fi
mobicore_pid=$last_service_pid

if ! wait_property ro.vendor.trustonic.ready true 300; then
    log "fatal: Trustonic daemon did not become ready"
    exit 1
fi

# Wait for TWRP's fstab vendor-probe cycle to settle
attempts=0
while ! grep -qE "Settings storage is|Backup folder set to" /tmp/recovery.log 2>/dev/null && [ "$attempts" -lt 150 ]; do
    sleep 0.1
    attempts=$((attempts + 1))
done
log "recovery probe wait finished at ${attempts}00ms"

mkdir -p /vendor/bin /vendor/app
mountpoint -q /vendor/bin 2>/dev/null || mount -o bind /mnt/vendor_real/bin /vendor/bin || true
mountpoint -q /vendor/app 2>/dev/null || mount -o bind /mnt/vendor_real/app /vendor/app || true

if [ -x /mnt/vendor_real/bin/hw/vendor.trustonic.tee-service ]; then
    start_service vendor.trustonic.tee /mnt/vendor_real/bin/hw/vendor.trustonic.tee-service || true
fi

KEYMINT_BIN=""
for km in \
    /vendor/bin/hw/android.hardware.security.keymint@3.0-service.trustonic_norkp \
    /mnt/vendor_real/bin/hw/android.hardware.security.keymint@3.0-service.trustonic_norkp \
    /vendor/bin/hw/android.hardware.security.keymint@3.0-service.trustonic \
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
    /vendor/bin/hw/android.hardware.gatekeeper-service.trustonic \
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
