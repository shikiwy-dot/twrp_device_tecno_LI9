#!/usr/bin/env python3
import hashlib
import os
import shutil
import struct
import subprocess
import sys


def sha256_bytes(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def ensure_lz4_legacy(src_path: str, dst_path: str) -> None:
    with open(src_path, "rb") as f:
        head = f.read(8)
    if head[:4] == b"\x02\x21\x4c\x18":
        shutil.copyfile(src_path, dst_path)
        print(f"[repack] {src_path} is already LZ4 legacy")
        return

    raw_cpio = dst_path + ".cpio"
    if head[:2] == b"\x1f\x8b":
        print(f"[repack] Decompressing gzip {src_path}")
        with open(raw_cpio, "wb") as out:
            subprocess.run(["gzip", "-dc", src_path], stdout=out, check=True)
    elif head[:4] == b"\x04\x22\x4d\x18":
        print(f"[repack] Decompressing LZ4 frame {src_path}")
        with open(raw_cpio, "wb") as out:
            subprocess.run(["lz4", "-dc", src_path], stdout=out, check=True)
    elif head[:6] == b"070701":
        print(f"[repack] {src_path} is uncompressed cpio")
        shutil.copyfile(src_path, raw_cpio)
    else:
        raise RuntimeError(f"Unknown ramdisk compression magic: {head.hex()}")

    print(f"[repack] Compressing {raw_cpio} -> {dst_path} with lz4 -l -12")
    with open(dst_path, "wb") as out:
        subprocess.run(["lz4", "-l", "-12", "-c", raw_cpio], stdout=out, check=True)
    os.remove(raw_cpio)


def verify_vendor_boot(img_path: str, plat_path: str, dtb_path: str) -> None:
    with open(img_path, "rb") as f:
        data = f.read()
    with open(plat_path, "rb") as f:
        plat_expected = f.read()
    with open(dtb_path, "rb") as f:
        dtb_expected = f.read()

    assert len(data) == 67108864, f"Expected 67108864 bytes, got {len(data)}"
    assert data[:8] == b"VNDRBOOT", f"Bad magic: {data[:8]!r}"
    hdr_ver, page_sz, k_addr, r_addr, v_ramdisk_sz = struct.unpack("<5I", data[8:28])
    assert hdr_ver == 4, f"Expected header_version 4, got {hdr_ver}"
    hdr_sz, dtb_sz, dtb_addr, tbl_sz, tbl_num, tbl_esz, bc_sz = struct.unpack("<IIQIIII", data[2096:2128])
    assert tbl_num == 2, f"Expected 2 ramdisk table entries, got {tbl_num}"

    align = lambda x, a: ((x + a - 1) // a) * a
    off_ramdisk = align(hdr_sz, page_sz)
    off_dtb = off_ramdisk + align(v_ramdisk_sz, page_sz)
    off_tbl = off_dtb + align(dtb_sz, page_sz)

    dtb_actual = data[off_dtb : off_dtb + dtb_sz]
    assert dtb_actual == dtb_expected, "DTB mismatch!"

    ent0 = data[off_tbl : off_tbl + tbl_esz]
    rsz0, roff0, rtype0 = struct.unpack("<3I", ent0[:12])
    rname0 = ent0[12:44].split(b"\x00", 1)[0].decode(errors="ignore")
    plat_actual = data[off_ramdisk + roff0 : off_ramdisk + roff0 + rsz0]
    assert rtype0 == 1, f"Entry 0 type expected 1 (PLATFORM), got {rtype0}"
    assert rname0 == "", f"Entry 0 name expected '', got {rname0!r}"
    assert plat_actual == plat_expected, "PLATFORM ramdisk mismatch!"

    ent1 = data[off_tbl + tbl_esz : off_tbl + 2 * tbl_esz]
    rsz1, roff1, rtype1 = struct.unpack("<3I", ent1[:12])
    rname1 = ent1[12:44].split(b"\x00", 1)[0].decode(errors="ignore")
    rec_actual = data[off_ramdisk + roff1 : off_ramdisk + roff1 + rsz1]
    assert rtype1 == 2, f"Entry 1 type expected 2 (RECOVERY), got {rtype1}"
    assert rname1 == "recovery", f"Entry 1 name expected 'recovery', got {rname1!r}"
    assert rec_actual[:4] == b"\x02\x21\x4c\x18", f"Entry 1 not LZ4 legacy: {rec_actual[:4].hex()}"

    assert data[-64:-60] == b"AVBf", "Missing AVB footer at end of image!"
    print(f"[verify] PASS: {img_path} ({len(data)} bytes)")
    print(f"  Ramdisk[0] PLATFORM: size={rsz0} sha256={sha256_bytes(plat_actual)}")
    print(f"  Ramdisk[1] recovery: size={rsz1} sha256={sha256_bytes(rec_actual)}")
    print(f"  DTB: size={dtb_sz} sha256={sha256_bytes(dtb_actual)}")


def main() -> None:
    twrp_root = sys.argv[1]
    out_dir = sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)

    product_out = os.path.join(twrp_root, "out/target/product/LI9")
    device_dir = os.path.join(twrp_root, "device/tecno/LI9")
    mkbootimg = os.path.join(twrp_root, "system/tools/mkbootimg/mkbootimg.py")
    unpack_bootimg = os.path.join(twrp_root, "system/tools/mkbootimg/unpack_bootimg.py")
    avbtool_py = os.path.join(twrp_root, "external/avb/avbtool.py")
    avbtool_bin = os.path.join(twrp_root, "out/host/linux-x86/bin/avbtool")
    avb_key = os.path.join(twrp_root, "external/avb/test/data/testkey_rsa2048.pem")

    plat_ramdisk = os.path.join(device_dir, "prebuilt/ramdisk_platform.lz4")
    dtb_file = os.path.join(device_dir, "prebuilt/dtb/dtb")

    rec_ramdisk_src = os.path.join(product_out, "ramdisk-recovery.img")
    if not os.path.exists(rec_ramdisk_src):
        built_vb = os.path.join(product_out, "vendor_boot.img")
        unpacked_dir = "/tmp/unpacked_vb"
        os.makedirs(unpacked_dir, exist_ok=True)
        subprocess.run(["python3", unpack_bootimg, "--boot_img", built_vb, "--out", unpacked_dir], check=True)
        candidates = sorted(
            f for f in os.listdir(unpacked_dir) if f.startswith("vendor_ramdisk")
        )
        if not candidates:
            raise RuntimeError("No recovery ramdisk found in built output")
        rec_ramdisk_src = os.path.join(unpacked_dir, candidates[-1])

    rec_lz4 = "/tmp/ramdisk-recovery.lz4"
    ensure_lz4_legacy(rec_ramdisk_src, rec_lz4)

    final_img = os.path.join(out_dir, "twrp-TECNO-LI9-vendor_boot.img")
    cmd = [
        "python3", mkbootimg,
        "--header_version", "4",
        "--pagesize", "4096",
        "--base", "0x40000000",
        "--kernel_offset", "0x00080000",
        "--ramdisk_offset", "0x11100000",
        "--tags_offset", "0x07c80000",
        "--dtb_offset", "0x07c80000",
        "--vendor_cmdline", "bootopt=64S3,32N2,64N2",
        "--dtb", dtb_file,
        "--ramdisk_type", "PLATFORM",
        "--ramdisk_name", "",
        "--vendor_ramdisk_fragment", plat_ramdisk,
        "--ramdisk_type", "RECOVERY",
        "--ramdisk_name", "recovery",
        "--vendor_ramdisk_fragment", rec_lz4,
        "--vendor_boot", final_img,
    ]
    print("[repack] Running:", " ".join(cmd))
    subprocess.run(cmd, check=True)

    if os.path.exists(avbtool_py):
        avb_prefix = ["python3", avbtool_py]
    elif os.path.exists(avbtool_bin):
        avb_prefix = [avbtool_bin]
    else:
        raise FileNotFoundError("Neither external/avb/avbtool.py nor out/host/linux-x86/bin/avbtool found")

    avb_cmd = avb_prefix + [
        "add_hash_footer",
        "--image", final_img,
        "--partition_size", "67108864",
        "--partition_name", "vendor_boot",
        "--algorithm", "SHA256_RSA2048",
        "--key", avb_key,
    ]
    subprocess.run(avb_cmd, check=True)

    verify_vendor_boot(final_img, plat_ramdisk, dtb_file)


if __name__ == "__main__":
    main()
