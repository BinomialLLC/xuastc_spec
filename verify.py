#!/usr/bin/env python3
"""
XUASTC LDR Conformance Verification Tool (zero external dependencies, Python 3 stdlib only).

Compares a candidate XUASTC LDR decoder's output directory against corpus/ref/
using corpus/manifest.json.

Expected candidate directory layout (default XUASTC KTX2 mode):
  <candidate_dir>/<case_id>/L<level>_Y<layer>_F<face>.astc
  <candidate_dir>/<case_id>/L<level>_Y<layer>_F<face>_rgba.png
  <candidate_dir>/<case_id>/L<level>_Y<layer>_F<face>_deblock.png  (only when deblock_filter_id == 1)

Single-case flat layout is also accepted when --case selects exactly one case
and L0_Y0_F0.* files live directly inside <candidate_dir>.

Standalone Stage 2 ASTC unit mode (--astc-unit, reads corpus/astc_unit/manifest.json):
  <candidate_dir>/<unit_id>_rgba.png
  (also accepts <candidate_dir>/<unit_id>/L0_Y0_F0_rgba.png, <candidate_dir>/<unit_id>/rgba.png,
   <candidate_dir>/<unit_id>/<unit_id>_rgba.png, or <candidate_dir>/<unit_id>.png)

Negative conformance / must-reject mode (--invalid, reads corpus/invalid/manifest.json):
  python verify.py --invalid --cmd "<decoder_cmd> {input} {out_dir}" [--timeout 5.0] [--memory-mb 256] [--summary]
  Every file in corpus/invalid/ MUST be rejected with a clean non-zero application exit code
  (fails on exit 0, timeout, OOM/crash/NTSTATUS/signal exit codes, Rust exit 101, or panic/sanitizer stderr).
"""

import argparse
import ctypes
import hashlib
import json
import math
import os
import shlex
import struct
import subprocess
import sys
import tempfile
import time
import zlib
from pathlib import Path
from typing import Dict, List, Optional, Tuple


# ---------------------------------------------------------------------------
# Pure-Python PNG reader (8-bit Grayscale / RGB / Gray+Alpha / RGBA, non-interlaced)
# Supports all 5 PNG filter types (0: None, 1: Sub, 2: Up, 3: Average, 4: Paeth).
# ---------------------------------------------------------------------------

PNG_SIG = b"\x89PNG\r\n\x1a\n"


