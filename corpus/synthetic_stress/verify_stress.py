#!/usr/bin/env python3
"""
Synthetic XUASTC LDR KTX2 Stress Corpus Verifier (zero external dependencies, Python 3 stdlib only).

Verifies a candidate XUASTC LDR decoder against corpus/synthetic_stress/hashes.tsv
(2,464 synthetic .ktx2 files / 8,469 images, 8-way bit-exact SHA-256 verified).

Usage modes:
  1. Verify a pre-decoded output directory:
       python verify_stress.py <candidate_out_dir> [--summary] [--limit N]
                               [--block-size 6x6] [--syntax 4] [--case SUBSTR] [--strict]
     Expected per-image files under <candidate_out_dir>/<case_id>/:
       L<level>_Y<layer>_F<face>.astc
       L<level>_Y<layer>_F<face>_rgba.png      (or .rgba raw RGBA8 bytes)
       L<level>_Y<layer>_F<face>_deblock.png   (or _deblock.rgba; required when deblock_id == 1)

  2. Extract selected cases from synthetic_stress.zip, run a candidate CLI in parallel, and verify:
       python verify_stress.py --cmd "<decoder_cmd> {input} {out_dir}" [--jobs N]
                               [--limit N] [--block-size 8x8] [--syntax 5] [--summary] [--strict]

  3. Verify a batch hasher's TSV directly (fastest for full 2,464-file sweeps):
       python verify_stress.py --tsv <candidate_hashes.tsv> [--summary] [--limit N]
                               [--block-size ...] [--syntax ...] [--strict]
     Accepted TSV formats (optional header row):
       - 12-column: case_id level layer face width height bw bh deblock_id astc_sha256 rgba_sha256 deblock_sha256
       -  7-column: case_id level layer face astc_sha256 rgba_sha256 deblock_sha256
       - 20-column: same schema as hashes.tsv

  4. Utility actions:
       python verify_stress.py --verify-archive
       python verify_stress.py --extract <dest_dir> [--limit N] [--block-size ...] [--syntax ...]
"""

import argparse
import concurrent.futures
import hashlib
import json
import os
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib
from collections import Counter, defaultdict
from pathlib import Path
from typing import Dict, List, Optional, Tuple


SCRIPT_DIR = Path(__file__).resolve().parent
DEFAULT_ARCHIVE = SCRIPT_DIR / "synthetic_stress.zip"
DEFAULT_HASHES = SCRIPT_DIR / "hashes.tsv"
DEFAULT_MANIFEST = SCRIPT_DIR / "manifest.json"

PNG_SIG = b"\x89PNG\r\n\x1a\n"
ASTC_MAGIC = b"\x13\xab\xa1\x5c"


# ---------------------------------------------------------------------------
# Pure-Python PNG decoder (8-bit Gray / RGB / Gray+Alpha / RGBA, filters 0..4)
# ---------------------------------------------------------------------------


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
        pos += length + 4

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
                raise ValueError(f"{path}: unsupported PNG color type {color_type}")
        elif ctype == b"IDAT":
            idat_parts.append(chunk)
        elif ctype == b"IEND":
            break

    if width is None or height is None or width == 0 or height == 0:
        raise ValueError(f"{path}: invalid or missing IHDR")

    bpp = {0: 1, 2: 3, 4: 2, 6: 4}[color_type]
    stride = width * bpp
    raw = zlib.decompress(b"".join(idat_parts))
    expected_raw = height * (1 + stride)
    if len(raw) != expected_raw:
        raise ValueError(f"{path}: decompressed IDAT length {len(raw)} != expected {expected_raw}")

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
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + _paeth_predictor(a, b, c)) & 0xFF
        else:
            raise ValueError(f"{path}: invalid PNG filter type {ftype}")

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
        else:
            for x in range(width):
                g = row[x]
                out[out_pos] = g
                out[out_pos + 1] = g
                out[out_pos + 2] = g
                out[out_pos + 3] = 255
                out_pos += 4

        prev = row

    return width, height, bytes(out)


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1 << 20)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


# ---------------------------------------------------------------------------
# hashes.tsv Loader & Filtering
# ---------------------------------------------------------------------------


