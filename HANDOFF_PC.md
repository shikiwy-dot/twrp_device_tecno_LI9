# TWRP 14.1 Handoff for TECNO LI9 (PC + USB Session)

This folder is a self-contained handoff from the on-device Android session so the PC agent can immediately continue testing, repacking, and debugging over **Fastboot + ADB**.

---

## 1. Verified Device Facts (Observed via Root on Live Device)
- **Device:** TECNO Pova 6 Pro 5G (`TECNO LI9` / `TECNO-LI9` / `LI9-OP`)
- **SoC / Platform:** MediaTek `mt6833` (`arm64`, `armv8-a`)
- **OS & Kernel:** Android 15 (SDK 35), GKI Kernel `6.6.66-android15-2-g65391963-ab90606082`
- **Real Security Patch:** `2025-10-01` (from `/system/build.prop` and `/vendor/build.prop`; note: userspace `getprop` on rooted OS showed `2026-11-05` only because of `playintegrityfix`/`tricky_store`)
- **Partition Scheme:** A/B + Virtual A/B + Dynamic Partitions (`super` size `10276044800`, group `main` size `10273947648`), active slot `_a`
- **Bootloader / AVB:**
  - `vbmeta_a` magic `AVB0`, `flags=0x3` (verification & hashtree disabled)
  - `boot_a` (40 MB, header v4): kernel only (`ramdisk_size=0`), used for KernelSU root
  - `init_boot_a` (8 MB): all zeros (`0x00`)
  - `vendor_boot_a` (64 MB / `67108864` bytes, header v4): dual-ramdisk layout:
    - `Ramdisk[0]`: `type=1 (PLATFORM)`, `name=''`, `7248027` bytes (LZ4 legacy), contains all 194 kernel `6.6.66` `.ko` modules + `first_stage_ramdisk/fstab.mt6833`
    - `Ramdisk[1]`: `type=2 (RECOVERY)`, `name='recovery'`
    - `hdr_ver=4`, `page_size=4096`, `k_addr=0x40080000`, `r_addr=0x51100000`, `tags_addr=0x47c80000`, `dtb_addr=0x47c80000`, `cmdline='bootopt=64S3,32N2,64N2'`
- **Verified Stock SHA256 Hashes:**
  - `vendor_boot_stock.img`: `594f2c5ce9606b586ee5cd4bf4811499f996067e2e3bb9908ec270c2c8d838fd`
  - `Ramdisk[0] (PLATFORM)` (`7248027` bytes): `300800b9a7f787654c87a6354e7591f14ac0774d24dc00613dabf11b11f694ee`
  - `DTB` (`193715` bytes): `6228198ee03debdad99c0087d16e5c6bec25f76e499b3c760fbfc3155454d22b`
- **Display & Touch & Kernel Support (`/proc/config.gz`):**
  - Screen: `1080x2436`, panel `nt37703a_fhdp_dsi_vdo_tm_tm_120hz_li9`, `/dev/dri/card0` (`mediatek_drm`), backlight `/sys/class/leds/lcd-backlight/brightness` (`max_brightness=511`)
  - `CONFIG_DRM_FBDEV_EMULATION` is **NOT** set (`# CONFIG_DRM_FBDEV_EMULATION is not set` — TWRP uses DRM `/dev/dri/card0`)
  - Touch modules: `adaptive-ts.ko`, `focaltech_ft3683g.ko`, `gt9896s.ko` (`mtk-tpd`)
  - Kernel initrd decompression: `CONFIG_RD_GZIP=y`, `CONFIG_RD_LZ4=y`, `CONFIG_RD_ZSTD=y`