def _paeth_predictor(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def read_png_rgba8(path: Path) -> Tuple[int, int, bytes]:
    """Decode an 8-bit non-interlaced PNG to tightly-packed RGBA8 bytes."""
    data = path.read_bytes()
    if len(data) < 8 or data[:8] != PNG_SIG:
        raise ValueError(f"{path}: invalid PNG signature")

    pos = 8
    width = height = bit_depth = color_type = interlace = None
    idat_parts: List[bytes] = []

    while pos + 8 <= len(data):
        length, ctype = struct.unpack(">I4s", data[pos : pos + 8])
        pos += 8
        if pos + length + 4 > len(data):
            raise ValueError(f"{path}: truncated PNG chunk {ctype!r}")
        chunk = data[pos : pos + length]
        stored_crc = struct.unpack(">I", data[pos + length : pos + length + 4])[0]
        actual_crc = zlib.crc32(chunk, zlib.crc32(ctype)) & 0xFFFFFFFF
        if stored_crc != actual_crc:
            raise ValueError(
                f"{path}: PNG chunk {ctype!r} CRC32 mismatch "
                f"(got 0x{stored_crc:08X}, expected 0x{actual_crc:08X})"
            )
        pos += length + 4  # chunk + verified CRC32

        if ctype == b"IHDR":
            if length != 13:
                raise ValueError(f"{path}: invalid IHDR length {length}")
            width, height, bit_depth, color_type, comp, filt, interlace = struct.unpack(
                ">IIBBBBB", chunk
            )
            if comp != 0 or filt != 0:
                raise ValueError(f"{path}: unsupported PNG compression/filter method")
            if interlace != 0:
                raise ValueError(f"{path}: interlaced PNG is not supported")
            if bit_depth != 8:
                raise ValueError(f"{path}: only 8-bit PNG supported (got {bit_depth}-bit)")
            if color_type not in (0, 2, 4, 6):
                raise ValueError(
                    f"{path}: unsupported PNG color type {color_type} (expected 0, 2, 4, or 6)"
                )
        elif ctype == b"IDAT":
            idat_parts.append(chunk)
        elif ctype == b"IEND":
            break

    if width is None or height is None:
        raise ValueError(f"{path}: missing IHDR")
    if width == 0 or height == 0:
        raise ValueError(f"{path}: invalid PNG dimensions {width}x{height}")

    bpp = {0: 1, 2: 3, 4: 2, 6: 4}[color_type]
    stride = width * bpp
    raw = zlib.decompress(b"".join(idat_parts))
    expected_raw = height * (1 + stride)
    if len(raw) != expected_raw:
        raise ValueError(
            f"{path}: decompressed IDAT length {len(raw)} != expected {expected_raw}"
        )

    prev = bytearray(stride)
    out = bytearray(width * height * 4)
    in_pos = 0
    out_pos = 0

    for _y in range(height):
        ftype = raw[in_pos]
        in_pos += 1
        row = bytearray(raw[in_pos : in_pos + stride])
        in_pos += stride

        if ftype == 0:
            pass
        elif ftype == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                row[i] = (row[i] + ((a + b) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + _paeth_predictor(a, b, c)) & 0xFF
        else:
            raise ValueError(f"{path}: invalid PNG scanline filter type {ftype}")

        if color_type == 6:
            out[out_pos : out_pos + width * 4] = row
            out_pos += width * 4
        elif color_type == 2:
            for x in range(width):
                si = x * 3
                out[out_pos] = row[si]
                out[out_pos + 1] = row[si + 1]
                out[out_pos + 2] = row[si + 2]
                out[out_pos + 3] = 255
                out_pos += 4
        elif color_type == 4:
            for x in range(width):
                si = x * 2
                g = row[si]
                out[out_pos] = g
                out[out_pos + 1] = g
                out[out_pos + 2] = g
                out[out_pos + 3] = row[si + 1]
                out_pos += 4
        else:  # color_type == 0
            for x in range(width):
                g = row[x]
                out[out_pos] = g
                out[out_pos + 1] = g
                out[out_pos + 2] = g
                out[out_pos + 3] = 255
                out_pos += 4

        prev = row

    return width, height, bytes(out)


# ---------------------------------------------------------------------------
# ASTC (.astc) validation & comparison
# ---------------------------------------------------------------------------

ASTC_MAGIC = b"\x13\xab\xa1\x5c"


def parse_astc_header(data: bytes) -> Tuple[int, int, int, int, int, int]:
    if len(data) < 16:
        raise ValueError(f"file too small for ASTC header ({len(data)} bytes)")
    if data[:4] != ASTC_MAGIC:
        raise ValueError(f"invalid ASTC magic {data[:4].hex()} (expected 13aba15c)")
    bx, by, bz = data[4], data[5], data[6]
    xs = data[7] | (data[8] << 8) | (data[9] << 16)
    ys = data[10] | (data[11] << 8) | (data[12] << 16)
    zs = data[13] | (data[14] << 8) | (data[15] << 16)
    return bx, by, bz, xs, ys, zs


# ---------------------------------------------------------------------------
# Physical 128-bit ASTC block structural validator (for non-strict DCT checks)
# ---------------------------------------------------------------------------

_ASTC_BISE_INFO = (
    # (bits, trits, quints) for ISE ranges 0..11 (weights)
    (1, 0, 0),  # 0: 2 levels
    (0, 1, 0),  # 1: 3 levels
    (2, 0, 0),  # 2: 4 levels
    (0, 0, 1),  # 3: 5 levels
    (1, 1, 0),  # 4: 6 levels
    (3, 0, 0),  # 5: 8 levels
    (1, 0, 1),  # 6: 10 levels
    (2, 1, 0),  # 7: 12 levels
    (4, 0, 0),  # 8: 16 levels
    (2, 0, 1),  # 9: 20 levels
    (3, 1, 0),  # 10: 24 levels
    (5, 0, 0),  # 11: 32 levels
)


def _bise_weight_bits(count: int, ise_range: int) -> int:
    bits, trits, quints = _ASTC_BISE_INFO[ise_range]
    if trits:
        return (count * 8 + 4) // 5 + count * bits
    if quints:
        return (count * 7 + 2) // 3 + count * bits
    return count * bits


def _validate_dct_astc_block(cand16: bytes, ref16: bytes, bw: int, bh: int) -> Optional[str]:
    """Validate candidate physical 128-bit ASTC block on a DCT level in non-strict mode.
    Returns None if valid and all non-weight bits match ref16, else an error string."""
    cbits = int.from_bytes(cand16, "little")
    rbits = int.from_bytes(ref16, "little")

    # Void-extent block (no weights): must be valid LDR void-extent AND exact match to ref
    if (cbits & 0x1FF) == 0x1FC:
        if ((cbits >> 9) & 1) != 0 or ((cbits >> 10) & 3) != 3:
            return "invalid void-extent header bits"
        ext = (cbits >> 12) & ((1 << 52) - 1)
        if ext != ((1 << 52) - 1):
            min_s = ext & 0x1FFF
            max_s = (ext >> 13) & 0x1FFF
            min_t = (ext >> 26) & 0x1FFF
            max_t = (ext >> 39) & 0x1FFF
            if not (min_s < max_s and min_t < max_t):
                return "invalid void-extent coordinates"
        if cbits != rbits:
            return "void-extent block mismatch"
        return None

    m = cbits & 0x7FF
    # Exact Khronos Table 23.13 2D block-mode decode
    if (m & 0x0F) == 0:
        return f"reserved block mode 0x{m:03X}"
    if (m & 3) == 0:
        # Layout row with bits[1:0] == 00
        b_hi = (m >> 7) & 3
        a = (m >> 5) & 3
        r = (((m >> 3) & 1) << 2) | (((m >> 2) & 1) << 1) | ((m >> 4) & 1)
        if b_hi == 2:
            # 2D 6..9 x 6..9: bits[10:9] = B, D=0, H=0
            dual = False
            h = 0
            gw = a + 6
            gh = ((m >> 9) & 3) + 6
        elif b_hi == 3:
            if (a & 2) != 0:
                return f"reserved block mode 0x{m:03X}"
            dual = bool((m >> 10) & 1)
            h = (m >> 9) & 1
            if (a & 1) == 0:
                gw, gh = 6, 10
            else:
                gw, gh = 10, 6
        elif b_hi == 0:
            dual = bool((m >> 10) & 1)
            h = (m >> 9) & 1
            gw, gh = 12, a + 2
        else:  # b_hi == 1
            dual = bool((m >> 10) & 1)
            h = (m >> 9) & 1
            gw, gh = a + 2, 12
    else:
        dual = bool((m >> 10) & 1)
        h = (m >> 9) & 1
        r = (((m >> 1) & 1) << 2) | ((m & 1) << 1) | ((m >> 4) & 1)
        a = (m >> 5) & 3
        b = (m >> 7) & 3
        lo2 = (m >> 2) & 3
        if lo2 == 0:
            gw, gh = b + 4, a + 2
        elif lo2 == 1:
            gw, gh = b + 8, a + 2
        elif lo2 == 2:
            gw, gh = a + 2, b + 8
        else:
            if (b & 2) == 0:
                gw, gh = a + 2, (b & 1) + 6
            else:
                gw, gh = (b & 1) + 2, a + 2

    if r < 2:
        return f"reserved weight precision R={r}"
    w_range = (r - 2) if h == 0 else (r + 4)
    if gw < 2 or gw > bw or gh < 2 or gh > bh:
        return f"weight grid {gw}x{gh} exceeds block {bw}x{bh}"
    total_weights = (2 if dual else 1) * gw * gh
    if total_weights > 64:
        return f"total_weights {total_weights} > 64"
    weight_bits = _bise_weight_bits(total_weights, w_range)
    if weight_bits < 24 or weight_bits > 96:
        return f"weight_bits {weight_bits} outside [24, 96]"

    part_count = ((cbits >> 11) & 3) + 1
    if part_count > 3:
        return f"invalid XUASTC partition count {part_count}"

    # All non-weight bits [0 .. 127 - weight_bits] (block mode, partitions, CEM, endpoints, CCS, extra_cem) MUST match ref!
    non_weight_mask = (1 << (128 - weight_bits)) - 1
    if (cbits & non_weight_mask) != (rbits & non_weight_mask):
        return "non-weight ASTC block fields (mode/partition/CEM/endpoints/CCS) differ from reference"
    return None


def compare_astc(
    cand_path: Path,
    ref_path: Path,
    expected_bw: int,
    expected_bh: int,
    expected_w: int,
    expected_h: int,
    expected_blocks_x: int,
    expected_blocks_y: int,
    is_dct: bool,
    strict: bool,
) -> Tuple[bool, bool, str]:
    """Returns (passed, exact, detail_message)."""
    if not cand_path.is_file():
        return False, False, f"MISSING {cand_path.name}"

    cand = cand_path.read_bytes()
    ref = ref_path.read_bytes()

    try:
        bx, by, bz, xs, ys, zs = parse_astc_header(cand)
    except ValueError as e:
        return False, False, f"INVALID ASTC header: {e}"

    if (bx, by, bz) != (expected_bw, expected_bh, 1):
        return (
            False,
            False,
            f"ASTC block dim {bx}x{by}x{bz} != expected {expected_bw}x{expected_bh}x1",
        )
    if (xs, ys, zs) != (expected_w, expected_h, 1):
        return (
            False,
            False,
            f"ASTC image dim {xs}x{ys}x{zs} != expected {expected_w}x{expected_h}x1",
        )

    expected_len = 16 + expected_blocks_x * expected_blocks_y * 16
    if len(cand) != expected_len:
        return (
            False,
            False,
            f"ASTC byte size {len(cand)} != expected {expected_len}",
        )

    if cand == ref:
        return True, True, "EXACT"

    total_blocks = expected_blocks_x * expected_blocks_y
    diff_blocks = 0
    first_struct_err: Optional[str] = None
    struct_err_blocks = 0
    for i in range(total_blocks):
        off = 16 + i * 16
        cblk = cand[off : off + 16]
        rblk = ref[off : off + 16]
        if cblk != rblk:
            diff_blocks += 1
            if is_dct and not strict:
                err = _validate_dct_astc_block(cblk, rblk, expected_bw, expected_bh)
                if err is not None:
                    struct_err_blocks += 1
                    if first_struct_err is None:
                        first_struct_err = f"block {i}: {err}"

    pct = 100.0 * diff_blocks / max(total_blocks, 1)
    if strict:
        return False, False, f"MISMATCH ({diff_blocks}/{total_blocks} blocks, {pct:.2f}%)"
    if not is_dct:
        return (
            False,
            False,
            f"NON-DCT MISMATCH ({diff_blocks}/{total_blocks} blocks, {pct:.2f}% - must be exact)",
        )
    if struct_err_blocks > 0:
        return (
            False,
            False,
            f"INVALID/NON-WEIGHT DCT BLOCK MISMATCH ({struct_err_blocks}/{total_blocks} invalid/structural diffs; {first_struct_err})",
        )
    # DCT case in conformance mode: all non-weight fields match reference bit-for-bit; only weight bits differ.
    return (
        True,
        False,
        f"DCT WEIGHT DIFF ({diff_blocks}/{total_blocks} blocks, {pct:.2f}% - non-weight fields exact)",
    )


# ---------------------------------------------------------------------------
# PNG RGBA8 comparison
# ---------------------------------------------------------------------------


def compare_png(
    cand_path: Path,
    ref_path: Path,
    expected_w: int,
    expected_h: int,
    has_alpha: bool,
    is_dct: bool,
    strict: bool,
    min_psnr: float,
) -> Tuple[bool, bool, Dict[str, float], str]:
    """Returns (passed, exact, metrics_dict, detail_message)."""
    if not cand_path.is_file():
        return False, False, {}, f"MISSING {cand_path.name}"

    try:
        cw, ch, cbytes = read_png_rgba8(cand_path)
    except Exception as e:
        return False, False, {}, f"INVALID PNG: {e}"

    rw, rh, rbytes = read_png_rgba8(ref_path)
    if (cw, ch) != (expected_w, expected_h) or (cw, ch) != (rw, rh):
        return (
            False,
            False,
            {},
            f"DIM MISMATCH {cw}x{ch} != expected {expected_w}x{expected_h}",
        )

    if cbytes == rbytes:
        metrics = {
            "psnr_rgb": float("inf"),
            "psnr_rgba": float("inf"),
            "max_err": 0,
            "max_rgb_err": 0,
            "max_a_err": 0,
            "mae": 0.0,
            "rmse": 0.0,
            "diff_pixels": 0,
            "total_pixels": cw * ch,
        }
        return True, True, metrics, "EXACT (PSNR=inf dB, max_err=0)"

    total_pixels = cw * ch
    sq_rgb = 0
    sq_a = 0
    abs_total = 0
    max_rgb = 0
    max_a = 0
    diff_pixels = 0

    for i in range(0, len(cbytes), 4):
        dr = abs(cbytes[i] - rbytes[i])
        dg = abs(cbytes[i + 1] - rbytes[i + 1])
        db = abs(cbytes[i + 2] - rbytes[i + 2])
        da = abs(cbytes[i + 3] - rbytes[i + 3])
        if dr or dg or db or da:
            diff_pixels += 1
            sq_rgb += dr * dr + dg * dg + db * db
            sq_a += da * da
            abs_total += dr + dg + db + da
            m = dr if dr >= dg else dg
            if db > m:
                m = db
            if m > max_rgb:
                max_rgb = m
            if da > max_a:
                max_a = da

    mse_rgb = sq_rgb / (total_pixels * 3)
    mse_rgba = (sq_rgb + sq_a) / (total_pixels * 4)
    psnr_rgb = float("inf") if mse_rgb == 0 else 10.0 * math.log10((255.0 * 255.0) / mse_rgb)
    psnr_rgba = float("inf") if mse_rgba == 0 else 10.0 * math.log10((255.0 * 255.0) / mse_rgba)
    max_err = max(max_rgb, max_a)
    mae = abs_total / (total_pixels * 4)
    rmse = math.sqrt(mse_rgba)

    metrics = {
        "psnr_rgb": psnr_rgb,
        "psnr_rgba": psnr_rgba,
        "max_err": max_err,
        "max_rgb_err": max_rgb,
        "max_a_err": max_a,
        "mae": mae,
        "rmse": rmse,
        "diff_pixels": diff_pixels,
        "total_pixels": total_pixels,
    }

    psnr_eval = psnr_rgba if has_alpha else psnr_rgb
    # Even for opaque textures, alpha channel must remain 255 (or within 1 LSB)
    opaque_alpha_ok = has_alpha or (max_a <= 1)

    if strict:
        passed = False
    elif not opaque_alpha_ok:
        passed = False
    elif not is_dct:
        # Non-DCT: must be exact or <= 1 LSB ASTC decode rounding difference
        if total_pixels < 256:
            passed = max_err <= 1
        else:
            passed = (max_err <= 1) and (psnr_eval >= 48.0)
    else:
        # DCT: conformance expectation is >= min_psnr (default 55 dB; < 0.01 dB quality diff)
        if total_pixels < 256:
            passed = (psnr_eval >= min_psnr) or (max_err <= 2)
        else:
            passed = psnr_eval >= min_psnr

    status = "CONFORMANT" if passed else "FAIL"
    psnr_str = "inf" if math.isinf(psnr_eval) else f"{psnr_eval:.2f}"
    detail = (
        f"{status} (PSNR={psnr_str} dB, max_err={max_err}, "
        f"rmse={rmse:.4f}, diff_px={diff_pixels}/{total_pixels})"
    )
    return passed, False, metrics, detail


# ---------------------------------------------------------------------------
# Main runner
# ---------------------------------------------------------------------------


def resolve_unit_png(cand_root: Path, unit_id: str, single_mode: bool) -> Path:
    candidates = [
        cand_root / f"{unit_id}_rgba.png",
        cand_root / unit_id / "L0_Y0_F0_rgba.png",
        cand_root / unit_id / "rgba.png",
        cand_root / unit_id / f"{unit_id}_rgba.png",
        cand_root / f"{unit_id}.png",
    ]
    if single_mode:
        candidates.extend([cand_root / "L0_Y0_F0_rgba.png", cand_root / "rgba.png"])
    for p in candidates:
        if p.is_file():
            return p
    return candidates[0]


def run_astc_unit(args: argparse.Namespace, repo_root: Path) -> int:
    if args.astc_only:
        print("ERROR: --astc-only cannot be combined with --astc-unit", file=sys.stderr)
        return 2

    default_unit_manifest = repo_root / "corpus" / "astc_unit" / "manifest.json"
    default_main_manifest = repo_root / "corpus" / "manifest.json"
    if Path(args.manifest).resolve() == default_main_manifest.resolve():
        manifest_path = default_unit_manifest
    else:
        manifest_path = Path(args.manifest).resolve()

    unit_dir = manifest_path.parent
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (FileNotFoundError, OSError, json.JSONDecodeError) as e:
        print(f"ERROR: failed to read manifest {manifest_path}: {e}", file=sys.stderr)
        return 2
    units = manifest["units"]

    if args.list:
        print(f"{'UNIT ID':<34} {'BLK':<5} {'RES':<7} {'CS':<6} {'A':<1} FEATURES")
        print("-" * 92)
        for u in units:
            feats = ", ".join(u["features_tested"])
            print(
                f"{u['id']:<34} {u['block_size']:<5} {u['width']}x{u['height']:<4} "
                f"{'sRGB' if u['srgb'] else 'lin':<6} {'Y' if u['has_alpha'] else 'N':<1} {feats}"
            )
        return 0

    if not args.candidate_dir:
        print("ERROR: candidate_dir is required for --astc-unit (unless --list is passed)", file=sys.stderr)
        return 2

    cand_root = Path(args.candidate_dir).resolve()
    if not cand_root.is_dir():
        print(f"ERROR: candidate_dir does not exist or is not a directory: {cand_root}", file=sys.stderr)
        return 2

    if args.case:
        selected = [u for u in units if any(u["id"] == f or u["id"].startswith(f) for f in args.case)]
        if not selected:
            print(f"ERROR: no ASTC unit vectors matched --case {args.case}", file=sys.stderr)
            return 2
        units = selected

    single_mode = len(units) == 1
    mode_label = "STRICT (bit-exact)" if args.strict else "CONFORMANCE (<= 1 LSB rounding allowed)"
    print(f"ASTC LDR Unit Verification [{mode_label}] - {len(units)} unit(s)")
    print("-" * 78)

    passed = 0
    exact = 0
    min_psnr = float("inf")
    max_err = 0
    any_missing_metrics = False

    for u in units:
        uid = u["id"]
        ref_png = unit_dir / u["rgba_png_path"]
        cand_png = resolve_unit_png(cand_root, uid, single_mode)
        ok, ex, m, msg = compare_png(
            cand_png,
            ref_png,
            u["width"],
            u["height"],
            u["has_alpha"],
            is_dct=False,
            strict=args.strict,
            min_psnr=args.min_psnr,
        )
        if ok:
            passed += 1
        if ex:
            exact += 1
        if m:
            p_val = m["psnr_rgba"] if u["has_alpha"] else m["psnr_rgb"]
            e_val = m["max_err"]
            if p_val < min_psnr:
                min_psnr = p_val
            if e_val > max_err:
                max_err = e_val
            psnr_disp = "inf" if math.isinf(p_val) else f"{p_val:.2f} dB"
            err_disp = str(e_val)
        else:
            any_missing_metrics = True
            psnr_disp = "N/A"
            err_disp = "N/A"

        badge = "EXACT PASS" if (ok and ex) else ("CONFORMANT PASS" if ok else "FAIL")
        cs = "sRGB" if u["srgb"] else "lin"
        print(
            f"[{badge:<15}] {uid:<34} ({u['block_size']}, {u['width']}x{u['height']}, "
            f"{cs}, minPSNR={psnr_disp}, maxErr={err_disp})"
        )
        if not args.summary or not ok:
            print(f"  {cand_png.name:<38} : {'PASS' if ok else 'FAIL'} - {msg}")

    print("-" * 78)
    overall_psnr = "N/A" if any_missing_metrics else ("inf" if math.isinf(min_psnr) else f"{min_psnr:.2f} dB")
    overall_err = "N/A" if any_missing_metrics else str(max_err)
    print(
        f"Units : {passed}/{len(units)} passed ({exact} bit-exact)\n"
        f"Worst : minPSNR={overall_psnr}, maxErr={overall_err}"
    )
    if passed == len(units):
        print("RESULT: 100% BIT-EXACT PASS" if exact == len(units) else "RESULT: CONFORMANT PASS")
        return 0
    print("RESULT: FAIL")
    return 1


def resolve_case_dir(cand_root: Path, case_id: str, single_case_mode: bool) -> Path:
    sub = cand_root / case_id
    if sub.is_dir():
        return sub
    if single_case_mode and cand_root.is_dir():
        return cand_root
    return sub


# ---------------------------------------------------------------------------
# Negative / must-reject suite runner (--invalid, fail-closed)
# ---------------------------------------------------------------------------

CRASH_SIGNATURES: Tuple[Tuple[str, str], ...] = (
    ("panicked at", "panicked at"),
    ("rust_backtrace", "RUST_BACKTRACE"),
    ("addresssanitizer", "AddressSanitizer"),
    ("undefinedbehaviorsanitizer", "UndefinedBehaviorSanitizer"),
    ("threadsanitizer", "ThreadSanitizer"),
    ("memorysanitizer", "MemorySanitizer"),
    ("leaksanitizer", "LeakSanitizer"),
    ("assertion failed", "Assertion failed"),
    ("segmentation fault", "segmentation fault"),
    ("unhandled exception", "Unhandled exception"),
    ("indexoutofrangeexception", "IndexOutOfRangeException"),
    ("overflowexception", "OverflowException"),
    ("outofmemoryexception", "OutOfMemoryException"),
    ("memory allocation of", "OOM abort (memory allocation of ...)"),
    ("fatal runtime error:", "fatal runtime error"),
    ("fatal error: runtime:", "Go runtime fatal error"),
    ("fatal error: out of memory", "Go OOM fatal error"),
    ("fatal error: failed to reserve", "Go memory-reservation fatal error"),
    ("fatal error: unexpected signal", "Go signal fatal error"),
    ("fatal error: concurrent", "Go concurrent map fatal error"),
    ("fatal error: all goroutines", "Go deadlock fatal error"),
    ("runtime stack:", "Go runtime stack"),
    ("panic: ", "Go panic"),
    ("error occurred during initialization of vm", "JVM initialization failure"),
    ("could not reserve enough space", "JVM heap reservation failure"),
    ("failed to initialize coreclr", "CoreCLR initialization failure"),
    ("failed to create coreclr", "CoreCLR creation failure"),
    ("gc heap initialization failed", "CoreCLR GC reservation failure"),
    ("failed to reserve virtual memory", "VM virtual-memory reservation failure"),
    ("stack overflow", "stack overflow"),
    ("runtime error:", "UBSan runtime error"),
)


def _split_cmd_template(cmd_template: str, input_path: str, out_dir: str) -> List[str]:
    """Tokenize a command template and substitute {input} / {out_dir} safely."""
    raw_tokens = shlex.split(cmd_template, posix=(os.name != "nt"))
    tokens: List[str] = []
    for tok in raw_tokens:
        if os.name == "nt" and len(tok) >= 2 and tok[0] == tok[-1] and tok[0] in ('"', "'"):
            tok = tok[1:-1]
        tok = tok.replace("{input}", input_path).replace("{out_dir}", out_dir)
        tokens.append(tok)
    return tokens


def _run_subprocess_bounded(
    argv: List[str], timeout_s: float, memory_mb: int
) -> Tuple[Optional[int], str, str, bool, Optional[str]]:
    """Run argv with timeout and OS memory cap.

    Returns (returncode_or_None_if_timeout, stdout, stderr, timed_out, launch_error).
    """
    if os.name == "nt":
        job = None
        proc = None
        try:
            creationflags = 0
            if memory_mb > 0:
                import ctypes.wintypes as wt

                class JOBOBJECT_BASIC_LIMIT_INFORMATION(ctypes.Structure):
                    _fields_ = [
                        ("PerProcessUserTimeLimit", ctypes.c_int64),
                        ("PerJobUserTimeLimit", ctypes.c_int64),
                        ("LimitFlags", wt.DWORD),
                        ("MinimumWorkingSetSize", ctypes.c_size_t),
                        ("MaximumWorkingSetSize", ctypes.c_size_t),
                        ("ActiveProcessLimit", wt.DWORD),
                        ("Affinity", ctypes.c_size_t),
                        ("PriorityClass", wt.DWORD),
                        ("SchedulingClass", wt.DWORD),
                    ]

                class IO_COUNTERS(ctypes.Structure):
                    _fields_ = [
                        ("ReadOperationCount", ctypes.c_uint64),
                        ("WriteOperationCount", ctypes.c_uint64),
                        ("OtherOperationCount", ctypes.c_uint64),
                        ("ReadTransferCount", ctypes.c_uint64),
                        ("WriteTransferCount", ctypes.c_uint64),
                        ("OtherTransferCount", ctypes.c_uint64),
                    ]

                class JOBOBJECT_EXTENDED_LIMIT_INFORMATION(ctypes.Structure):
                    _fields_ = [
                        ("BasicLimitInformation", JOBOBJECT_BASIC_LIMIT_INFORMATION),
                        ("IoInfo", IO_COUNTERS),
                        ("ProcessMemoryLimit", ctypes.c_size_t),
                        ("JobMemoryLimit", ctypes.c_size_t),
                        ("PeakProcessMemoryUsed", ctypes.c_size_t),
                        ("PeakJobMemoryUsed", ctypes.c_size_t),
                    ]

                k32 = ctypes.windll.kernel32
                ntdll = ctypes.windll.ntdll
                k32.CreateJobObjectW.restype = wt.HANDLE
                k32.CreateJobObjectW.argtypes = [ctypes.c_void_p, wt.LPCWSTR]
                k32.SetInformationJobObject.argtypes = [
                    wt.HANDLE,
                    ctypes.c_int,
                    ctypes.c_void_p,
                    wt.DWORD,
                ]
                k32.AssignProcessToJobObject.argtypes = [wt.HANDLE, wt.HANDLE]
                k32.CloseHandle.argtypes = [wt.HANDLE]
                ntdll.NtResumeProcess.argtypes = [wt.HANDLE]

                job = k32.CreateJobObjectW(None, None)
                if job:
                    limit_bytes = memory_mb * 1024 * 1024
                    info = JOBOBJECT_EXTENDED_LIMIT_INFORMATION()
                    # JOB_OBJECT_LIMIT_PROCESS_MEMORY | JOB_OBJECT_LIMIT_JOB_MEMORY | JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
                    info.BasicLimitInformation.LimitFlags = 0x00000100 | 0x00000200 | 0x00002000
                    info.ProcessMemoryLimit = limit_bytes
                    info.JobMemoryLimit = limit_bytes
                    if k32.SetInformationJobObject(job, 9, ctypes.byref(info), ctypes.sizeof(info)):
                        creationflags = 0x00000004  # CREATE_SUSPENDED
                    else:
                        k32.CloseHandle(job)
                        job = None

            proc = subprocess.Popen(
                argv,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                creationflags=creationflags,
            )
            if creationflags & 0x00000004:
                k32 = ctypes.windll.kernel32
                ntdll = ctypes.windll.ntdll
                if job:
                    # Best-effort assignment (nested jobs on Windows 8+ succeed cleanly)
                    k32.AssignProcessToJobObject(job, int(proc._handle))
                ntdll.NtResumeProcess(int(proc._handle))

            try:
                out_b, err_b = proc.communicate(timeout=timeout_s)
                return (
                    proc.returncode,
                    out_b.decode("utf-8", errors="replace"),
                    err_b.decode("utf-8", errors="replace"),
                    False,
                    None,
                )
            except subprocess.TimeoutExpired:
                proc.kill()
                try:
                    out_b, err_b = proc.communicate(timeout=2.0)
                except Exception:
                    out_b, err_b = b"", b""
                return (
                    None,
                    out_b.decode("utf-8", errors="replace"),
                    err_b.decode("utf-8", errors="replace"),
                    True,
                    None,
                )
        except OSError as e:
            return None, "", "", False, str(e)
        finally:
            if job:
                ctypes.windll.kernel32.CloseHandle(job)
    else:
        preexec = None
        if memory_mb > 0:
            limit_bytes = memory_mb * 1024 * 1024

            def _set_mem_limit() -> None:
                try:
                    import resource

                    resource.setrlimit(resource.RLIMIT_AS, (limit_bytes, limit_bytes))
                except Exception:
                    pass

            preexec = _set_mem_limit

        try:
            proc = subprocess.Popen(
                argv,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                preexec_fn=preexec,
            )
            try:
                out_b, err_b = proc.communicate(timeout=timeout_s)
                return (
                    proc.returncode,
                    out_b.decode("utf-8", errors="replace"),
                    err_b.decode("utf-8", errors="replace"),
                    False,
                    None,
                )
            except subprocess.TimeoutExpired:
                proc.kill()
                try:
                    out_b, err_b = proc.communicate(timeout=2.0)
                except Exception:
                    out_b, err_b = b"", b""
                return (
                    None,
                    out_b.decode("utf-8", errors="replace"),
                    err_b.decode("utf-8", errors="replace"),
                    True,
                    None,
                )
        except OSError as e:
            return None, "", "", False, str(e)


def _evaluate_invalid_result(
    rc: Optional[int], stdout: str, stderr: str, timed_out: bool, launch_err: Optional[str], timeout_s: float
) -> Tuple[bool, str]:
    """Fail-closed evaluation of a decoder run on an invalid input."""
    if launch_err is not None:
        return False, f"LAUNCH ERROR: {launch_err}"
    if timed_out or rc is None:
        return False, f"TIMEOUT (> {timeout_s:.1f}s)"
    if rc == 0:
        return False, "ACCEPTED INVALID FILE (exit 0)"
    if rc < 0:
        return False, f"CRASH SIGNAL (exit {rc})"
    if rc == 101:
        return False, "RUST PANIC (exit 101)"
    if rc >= 0x80000000:
        return False, f"CRASH / NTSTATUS (exit 0x{rc:08X})"
    if os.name != "nt" and rc > 128:
        return False, f"SIGNAL EXIT (exit {rc}, sig {rc - 128})"

    combined_lower = (stderr + "\n" + stdout).lower()
    for needle, label in CRASH_SIGNATURES:
        if needle in combined_lower:
            return False, f"CRASH/PANIC SIGNATURE ({label}, exit {rc})"

    return True, f"CLEAN REJECT (exit {rc})"


def run_invalid_suite(args: argparse.Namespace, repo_root: Path) -> int:
    if args.astc_only or args.png_only:
        print("ERROR: --astc-only / --png-only cannot be combined with --invalid", file=sys.stderr)
        return 2

    default_invalid_manifest = repo_root / "corpus" / "invalid" / "manifest.json"
    default_main_manifest = repo_root / "corpus" / "manifest.json"
    if Path(args.manifest).resolve() == default_main_manifest.resolve():
        manifest_path = default_invalid_manifest
    else:
        manifest_path = Path(args.manifest).resolve()

    inv_dir = manifest_path.parent
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (FileNotFoundError, OSError, json.JSONDecodeError) as e:
        print(f"ERROR: failed to read manifest {manifest_path}: {e}", file=sys.stderr)
        return 2
    cases = manifest["cases"]

    if args.list:
        target_w = max(18, max((len(c.get("target_finding", "")) for c in cases), default=0))
        print(f"{'INVALID CASE ID':<38} {'BYTES':>6} {'TARGET':<{target_w}} TITLE")
        print("-" * (82 + target_w))
        for c in cases:
            print(
                f"{c['id']:<38} {c['ktx2_bytes']:>6} {c.get('target_finding', ''):<{target_w}} {c['title']}"
            )
        return 0

    if not args.cmd:
        print(
            "ERROR: --cmd is required for --invalid (e.g. --cmd \"my_decoder {input} {out_dir}\")",
            file=sys.stderr,
        )
        return 2
    if "{input}" not in args.cmd:
        print("ERROR: --cmd must contain the {input} placeholder", file=sys.stderr)
        return 2
    if args.timeout <= 0:
        print("ERROR: --timeout must be > 0", file=sys.stderr)
        return 2
    if args.memory_mb < 0:
        print("ERROR: --memory-mb must be >= 0", file=sys.stderr)
        return 2

    if args.case:
        selected = [c for c in cases if any(c["id"] == f or c["id"].startswith(f) for f in args.case)]
        if not selected:
            print(f"ERROR: no invalid cases matched --case {args.case}", file=sys.stderr)
            return 2
        cases = selected

    mem_label = f"{args.memory_mb} MiB" if args.memory_mb > 0 else "unlimited"
    print(
        f"XUASTC LDR Negative Conformance Suite [FAIL-CLOSED, timeout={args.timeout:.1f}s, mem={mem_label}] "
        f"- {len(cases)} case(s)"
    )
    print("-" * 78)

    persistent_root: Optional[Path] = None
    if args.temp_dir:
        persistent_root = Path(args.temp_dir).resolve()
        persistent_root.mkdir(parents=True, exist_ok=True)
    elif args.keep_temp:
        persistent_root = Path(tempfile.mkdtemp(prefix="xuastc_invalid_keep_"))

    def _run_case_cmd(case_tag: str, ktx2_file: Path) -> Tuple[int, str, str, bool, Optional[str], float]:
        if persistent_root is not None:
            out_dir = persistent_root / case_tag
            out_dir.mkdir(parents=True, exist_ok=True)
            argv = _split_cmd_template(args.cmd, str(ktx2_file), str(out_dir))
            t0 = time.monotonic()
            rc, out_s, err_s, timed_out, launch_err = _run_subprocess_bounded(
                argv, args.timeout, args.memory_mb
            )
            return rc, out_s, err_s, timed_out, launch_err, (time.monotonic() - t0) * 1000.0
        with tempfile.TemporaryDirectory(prefix="xuastc_invalid_") as tmp_out:
            argv = _split_cmd_template(args.cmd, str(ktx2_file), tmp_out)
            t0 = time.monotonic()
            rc, out_s, err_s, timed_out, launch_err = _run_subprocess_bounded(
                argv, args.timeout, args.memory_mb
            )
            return rc, out_s, err_s, timed_out, launch_err, (time.monotonic() - t0) * 1000.0

    passed = 0
    failed = 0
    control_failed = False
    rlimit_as_hint_shown = False
    rlimit_as_needles = (
        "reserveshadowmemoryrange",
        "failed to reserve page summary memory",
        "failed to reserve memory",
        "failed to map shadow",
        "failed to mmap",
        "could not reserve enough space",
        "error occurred during initialization of vm",
        "failed to initialize coreclr",
        "failed to create coreclr",
        "gc heap initialization failed",
        "failed to reserve virtual memory",
    )

    def _maybe_print_rlimit_hint(combined_lower: str) -> None:
        nonlocal rlimit_as_hint_shown
        if (
            not rlimit_as_hint_shown
            and os.name != "nt"
            and args.memory_mb > 0
            and any(n in combined_lower for n in rlimit_as_needles)
        ):
            rlimit_as_hint_shown = True
            print(
                f"  ! HINT: --memory-mb {args.memory_mb} enforces POSIX RLIMIT_AS, which blocks virtual-address "
                f"reservations used by ASan/TSan/MSan and 64-bit Go/JVM/.NET runtimes. "
                f"Re-run with --memory-mb 0 (e.g., GOMEMLIMIT=256MiB for Go)."
            )

    # Positive control checks: reject trivial `exit 1` stubs or broken Zstd builds!
    control_passed = 0
    control_total = 0
    if not args.no_control:
        controls = [
            ("control_valid_29_s0", repo_root / "corpus" / "ktx2" / "29_synth_4x4_solid_arith_s0_nodct.ktx2"),
            ("control_valid_48_s2", repo_root / "corpus" / "ktx2" / "48_4x4_gap_run64_s2.ktx2"),
        ]
        control_total = len(controls)
        for ctrl_name, control_ktx2 in controls:
            if not control_ktx2.is_file():
                control_failed = True
                print(f"[FAIL CONTROL   ] {ctrl_name:<38} (   0.0 ms) - MISSING {control_ktx2.name}")
                continue
            rc, out_s, err_s, timed_out, launch_err, elapsed_ms = _run_case_cmd(
                f"_{ctrl_name}", control_ktx2
            )
            combined_ctrl = (out_s + "\n" + err_s).lower()
            sig_hit = next((label for needle, label in CRASH_SIGNATURES if needle in combined_ctrl), None)
            if launch_err is not None or timed_out or rc != 0 or sig_hit is not None:
                control_failed = True
                if launch_err is not None:
                    reason = launch_err
                elif timed_out:
                    reason = "TIMEOUT"
                elif sig_hit is not None:
                    reason = f"CRASH/SANITIZER SIGNATURE ({sig_hit}) on valid control (exit {rc})"
                else:
                    reason = f"exit {rc} (expected 0 on valid control)"
                print(f"[FAIL CONTROL   ] {ctrl_name:<38} ({elapsed_ms:6.1f} ms) - {reason}")
                diag = (err_s.strip() or out_s.strip())
                if diag:
                    for ln in [x.strip() for x in diag.splitlines() if x.strip()][:3]:
                        print(f"  | {ln[:120]}")
                _maybe_print_rlimit_hint(combined_ctrl)
            else:
                control_passed += 1
                print(f"[PASS CONTROL   ] {ctrl_name:<38} ({elapsed_ms:6.1f} ms) - VALID FILE ACCEPTED (exit 0)")

    for c in cases:
        cid = c["id"]
        ktx2_path = inv_dir / c["ktx2"]
        if not ktx2_path.is_file():
            failed += 1
            print(f"[FAIL           ] {cid:<38} MISSING {ktx2_path.name}")
            continue

        rc, out_s, err_s, timed_out, launch_err, elapsed_ms = _run_case_cmd(cid, ktx2_path)

        ok, detail = _evaluate_invalid_result(rc, out_s, err_s, timed_out, launch_err, args.timeout)
        if ok:
            passed += 1
            badge = "PASS"
        else:
            failed += 1
            badge = "FAIL"

        print(f"[{badge:<15}] {cid:<38} ({elapsed_ms:6.1f} ms) - {detail}")
        if not args.summary or not ok:
            diag = (err_s.strip() or out_s.strip())
            if diag:
                first_lines = [ln.strip() for ln in diag.splitlines() if ln.strip()][:3]
                for ln in first_lines:
                    print(f"  | {ln[:120]}")
        if not ok:
            _maybe_print_rlimit_hint((out_s + "\n" + err_s).lower())

    print("-" * 78)
    if persistent_root is not None:
        print(f"Temp outputs  : {persistent_root}")
    if not args.no_control:
        print(f"Valid Controls: {control_passed}/{control_total} passed")
    print(f"Invalid Cases : {passed}/{len(cases)} cleanly rejected ({failed} failed)")
    if failed == 0 and not control_failed:
        print("RESULT: 100% NEGATIVE CONFORMANCE SUITE PASS")
        return 0
    if control_failed:
        print("RESULT: FAIL (positive control check failed — decoder rejected valid input)")
    else:
        print("RESULT: FAIL")
    return 1


def _fnv1a64(data: bytes) -> int:
    h = 0xCBF29CE484222325
    for b in data:
        h = ((h ^ b) * 0x100000001B3) & 0xFFFFFFFFFFFFFFFF
    return h


def run_verify_tables(repo_root: Path) -> int:
    """Verify spec/tables/*.hex.txt + .tsv against spec/XUASTC-LDR-Specification.md,
    exact FNV-1a 64-bit hashes, pure-ASCII LF hygiene, and semantic table invariants."""
    import re

    spec_md_path = repo_root / "spec" / "XUASTC-LDR-Specification.md"
    tables_dir = repo_root / "spec" / "tables"
    if not spec_md_path.is_file() or not tables_dir.is_dir():
        print("ERROR: missing spec/XUASTC-LDR-Specification.md or spec/tables/", file=sys.stderr)
        return 2

    spec_md = spec_md_path.read_text(encoding="utf-8")
    errors: List[str] = []

    def _read_hex_clean(path: Path) -> bytes:
        try:
            raw = path.read_bytes()
        except OSError as e:
            errors.append(f"{path.name}: failed to read ({e})")
            return b""
        if raw.startswith(b"\xef\xbb\xbf"):
            errors.append(f"{path.name}: contains UTF-8 BOM")
        if b"\r" in raw:
            errors.append(f"{path.name}: contains CR (must be LF-only)")
        try:
            txt = raw.decode("ascii")
        except UnicodeDecodeError:
            errors.append(f"{path.name}: contains non-ASCII bytes")
            return b""
        stripped = "".join(txt.splitlines())
        if not re.fullmatch(r"[0-9a-f]+", stripped) or (len(stripped) & 1) != 0:
            errors.append(f"{path.name}: invalid hex characters or odd digit count")
            return b""
        return bytes.fromhex(stripped)

    # 1. Appendix 1: 28 partition seed tables (u16 LE) + counts TSV
    block_sizes = [
        "4x4", "5x4", "5x5", "6x5", "6x6", "8x5", "8x6",
        "10x5", "10x6", "8x8", "10x8", "10x10", "12x10", "12x12",
    ]
    md_app1 = bytearray()
    md_app1_idx = bytearray()
    md_tsv_rows: List[str] = ["block_size\tnum_subsets\tcount\tbyte_offset\tbyte_length"]
    for bs in block_sizes:
        bw_i, bh_i = (int(x) for x in bs.split("x"))
        for subs in (2, 3):
            m = re.search(rf"g_unique_to_seed_{bs}_p{subs}\[\]\s*=\s*\{{([^}}]+)\}}", spec_md)
            if not m:
                errors.append(f"Spec MD missing g_unique_to_seed_{bs}_p{subs}")
                continue
            vals = [int(x.strip()) for x in m.group(1).split(",") if x.strip()]
            # Semantic invariant: strictly ascending unique 10-bit seeds in [0, 1023]
            if any(v < 0 or v > 1023 for v in vals) or any(vals[i] >= vals[i + 1] for i in range(len(vals) - 1)):
                errors.append(f"Appendix 1 {bs}_p{subs}: seeds not strictly ascending in [0, 1023]")
            ofs = len(md_app1)
            seed_ofs = ofs // 2
            md_app1_idx += struct.pack("<BBBHH", bw_i, bh_i, subs, seed_ofs, len(vals))
            for v in vals:
                md_app1 += struct.pack("<H", v)
            md_tsv_rows.append(f"{bs}\t{subs}\t{len(vals)}\t{ofs}\t{len(vals) * 2}")

    app1_bin = _read_hex_clean(tables_dir / "appendix1_partition_seeds_u16le.hex.txt")
    if app1_bin != bytes(md_app1) or len(app1_bin) != 31980 or _fnv1a64(app1_bin) != 0x1A87FC05B8555531:
        errors.append(
            f"Appendix 1 mismatch: len={len(app1_bin)} fnv=0x{_fnv1a64(app1_bin):016X} (expected 31980, 0x1A87FC05B8555531)"
        )
    if len(md_app1_idx) != 196 or _fnv1a64(bytes(md_app1_idx)) != 0x7919FB5FFFA79271:
        errors.append(
            f"Appendix 1 index mismatch: len={len(md_app1_idx)} fnv=0x{_fnv1a64(bytes(md_app1_idx)):016X} (expected 196, 0x7919FB5FFFA79271)"
        )
    try:
        tsv_raw = (tables_dir / "appendix1_partition_seed_counts.tsv").read_bytes()
        if b"\r" in tsv_raw or tsv_raw.decode("ascii").splitlines() != md_tsv_rows:
            errors.append("appendix1_partition_seed_counts.tsv mismatch vs Spec MD or contains CR")
    except (OSError, UnicodeDecodeError) as e:
        errors.append(f"appendix1_partition_seed_counts.tsv read/decode error: {e}")

    # 2. Appendix 2: s_astc_cfg_table (10,311 x 3 bytes = 30,933 bytes)
    m2 = re.search(r"s_astc_cfg_table\[[^\]]*\]\s*=\s*\{([^}]+)\}", spec_md)
    md_app2 = bytes(int(x.strip()) for x in m2.group(1).split(",") if x.strip()) if m2 else b""
    app2_bin = _read_hex_clean(tables_dir / "appendix2_astc_cfg_table.hex.txt")
    if app2_bin != md_app2 or len(app2_bin) != 30933 or _fnv1a64(app2_bin) != 0x8370E037E598AFB0:
        errors.append(
            f"Appendix 2 mismatch: len={len(app2_bin)} fnv=0x{_fnv1a64(app2_bin):016X} (expected 30933, 0x8370E037E598AFB0)"
        )
    else:
        # Semantic invariant: all 10,311 24-bit entries unpack to valid eise (4..20), wise (0..11), ccs (0..4), subsets (1..3), base cem (0..5)
        for idx in range(0, len(app2_bin), 3):
            u24 = app2_bin[idx] | (app2_bin[idx + 1] << 8) | (app2_bin[idx + 2] << 16)
            eise = (u24 & 0x1F) + 4
            wise = (u24 >> 5) & 0x0F
            ccs = (u24 >> 9) & 0x07
            subs = ((u24 >> 12) & 0x03) + 1
            cem_i = (u24 >> 14) & 0x07
            if not (4 <= eise <= 20 and 0 <= wise <= 11 and 0 <= ccs <= 4 and 1 <= subs <= 3 and 0 <= cem_i <= 5):
                errors.append(f"Appendix 2 entry {idx // 3}: illegal unpacked field values")
                break

    # 3. Appendix 3: g_reuse_xy_deltas (32 x (i8 x, i8 y) = 64 bytes)
    m3 = re.search(r"g_reuse_xy_deltas\[[^\]]*\]\s*=\s*\{(.*?)\};", spec_md, re.S)
    pairs = re.findall(r"\{\s*(-?\d+)\s*,\s*(-?\d+)\s*\}", m3.group(1)) if m3 else []
    md_app3 = b"".join(struct.pack("<bb", int(x), int(y)) for x, y in pairs)
    app3_bin = _read_hex_clean(tables_dir / "appendix3_reuse_xy_deltas.hex.txt")
    if app3_bin != md_app3 or len(app3_bin) != 64 or _fnv1a64(app3_bin) != 0xAD1C5ED81CE55B1D:
        errors.append(
            f"Appendix 3 mismatch: len={len(app3_bin)} fnv=0x{_fnv1a64(app3_bin):016X} (expected 64, 0xAD1C5ED81CE55B1D)"
        )
    else:
        seen_deltas = set()
        for idx in range(0, 64, 2):
            dx, dy = struct.unpack_from("<bb", app3_bin, idx)
            if not (dy < 0 or (dy == 0 and dx < 0)) or (dx, dy) in seen_deltas:
                errors.append(f"Appendix 3 entry {idx // 2}: non-causal or duplicate delta ({dx}, {dy})")
                break
            seen_deltas.add((dx, dy))

    # 4. IDCT basis f32 LE (649 x 4 = 2,596 bytes, FNV-1a 0x9584B56E5C46B7D1)
    def _f32(val: float) -> float:
        return struct.unpack("<f", struct.pack("<f", val))[0]

    pi_f = _f32(3.14159265358979323846)
    md_idct = bytearray()
    for n_sz in range(2, 13):
        inv_n = _f32(1.0 / _f32(float(n_sz)))
        a0 = _f32(math.sqrt(inv_n))
        a1 = _f32(math.sqrt(_f32(2.0 * inv_n)))
        for k_i in range(n_sz):
            alpha = a0 if k_i == 0 else a1
            for x_i in range(n_sz):
                prod = (2 * x_i + 1) * k_i
                if (prod % n_sz == 0) and (((prod // n_sz) & 1) == 1):
                    v = 0.0
                else:
                    ang = _f32(_f32(pi_f * _f32(float(prod))) / _f32(2.0 * _f32(float(n_sz))))
                    v = _f32(alpha * _f32(math.cos(float(ang))))
                md_idct += struct.pack("<f", v)

    idct_bin = _read_hex_clean(tables_dir / "idct_basis_f32le.hex.txt")
    if idct_bin != bytes(md_idct) or len(idct_bin) != 2596 or _fnv1a64(idct_bin) != 0x9584B56E5C46B7D1:
        errors.append(
            f"IDCT basis mismatch: len={len(idct_bin)} fnv=0x{_fnv1a64(idct_bin):016X} (expected 2596, 0x9584B56E5C46B7D1)"
        )

    # 5. Priming prior weights g_prior_weights[94] (94 x u16 LE = 188 bytes, FNV-1a 0x0C1BFD9549D99B63)
    stripes_md_path = repo_root / "spec" / "XUASTC-LDR-Stripes.md"
    stripes_md = stripes_md_path.read_text(encoding="utf-8") if stripes_md_path.is_file() else ""
    m_pw = re.search(r"g_prior_weights\[94\]\s*=\s*\{(.*?)\}", stripes_md, re.S)
    pw_vals = (
        [int(x.strip(), 0) for x in re.sub(r"//[^\n]*", "", m_pw.group(1)).split(",") if x.strip()]
        if m_pw
        else []
    )
    md_pw = b"".join(struct.pack("<H", v) for v in pw_vals)
    pw_bin = _read_hex_clean(tables_dir / "priming_prior_weights_u16le.hex.txt")
    if pw_bin != md_pw or len(pw_bin) != 188 or _fnv1a64(pw_bin) != 0x0C1BFD9549D99B63:
        errors.append(
            f"Priming prior weights mismatch: len={len(pw_bin)} fnv=0x{_fnv1a64(pw_bin):016X} (expected 188, 0x0C1BFD9549D99B63)"
        )

    if errors:
        for e in errors:
            print(f"[FAIL] {e}", file=sys.stderr)
        return 1
    print(
        "[PASS] spec/tables/ verified 100% byte-identical to spec/*.md:\n"
        "  Appendix 1:   31,980 B (28 tables, 15,990 sorted seeds), FNV-1a = 0x1A87FC05B8555531\n"
        "  App1 index:      196 B (28 descriptors bw/bh/sub/ofs/n), FNV-1a = 0x7919FB5FFFA79271\n"
        "  Appendix 2:   30,933 B (10,311 valid ASTC configs),      FNV-1a = 0x8370E037E598AFB0\n"
        "  Appendix 3:       64 B (32 unique causal i8 deltas),     FNV-1a = 0xAD1C5ED81CE55B1D\n"
        "  IDCT basis:    2,596 B (649 IEEE-754 f32 LE constants),  FNV-1a = 0x9584B56E5C46B7D1\n"
        "  Prior wts:       188 B (94 u16 LE priming weights),      FNV-1a = 0x0C1BFD9549D99B63"
    )
    return 0


def main() -> int:
    repo_root = Path(__file__).resolve().parent
    default_manifest = repo_root / "corpus" / "manifest.json"

    ap = argparse.ArgumentParser(
        description="Verify XUASTC LDR decoder outputs against corpus/ref/."
    )
    ap.add_argument(
        "candidate_dir",
        nargs="?",
        help="Directory containing candidate decoder outputs (<dir>/<case_id>/L*_Y*_F*.*)",
    )
    ap.add_argument(
        "--manifest",
        default=str(default_manifest),
        help="Path to corpus/manifest.json (default: %(default)s)",
    )
    ap.add_argument(
        "--case",
        action="append",
        default=[],
        help="Filter to specific case ID or prefix (repeatable, e.g. --case 01 --case 09)",
    )
    ap.add_argument(
        "--strict",
        action="store_true",
        help="Require 100%% bit-exact .astc and pixel-exact .png on all checked cases",
    )
    ap.add_argument(
        "--astc-only",
        action="store_true",
        help="Verify only .astc block outputs (skip PNG checks)",
    )
    ap.add_argument(
        "--png-only",
        action="store_true",
        help="Verify only _rgba.png and _deblock.png outputs (skip .astc checks)",
    )
    ap.add_argument(
        "--min-psnr",
        type=float,
        default=55.0,
        help="Minimum PSNR (dB) vs. reference on DCT levels in conformance mode (default: 55.0)",
    )
    ap.add_argument(
        "--summary",
        action="store_true",
        help="Print one summary line per case instead of per-file details",
    )
    ap.add_argument(
        "--astc-unit",
        action="store_true",
        help="Verify standalone physical .astc -> _rgba.png unit vectors in corpus/astc_unit/",
    )
    ap.add_argument(
        "--invalid",
        action="store_true",
        help="Run fail-closed negative must-reject suite in corpus/invalid/ using --cmd",
    )
    ap.add_argument(
        "--cmd",
        default=None,
        help="Decoder command template for --invalid (must include {input}; optional {out_dir})",
    )
    ap.add_argument(
        "--timeout",
        type=float,
        default=5.0,
        help="Per-case wall-clock timeout in seconds for --invalid (default: 5.0)",
    )
    ap.add_argument(
        "--memory-mb",
        type=int,
        default=256,
        help="Per-process memory limit in MiB for --invalid, 0 to disable (uses RLIMIT_AS on POSIX; pass 0 for ASan/TSan/MSan or 64-bit Go/JVM/.NET; default: 256)",
    )
    ap.add_argument(
        "--keep-temp",
        action="store_true",
        help="Keep per-case temporary output directories in --invalid mode instead of deleting them",
    )
    ap.add_argument(
        "--temp-dir",
        default=None,
        help="Directory for per-case outputs in --invalid mode (implies --keep-temp)",
    )
    ap.add_argument(
        "--no-control",
        action="store_true",
        help="Skip the valid positive control file check in --invalid mode",
    )
    ap.add_argument(
        "--verify-tables",
        action="store_true",
        help="Verify all 5 spec/tables/*.hex.txt + .tsv files against spec/*.md (FNV-1a + invariants)",
    )
    ap.add_argument(
        "--list",
        action="store_true",
        help="List all test cases in manifest.json (or astc_unit/invalid manifest) and exit",
    )

    args = ap.parse_args()

    if args.verify_tables:
        return run_verify_tables(repo_root)

    if args.astc_unit and args.invalid:
        ap.error("--astc-unit and --invalid cannot be combined")

    if args.astc_unit:
        return run_astc_unit(args, repo_root)

    if args.invalid:
        return run_invalid_suite(args, repo_root)

    manifest_path = Path(args.manifest).resolve()
    corpus_dir = manifest_path.parent
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (FileNotFoundError, OSError, json.JSONDecodeError) as e:
        print(f"ERROR: failed to read manifest {manifest_path}: {e}", file=sys.stderr)
        return 2
    cases = manifest["cases"]

    if args.list:
        print(
            f"{'CASE ID':<38} {'BLK':<5} {'PROF':<6} {'S':<2} {'STR':<3} "
            f"{'Q':<5} {'DCT':<3} {'RES':<9} {'L':<2} {'CS':<6} {'A':<1} {'DEB':<3}"
        )
        print("-" * 96)
        for c in cases:
            print(
                f"{c['id']:<38} {c['block_size']:<5} {c['profile']:<6} "
                f"{c['level0_syntax']:<2} {c['level0_stripes']:<3} "
                f"{str(c['quality']):<5} {'on' if c['dct'] else 'off':<3} "
                f"{c['width']}x{c['height']:<4} {c['levels']:<2} "
                f"{'sRGB' if c['srgb'] else 'lin':<6} {'Y' if c['has_alpha'] else 'N':<1} "
                f"{c['deblock_filter_id']:<3}"
            )
        return 0

    if not args.candidate_dir:
        ap.error("candidate_dir is required (unless --list is passed)")
    if args.astc_only and args.png_only:
        ap.error("--astc-only and --png-only cannot be combined")

    cand_root = Path(args.candidate_dir).resolve()
    if not cand_root.is_dir():
        print(f"ERROR: candidate_dir does not exist or is not a directory: {cand_root}", file=sys.stderr)
        return 2

    if args.case:
        selected = []
        for c in cases:
            if any(c["id"] == f or c["id"].startswith(f) for f in args.case):
                selected.append(c)
        if not selected:
            print(f"ERROR: no cases matched --case {args.case}", file=sys.stderr)
            return 2
        cases = selected

    single_case_mode = len(cases) == 1
    mode_label = "STRICT (bit-exact)" if args.strict else f"CONFORMANCE (DCT min PSNR >= {args.min_psnr:.1f} dB)"
    print(f"XUASTC LDR Verification [{mode_label}] - {len(cases)} case(s)")
    print("-" * 78)

    total_cases = 0
    passed_cases = 0
    exact_cases = 0
    total_checks = 0
    passed_checks = 0
    exact_checks = 0
    min_seen_psnr = float("inf")
    max_seen_err = 0
    any_missing_png_metrics = False

    for c in cases:
        total_cases += 1
        cid = c["id"]
        cdir = resolve_case_dir(cand_root, cid, single_case_mode)
        case_ok = True
        case_exact = True
        case_min_psnr = float("inf")
        case_max_err = 0
        case_missing_png_metrics = False
        case_lines: List[str] = []

        for img in c["images"]:
            tag = f"L{img['level']}_Y{img['layer']}_F{img['face']}"

            if not args.png_only:
                total_checks += 1
                ref_astc = corpus_dir / img["astc"]
                cand_astc = cdir / f"{tag}.astc"
                ok, ex, msg = compare_astc(
                    cand_astc,
                    ref_astc,
                    c["block_width"],
                    c["block_height"],
                    img["width"],
                    img["height"],
                    img["blocks_x"],
                    img["blocks_y"],
                    img["dct"],
                    args.strict,
                )
                if args.astc_only and not args.strict and img["dct"] and ok and not ex:
                    ok = False
                    msg = (
                        f"{msg} - UNVERIFIED DCT WEIGHTS (--astc-only skips mandatory PSNR >= "
                        f"{args.min_psnr:.1f} dB check; run without --astc-only or pass --strict)"
                    )
                if ok:
                    passed_checks += 1
                else:
                    case_ok = False
                if ex:
                    exact_checks += 1
                else:
                    case_exact = False
                if not args.summary or not ok:
                    case_lines.append(f"  {tag}.astc        : {'PASS' if ok else 'FAIL'} - {msg}")

            if not args.astc_only:
                # 1. Non-deblocked RGBA8
                total_checks += 1
                ref_png = corpus_dir / img["rgba_png"]
                cand_png = cdir / f"{tag}_rgba.png"
                ok, ex, m, msg = compare_png(
                    cand_png,
                    ref_png,
                    img["width"],
                    img["height"],
                    c["has_alpha"],
                    img["dct"],
                    args.strict,
                    args.min_psnr,
                )
                if ok:
                    passed_checks += 1
                else:
                    case_ok = False
                if ex:
                    exact_checks += 1
                else:
                    case_exact = False
                if m:
                    p = m["psnr_rgba"] if c["has_alpha"] else m["psnr_rgb"]
                    if p < case_min_psnr:
                        case_min_psnr = p
                    if m["max_err"] > case_max_err:
                        case_max_err = m["max_err"]
                else:
                    case_missing_png_metrics = True
                if not args.summary or not ok:
                    case_lines.append(f"  {tag}_rgba.png    : {'PASS' if ok else 'FAIL'} - {msg}")

                # 2. Deblocked RGBA8 (when DeblockFilterID == 1)
                if "deblock_png" in img:
                    total_checks += 1
                    ref_deb = corpus_dir / img["deblock_png"]
                    cand_deb = cdir / f"{tag}_deblock.png"
                    ok, ex, m, msg = compare_png(
                        cand_deb,
                        ref_deb,
                        img["width"],
                        img["height"],
                        c["has_alpha"],
                        img["dct"],
                        args.strict,
                        args.min_psnr,
                    )
                    if ok:
                        passed_checks += 1
                    else:
                        case_ok = False
                    if ex:
                        exact_checks += 1
                    else:
                        case_exact = False
                    if m:
                        p = m["psnr_rgba"] if c["has_alpha"] else m["psnr_rgb"]
                        if p < case_min_psnr:
                            case_min_psnr = p
                        if m["max_err"] > case_max_err:
                            case_max_err = m["max_err"]
                    else:
                        case_missing_png_metrics = True
                    if not args.summary or not ok:
                        case_lines.append(
                            f"  {tag}_deblock.png : {'PASS' if ok else 'FAIL'} - {msg}"
                        )
                elif args.strict:
                    unexpected_deb = cdir / f"{tag}_deblock.png"
                    if unexpected_deb.is_file():
                        total_checks += 1
                        case_ok = False
                        case_exact = False
                        case_lines.append(
                            f"  {tag}_deblock.png : FAIL - UNEXPECTED DEBLOCK OUTPUT "
                            f"(manifest deblock_filter_id == {c.get('deblock_filter_id', 0)}; DeblockFilterID is not 1)"
                        )

        if case_missing_png_metrics:
            any_missing_png_metrics = True
        if case_min_psnr < min_seen_psnr:
            min_seen_psnr = case_min_psnr
        if case_max_err > max_seen_err:
            max_seen_err = case_max_err

        if case_ok:
            passed_cases += 1
        if case_exact:
            exact_cases += 1

        if case_ok and case_exact:
            badge = "EXACT PASS"
        elif case_ok:
            badge = "CONFORMANT PASS"
        else:
            badge = "FAIL"

        if args.astc_only or case_missing_png_metrics:
            psnr_disp = "N/A"
            err_disp = "N/A"
        else:
            psnr_disp = "inf" if math.isinf(case_min_psnr) else f"{case_min_psnr:.2f} dB"
            err_disp = str(case_max_err)
        print(
            f"[{badge:<15}] {cid:<36} ({c['block_size']}, {c['profile']}, s{c['level0_syntax']}, "
            f"Q={c['quality']}, minPSNR={psnr_disp}, maxErr={err_disp})"
        )
        for line in case_lines:
            print(line)

    print("-" * 78)
    if args.astc_only or any_missing_png_metrics:
        overall_psnr = "N/A"
        overall_err = "N/A"
    else:
        overall_psnr = "inf" if math.isinf(min_seen_psnr) else f"{min_seen_psnr:.2f} dB"
        overall_err = str(max_seen_err)
    print(
        f"Cases : {passed_cases}/{total_cases} passed ({exact_cases} bit-exact)\n"
        f"Checks: {passed_checks}/{total_checks} passed ({exact_checks} bit-exact)\n"
        f"Worst : minPSNR={overall_psnr}, maxErr={overall_err}"
    )

    if passed_cases == total_cases:
        if exact_cases == total_cases:
            print("RESULT: 100% BIT-EXACT PASS")
        else:
            print("RESULT: CONFORMANT PASS")
        return 0
    else:
        print("RESULT: FAIL")
        return 1


if __name__ == "__main__":
    sys.exit(main())