def load_hashes_tsv(path: Path) -> List[dict]:
    rows: List[dict] = []
    with path.open("r", encoding="utf-8") as f:
        header = f.readline().rstrip("\r\n").split("\t")
        if header[0] != "case_id":
            raise ValueError(f"{path}: unexpected header {header!r}")
        for line_no, line in enumerate(f, start=2):
            line = line.rstrip("\r\n")
            if not line:
                continue
            parts = line.split("\t")
            if len(parts) != 20:
                raise ValueError(f"{path}:{line_no}: expected 20 columns, got {len(parts)}")
            rows.append({
                "case_id": parts[0],
                "ktx2_bytes": int(parts[1]),
                "ktx2_sha256": parts[2],
                "level": int(parts[3]),
                "layer": int(parts[4]),
                "face": int(parts[5]),
                "width": int(parts[6]),
                "height": int(parts[7]),
                "bw": int(parts[8]),
                "bh": int(parts[9]),
                "syntax": int(parts[10]),
                "stripes": int(parts[11]),
                "primed": int(parts[12]),
                "srgb": int(parts[13]),
                "alpha": int(parts[14]),
                "dct": int(parts[15]),
                "deblock_id": int(parts[16]),
                "astc_sha256": parts[17],
                "rgba_sha256": parts[18],
                "deblock_sha256": parts[19],
            })
    return rows


def filter_cases(
    rows: List[dict],
    block_size: Optional[str],
    syntax: Optional[int],
    case_substr: Optional[str],
    limit: Optional[int],
) -> Tuple[List[str], Dict[str, List[dict]]]:
    by_case: Dict[str, List[dict]] = defaultdict(list)
    for r in rows:
        by_case[r["case_id"]].append(r)

    selected_ids: List[str] = []
    for cid in sorted(by_case.keys()):
        imgs = by_case[cid]
        if block_size:
            bs = f"{imgs[0]['bw']}x{imgs[0]['bh']}"
            if bs != block_size.lower():
                continue
        if syntax is not None:
            if not any(im["syntax"] == syntax for im in imgs):
                continue
        if case_substr:
            if case_substr not in cid:
                continue
        selected_ids.append(cid)
        if limit is not None and len(selected_ids) >= limit:
            break

    return selected_ids, {cid: by_case[cid] for cid in selected_ids}


# ---------------------------------------------------------------------------
# Output Directory Verification
# ---------------------------------------------------------------------------


def _hash_rgba_output(base_dir: Path, stem: str, exp_w: int, exp_h: int) -> Tuple[Optional[str], Optional[str]]:
    png_path = base_dir / f"{stem}.png"
    raw_path = base_dir / f"{stem}.rgba"
    if png_path.is_file():
        try:
            w, h, px = read_png_rgba8(png_path)
        except Exception as exc:
            return None, f"INVALID PNG {png_path.name}: {exc}"
        if (w, h) != (exp_w, exp_h):
            return None, f"{png_path.name} dims {w}x{h} != expected {exp_w}x{exp_h}"
        return sha256_bytes(px), None
    if raw_path.is_file():
        px = raw_path.read_bytes()
        exp_len = exp_w * exp_h * 4
        if len(px) != exp_len:
            return None, f"{raw_path.name} size {len(px)} != expected {exp_len}"
        return sha256_bytes(px), None
    return None, f"MISSING {stem}.png (or {stem}.rgba)"