- **Encryption & TEE Stack (FBE v2 + `inlinecrypt_optimized` + `metadata_encryption` on `f2fs`):**
  - TEE kernel driver: `mcDrvModule.ko` (`/dev/mobicore`, `/dev/mobicore-user`, `/dev/t-base-tui`)
  - TEE daemon: `/vendor/bin/mcDriverDaemon --P1 /mnt/vendor/persist/mcRegistry -r /vendor/app/mcRegistry/*.drbin`
  - TEE AIDL service: `/vendor/bin/hw/vendor.trustonic.tee-service`
  - KeyMint 3.0 AIDL: `/vendor/bin/hw/android.hardware.security.keymint@3.0-service.trustonic_norkp`
  - Gatekeeper AIDL: `/vendor/bin/hw/android.hardware.gatekeeper-service.trustonic`
  - `/mnt/vendor/persist` must be mounted **read-write** (`ext4`) for `mcRegistry/Store_1.tf`

---

## 2. Files in This Workspace & GitHub Links
- **GitHub Device Tree & CI Repo:** `https://github.com/shikiwy-dot/twrp_device_tecno_LI9`
- **GitHub Release (`build-2`):** `https://github.com/shikiwy-dot/twrp_device_tecno_LI9/releases/tag/build-2`
- **Local Files Here:**
  - `vendor_boot_stock.img` — exact stock backup (`67108864` bytes). Always keep this ready for `fastboot flash vendor_boot_a vendor_boot_stock.img`.
  - `twrp-TECNO-LI9-vendor_boot-v1.img` — first successful TWRP 14.1 CI build (`build-2`, `67108864` bytes, `sha256: c8fa35e3660464034bdf9db77f14a64378f76b64dfeb4ef363514eaa4f623a67`).
  - `device_tree/` — full TWRP 14.1 device tree (`BoardConfig.mk`, `device.mk`, `twrp_LI9.mk`, `recovery/root/...`, `prebuilt/dtb/dtb`, `prebuilt/ramdisk_platform.lz4`, `scripts/repack_vendor_boot.py`, `.github/workflows/build_twrp.yml`).
  - `chat_transcript_redacted.jsonl` — redacted conversation history from the Android session (all GitHub tokens stripped).

---

## 3. What Happened with `v1` (`twrp-TECNO-LI9-vendor_boot-v1.img`)
1. `twrp-TECNO-LI9-vendor_boot-v1.img` was flashed to `vendor_boot_a` (with `sha256` readback verified).
2. Rebooting to recovery via `reboot recovery` wrote `boot-recovery` BCB to `/misc`, and the phone **hung on the boot logo** (did not enter TWRP UI; user restored `vendor_boot_stock.img` which entered stock recovery, cleared BCB, and booted Android normally — normal Android boot is safe because `Ramdisk[0]` is byte-for-byte stock).
3. **Root-cause candidates identified (why `v1` hung on logo):**
   - **Total `vendor_ramdisk` size exceeded 32 MB:**
     - Stock `vendor_boot` has `v_ramdisk_sz = 29,910,735` bytes (`28.53 MB`).
     - `v1` had `v_ramdisk_sz = 40,533,745` bytes (`38.66 MB` — `Ramdisk[1]` alone was `33.29 MB` LZ4 / `91.16 MB` decompressed, heavily due to `47.45 MB` in `system/lib64`, `26.20 MB` in `system/bin`, `5.00 MB` in `twres/fonts`).
     - MediaTek `lk` (`0x51100000` ramdisk load address) or reserved-memory bounds (`mblock-16` / `mblock-17` / `mblock-8` around `0x48080000..0x48e00000`, total `0x51100000 + size`) or `lk` decompressor buffer may truncate/reject `v_ramdisk_sz > 32 MB` or `decompressed > 64 MB`.
     - **Good news:** Kernel supports `CONFIG_RD_GZIP=y` and `CONFIG_RD_ZSTD=y`! Repacking `Ramdisk[1]` with `gzip -9` or `zstd` (and/or pruning non-essential bloat from `Ramdisk[1]`) immediately brings total `v_ramdisk_sz` well below `28 MB` **without a 50-minute recompile**.
   - **AVB Footer difference:**
     - Stock `vendor_boot` uses an **unsigned** AVB hash footer (`alg_type=0`, `vb_sz=640`, `--prop com.android.build.vendor_boot.fingerprint:TECNO/LI9-OP/TECNO-LI9:15/AP3A.240905.015.A2/251110V1223:user/release-keys`, **no `--key` / `--algorithm`**).
     - `v1` used `SHA256_RSA2048` (`alg_type=2`, `vb_sz=1344`).
   - **Display / Init check once booted:**
     - With USB connected to PC, check if `adb devices` appears while on the logo! If `adb` is alive, pull `dmesg`, `/tmp/recovery.log`, `/tmp/twrp_trustonic_setup.log`, `/tmp/twrp_touch_setup.log`, `/tmp/mobicore.log`, `/tmp/vendor.keymint-trustonic.log`, and `/tmp/vendor.gatekeeper-default.log` immediately.