def verify_case_dir(case_dir: Path, imgs: List[dict], strict: bool) -> Tuple[bool, int, int, List[str]]:
    """Verify all images for one case directory. Returns (passed, checked_imgs, failed_imgs, errors)."""
    errs: List[str] = []
    failed_imgs = 0
    for im in imgs:
        l, y, f = im["level"], im["layer"], im["face"]
        tag = f"L{l}_Y{y}_F{f}"
        img_ok = True

        # 1. .astc
        astc_path = case_dir / f"{tag}.astc"
        if not astc_path.is_file():
            errs.append(f"{tag}: MISSING {astc_path.name}")
            img_ok = False
        else:
            astc_bytes = astc_path.read_bytes()
            if len(astc_bytes) < 16 or astc_bytes[:4] != ASTC_MAGIC:
                errs.append(f"{tag}: INVALID ASTC header")
                img_ok = False
            else:
                got_astc = sha256_bytes(astc_bytes)
                if got_astc != im["astc_sha256"]:
                    errs.append(f"{tag}: ASTC SHA-256 mismatch (got {got_astc[:16]} != ref {im['astc_sha256'][:16]})")
                    img_ok = False

        # 2. RGBA8 (deblock OFF)
        got_rgba, rgba_err = _hash_rgba_output(case_dir, f"{tag}_rgba", im["width"], im["height"])
        if rgba_err:
            errs.append(f"{tag}: {rgba_err}")
            img_ok = False
        elif got_rgba != im["rgba_sha256"]:
            errs.append(f"{tag}: RGBA SHA-256 mismatch (got {got_rgba[:16]} != ref {im['rgba_sha256'][:16]})")
            img_ok = False

        # 3. RGBA8 (deblock ON, when deblock_id == 1)
        if im["deblock_id"] == 1:
            got_deb, deb_err = _hash_rgba_output(case_dir, f"{tag}_deblock", im["width"], im["height"])
            if deb_err:
                errs.append(f"{tag}: {deb_err}")
                img_ok = False
            elif got_deb != im["deblock_sha256"]:
                errs.append(f"{tag}: DEBLOCK SHA-256 mismatch (got {got_deb[:16]} != ref {im['deblock_sha256'][:16]})")
                img_ok = False
        elif strict:
            for ext in ("png", "rgba"):
                extra_deb = case_dir / f"{tag}_deblock.{ext}"
                if extra_deb.is_file():
                    errs.append(f"{tag}: unexpected {extra_deb.name} when deblock_id == 0 (--strict)")
                    img_ok = False

        if not img_ok:
            failed_imgs += 1

    if strict and case_dir.is_dir():
        allowed_files = set()
        for im in imgs:
            tag = f"L{im['level']}_Y{im['layer']}_F{im['face']}"
            allowed_files.add(f"{tag}.astc")
            allowed_files.add(f"{tag}_rgba.png")
            allowed_files.add(f"{tag}_rgba.rgba")
            if im["deblock_id"] == 1:
                allowed_files.add(f"{tag}_deblock.png")
                allowed_files.add(f"{tag}_deblock.rgba")
        extra_found = False
        for p in sorted(case_dir.iterdir()):
            if not p.is_file():
                continue
            name = p.name
            if not name.startswith("L") or "_Y" not in name or "_F" not in name:
                continue
            if name not in allowed_files:
                errs.append(f"unexpected extra image file {name} (--strict)")
                extra_found = True
        if extra_found:
            failed_imgs = min(len(imgs), max(failed_imgs, 1))

    return (failed_imgs == 0 and not errs), len(imgs), failed_imgs, errs


# ---------------------------------------------------------------------------
# Candidate Batch TSV Verification
# ---------------------------------------------------------------------------


def load_candidate_tsv(path: Path) -> Dict[Tuple[str, int, int, int], Tuple[str, str, str]]:
    out: Dict[Tuple[str, int, int, int], Tuple[str, str, str]] = {}
    with path.open("r", encoding="utf-8") as f:
        for line_no, raw_line in enumerate(f, start=1):
            line = raw_line.rstrip("\r\n")
            if not line:
                continue
            parts = line.split("\t")
            if line_no == 1 and parts[0] == "case_id":
                continue
            if len(parts) == 12:
                key = (parts[0], int(parts[1]), int(parts[2]), int(parts[3]))
                val = (parts[9].lower(), parts[10].lower(), parts[11].lower())
            elif len(parts) == 7:
                key = (parts[0], int(parts[1]), int(parts[2]), int(parts[3]))
                val = (parts[4].lower(), parts[5].lower(), parts[6].lower())
            elif len(parts) == 20:
                key = (parts[0], int(parts[3]), int(parts[4]), int(parts[5]))
                val = (parts[17].lower(), parts[18].lower(), parts[19].lower())
            else:
                raise ValueError(f"{path}:{line_no}: unsupported column count {len(parts)} (expected 7, 12, or 20)")
            out[key] = val
    return out


# ---------------------------------------------------------------------------
# Candidate CLI Runner (--cmd)
# ---------------------------------------------------------------------------


def _split_cmd_template(cmd_template: str, input_path: str, out_dir: str) -> List[str]:
    """Split command template BEFORE substituting paths so paths with spaces are never broken."""
    tokens = shlex.split(cmd_template, posix=(os.name != "nt"))
    out: List[str] = []
    for tok in tokens:
        if os.name == "nt" and len(tok) >= 2 and tok[0] == tok[-1] and tok[0] in ("'", '"'):
            tok = tok[1:-1]
        out.append(tok.replace("{input}", input_path).replace("{out_dir}", out_dir))
    return out


def _run_cmd_for_case(
    args_tuple: Tuple[str, Path, Path, str, List[dict], bool, Optional[float]]
) -> Tuple[str, bool, int, int, List[str]]:
    cid, ktx2_path, out_dir, cmd_template, imgs, strict, timeout_s = args_tuple
    out_dir.mkdir(parents=True, exist_ok=True)
    argv = _split_cmd_template(cmd_template, str(ktx2_path), str(out_dir))
    try:
        proc = subprocess.run(
            argv,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout_s,
        )
    except subprocess.TimeoutExpired:
        return cid, False, len(imgs), len(imgs), [f"CLI timed out after {timeout_s:.1f}s"]
    except OSError as e:
        return cid, False, len(imgs), len(imgs), [f"CLI launch failed: {e}"]
    if proc.returncode != 0:
        msg = (proc.stderr or proc.stdout or "").strip().splitlines()
        tail = msg[-1] if msg else ""
        return cid, False, len(imgs), len(imgs), [f"CLI exited with code {proc.returncode}: {tail}"]
    ok, n_imgs, n_fail, errs = verify_case_dir(out_dir, imgs, strict)
    return cid, ok, n_imgs, n_fail, errs


# ---------------------------------------------------------------------------
# Archive Integrity & Extraction Helpers
# ---------------------------------------------------------------------------


def verify_archive(archive_path: Path, manifest_path: Path, hashes_path: Path) -> int:
    if not archive_path.is_file():
        print(f"ERROR: archive not found: {archive_path}", file=sys.stderr)
        return 2
    if not manifest_path.is_file():
        print(f"ERROR: manifest not found: {manifest_path}", file=sys.stderr)
        return 2

    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    got_zip_sha = sha256_file(archive_path)
    exp_zip_sha = manifest.get("archive_sha256", "")
    got_tsv_sha = sha256_file(hashes_path)
    exp_tsv_sha = manifest.get("hashes_tsv_sha256", "")

    ok = True
    if got_zip_sha != exp_zip_sha:
        print(f"FAIL archive SHA-256: got {got_zip_sha} != expected {exp_zip_sha}", file=sys.stderr)
        ok = False
    if got_tsv_sha != exp_tsv_sha:
        print(f"FAIL hashes.tsv SHA-256: got {got_tsv_sha} != expected {exp_tsv_sha}", file=sys.stderr)
        ok = False

    rows = load_hashes_tsv(hashes_path)
    expected_ktx2: Dict[str, Tuple[int, str]] = {}
    for r in rows:
        expected_ktx2[r["case_id"]] = (r["ktx2_bytes"], r["ktx2_sha256"])

    with zipfile.ZipFile(archive_path, "r") as zf:
        names = sorted(zf.namelist())
        if len(names) != len(expected_ktx2):
            print(f"FAIL archive file count: {len(names)} != {len(expected_ktx2)}", file=sys.stderr)
            ok = False
        for name in names:
            cid = Path(name).stem
            raw = zf.read(name)
            exp = expected_ktx2.get(cid)
            if exp is None:
                print(f"FAIL unexpected archive member: {name}", file=sys.stderr)
                ok = False
                continue
            if len(raw) != exp[0] or sha256_bytes(raw) != exp[1]:
                print(f"FAIL member hash mismatch: {name}", file=sys.stderr)
                ok = False

    if ok:
        print(
            f"ARCHIVE OK: {archive_path.name} ({archive_path.stat().st_size:,} bytes, "
            f"{len(expected_ktx2)} .ktx2 files, {len(rows)} images, sha256={got_zip_sha[:16]}...)"
        )
        return 0
    return 1


def extract_cases(archive_path: Path, case_ids: List[str], dest_dir: Path) -> int:
    dest_dir.mkdir(parents=True, exist_ok=True)
    wanted = {f"{cid}.ktx2" for cid in case_ids}
    extracted = 0
    with zipfile.ZipFile(archive_path, "r") as zf:
        for name in zf.namelist():
            if name in wanted:
                (dest_dir / name).write_bytes(zf.read(name))
                extracted += 1
    print(f"Extracted {extracted} .ktx2 files into {dest_dir}")
    return 0 if extracted == len(wanted) else 1