---

## 4. Immediate Next Steps on PC (with Phone Connected via USB)
1. **Verify USB & Fastboot/ADB:**
   ```bash
   adb devices
   # Reboot to fastboot when ready:
   adb reboot bootloader
   fastboot getvar current-slot   # should be 'a'
   ```
   Keep `vendor_boot_stock.img` right next to you for instant rollback:
   ```bash
   fastboot flash vendor_boot_a vendor_boot_stock.img && fastboot reboot
   ```
2. **Build `v2` locally on PC in seconds (from `twrp-TECNO-LI9-vendor_boot-v1.img`):**
   - Extract `Ramdisk[0]` (`vendor_boot_stock.img` entry 0) and `dtb` (`vendor_boot_stock.img`).
   - Extract `Ramdisk[1]` from `twrp-TECNO-LI9-vendor_boot-v1.img`, decompress LZ4 legacy -> raw `.cpio`, optionally also copy `first_stage_ramdisk/fstab.emmc` or verify if unneeded fonts/locales can stay or be trimmed, and recompress `Ramdisk[1]` with **`zstd -19` (or `gzip -9`)** so total `v_ramdisk_sz < 28 MB` (`< 29,000,000` bytes).
   - Repack with `mkbootimg.py` (matching exact header v4 offsets `0x40080000`, `0x51100000`, `0x47c80000`, `bootopt=64S3,32N2,64N2`).
   - Add an **unsigned** AVB hash footer matching stock (`avbtool.py add_hash_footer --partition_size 67108864 --partition_name vendor_boot --prop com.android.build.vendor_boot.fingerprint:TECNO/LI9-OP/TECNO-LI9:15/AP3A.240905.015.A2/251110V1223:user/release-keys`, **no `--key` / `--algorithm`**).
3. **Flash `v2` & Boot to Recovery (`fastboot flash vendor_boot_a twrp-v2.img && fastboot reboot recovery`):**
   - Watch `adb devices` from PC.
   - If screen shows TWRP: test touch and test `/data` decryption (PIN/pattern), and pull `/tmp/*.log` to verify Trustonic + KeyMint 3.0.
   - If screen still stays on logo while `adb` is up: run `adb shell dmesg` and `adb pull /tmp/recovery.log` to diagnose `mediatek_drm` / `minuitwrp` graphics initialization (`TW_NO_SCREEN_BLANK`, `TARGET_RECOVERY_PIXEL_FORMAT`, or `mtk_drm` commit).
   - If `adb` never appears (bootloader/early-init hang): inspect `lz4` vs `gzip` vs `zstd` ramdisk decompression in `lk` (note: stock `Ramdisk[1]` used `lz4 -l` legacy; if `lk` only supports LZ4 legacy even though kernel supports `zstd`/`gzip`, trim `Ramdisk[1]` non-essential files like extra `twres/fonts/`, `twres/languages/`, `update_engine_sideload` or unused `system/lib64` / `file_contexts` bloat so LZ4-legacy compressed `v_ramdisk_sz <= 28 MB`!).
4. **Sync any working fixes back to `device_tree/` and GitHub (`shikiwy-dot/twrp_device_tecno_LI9`)** so the CI build produces the clean final image.