# ---------------------------------------------------------------------------
# Main CLI
# ---------------------------------------------------------------------------


def main() -> int:
    ap = argparse.ArgumentParser(
        description="Verify a candidate XUASTC LDR decoder against the synthetic stress corpus."
    )
    ap.add_argument("candidate_dir", nargs="?", type=Path, help="Candidate output directory")
    ap.add_argument("--tsv", type=Path, help="Candidate batch TSV file to verify directly")
    ap.add_argument("--cmd", type=str, help="Candidate CLI template using {input} and {out_dir}")
    ap.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 4) // 2), help="Parallel jobs for --cmd")
    ap.add_argument("--timeout", type=float, default=60.0, help="Per-case timeout in seconds for --cmd, 0 to disable (default: 60.0)")
    ap.add_argument("--keep-temp", action="store_true", help="Keep temporary extracted inputs and outputs in --cmd mode")
    ap.add_argument("--temp-dir", type=Path, default=None, help="Directory for --cmd extracted inputs and outputs (implies --keep-temp)")
    ap.add_argument("--archive", type=Path, default=DEFAULT_ARCHIVE, help="Path to synthetic_stress.zip")
    ap.add_argument("--hashes", type=Path, default=DEFAULT_HASHES, help="Path to hashes.tsv")
    ap.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST, help="Path to manifest.json")
    ap.add_argument("--block-size", type=str, default=None, help="Filter by ASTC block size (e.g. 6x6, 12x12)")
    ap.add_argument("--syntax", type=int, default=None, choices=range(6), help="Filter cases containing syntax 0..5")
    ap.add_argument("--case", type=str, default=None, help="Filter cases whose ID contains substring")
    ap.add_argument("--limit", type=int, default=None, help="Limit verification to first N matching cases")
    ap.add_argument("--summary", action="store_true", help="Print compact summary only (suppress per-case pass lines)")
    ap.add_argument("--strict", action="store_true", help="Strict checks (reject unexpected _deblock or extra image files; use --verify-archive for manifest/zip integrity)")
    ap.add_argument("--verify-archive", action="store_true", help="Verify synthetic_stress.zip and hashes.tsv integrity")
    ap.add_argument("--extract", type=Path, default=None, help="Extract matching .ktx2 files into directory")
    args = ap.parse_args()

    if args.verify_archive:
        return verify_archive(args.archive, args.manifest, args.hashes)

    rows = load_hashes_tsv(args.hashes)
    selected_ids, by_case = filter_cases(rows, args.block_size, args.syntax, args.case, args.limit)
    if not selected_ids:
        print("ERROR: no cases matched the requested filters.", file=sys.stderr)
        return 2

    if args.extract is not None:
        return extract_cases(args.archive, selected_ids, args.extract)

    t0 = time.monotonic()
    total_cases = len(selected_ids)
    total_imgs = sum(len(by_case[cid]) for cid in selected_ids)
    passed_cases = 0
    failed_cases = 0
    failed_imgs = 0
    shown_failures = 0

    if args.tsv is not None:
        cand = load_candidate_tsv(args.tsv)
        for cid in selected_ids:
            imgs = by_case[cid]
            case_errs: List[str] = []
            case_img_fails = 0
            for im in imgs:
                key = (cid, im["level"], im["layer"], im["face"])
                tag = f"L{im['level']}_Y{im['layer']}_F{im['face']}"
                got = cand.get(key)
                if got is None:
                    case_errs.append(f"{tag}: MISSING row in candidate TSV")
                    case_img_fails += 1
                    continue
                ok = True
                if got[0] != im["astc_sha256"]:
                    case_errs.append(f"{tag}: ASTC mismatch ({got[0][:16]} != {im['astc_sha256'][:16]})")
                    ok = False
                if got[1] != im["rgba_sha256"]:
                    case_errs.append(f"{tag}: RGBA mismatch ({got[1][:16]} != {im['rgba_sha256'][:16]})")
                    ok = False
                if im["deblock_id"] == 1:
                    if got[2] != im["deblock_sha256"]:
                        case_errs.append(f"{tag}: DEBLOCK mismatch ({got[2][:16]} != {im['deblock_sha256'][:16]})")
                        ok = False
                elif args.strict and got[2] not in ("-", ""):
                    case_errs.append(f"{tag}: expected '-' for deblock_sha256 when deblock_id==0 (--strict)")
                    ok = False
                if not ok:
                    case_img_fails += 1

            if case_img_fails == 0:
                passed_cases += 1
                if not args.summary:
                    print(f"[PASS] {cid} ({len(imgs)} imgs)")
            else:
                failed_cases += 1
                failed_imgs += case_img_fails
                if shown_failures < 50:
                    shown_failures += 1
                    print(f"[FAIL] {cid}: " + "; ".join(case_errs[:4]))

    elif args.cmd is not None:
        if "{input}" not in args.cmd or "{out_dir}" not in args.cmd:
            ap.error("--cmd must contain both {input} and {out_dir} placeholders")
        if args.timeout < 0:
            ap.error("--timeout must be >= 0")
        timeout_s: Optional[float] = args.timeout if args.timeout > 0 else None
        keep_root: Optional[Path] = None
        if args.temp_dir is not None:
            keep_root = args.temp_dir.resolve()
            keep_root.mkdir(parents=True, exist_ok=True)
        elif args.keep_temp:
            keep_root = Path(tempfile.mkdtemp(prefix="xuastc_stress_run_"))

        def _execute_in(tmp: Path) -> None:
            nonlocal passed_cases, failed_cases, failed_imgs, shown_failures
            in_dir = tmp / "in"
            out_root = tmp / "out"
            in_dir.mkdir(parents=True, exist_ok=True)
            out_root.mkdir(parents=True, exist_ok=True)
            wanted = {f"{cid}.ktx2" for cid in selected_ids}
            with zipfile.ZipFile(args.archive, "r") as zf:
                for name in zf.namelist():
                    if name in wanted:
                        (in_dir / name).write_bytes(zf.read(name))

            work = [
                (cid, in_dir / f"{cid}.ktx2", out_root / cid, args.cmd, by_case[cid], args.strict, timeout_s)
                for cid in selected_ids
            ]
            with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as ex:
                for cid, ok, n_imgs, n_fail, errs in ex.map(_run_cmd_for_case, work):
                    if ok:
                        passed_cases += 1
                        if not args.summary:
                            print(f"[PASS] {cid} ({n_imgs} imgs)")
                    else:
                        failed_cases += 1
                        failed_imgs += n_fail
                        if shown_failures < 50:
                            shown_failures += 1
                            print(f"[FAIL] {cid}: " + "; ".join(errs[:4]))

        if keep_root is not None:
            _execute_in(keep_root)
            print(f"Kept temporary inputs/outputs in: {keep_root}")
        else:
            with tempfile.TemporaryDirectory(prefix="xuastc_stress_run_") as tmp_str:
                _execute_in(Path(tmp_str))

    elif args.candidate_dir is not None:
        cand_dir: Path = args.candidate_dir
        if not cand_dir.is_dir():
            print(f"ERROR: candidate directory not found: {cand_dir}", file=sys.stderr)
            return 2
        for cid in selected_ids:
            cdir = cand_dir / cid
            if not cdir.is_dir() and total_cases == 1:
                cdir = cand_dir
            ok, n_imgs, n_fail, errs = verify_case_dir(cdir, by_case[cid], args.strict)
            if ok:
                passed_cases += 1
                if not args.summary:
                    print(f"[PASS] {cid} ({n_imgs} imgs)")
            else:
                failed_cases += 1
                failed_imgs += n_fail
                if shown_failures < 50:
                    shown_failures += 1
                    print(f"[FAIL] {cid}: " + "; ".join(errs[:4]))
    else:
        ap.error("Provide <candidate_dir>, --tsv <file>, --cmd <template>, --verify-archive, or --extract <dir>")

    dt = time.monotonic() - t0
    status = "PASS" if failed_cases == 0 else "FAIL"
    print(
        f"\n[{status}] Synthetic Stress Corpus: {passed_cases}/{total_cases} files passed, "
        f"{total_imgs - failed_imgs}/{total_imgs} images bit-exact ({failed_cases} failed files, "
        f"{failed_imgs} failed images) in {dt:.2f}s"
    )
    return 0 if failed_cases == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
