#!/usr/bin/env python3
"""
Extended Synthetic XUASTC LDR KTX2 Stress Corpus Verifier (zero external dependencies, Python 3 stdlib only).

Verifies a candidate XUASTC LDR decoder against corpus/extended_stress/shards/shard_00..09
(10,000 synthetic .ktx2 files / 23,186 images across 10 sharded ZIP archives; 267/267 bitstream and
container coverage buckets hit on shard_00 alone and across all 10 shards combined).

Usage modes:
  1. Verify shard archive and reference TSV integrity:
       python verify_extended.py --verify-archive [--shard 0 | --shard 0,1 | --all]

  2. Verify a batch hasher's TSV directly (fastest for full 10,000-file sweeps):
       python verify_extended.py --tsv <candidate_hashes.tsv> [--shard 0 | --shard 0,1 | --all]
                                 [--summary] [--limit N] [--block-size ...] [--syntax ...] [--strict]
     Accepted TSV formats (optional header row):
       - 12-column: case_id level layer face width height bw bh deblock_id astc_sha256 rgba_sha256 deblock_sha256
       -  7-column: case_id level layer face astc_sha256 rgba_sha256 deblock_sha256
       - 20-column: same schema as shards/shard_NN.tsv.gz

  3. Extract selected cases, run a candidate CLI in parallel, and verify:
       python verify_extended.py --cmd "<decoder_cmd> {input} {out_dir}" [--shard 0 | --all] [--jobs N]
                                 [--limit N] [--block-size 8x8] [--syntax 5] [--summary] [--strict]

  4. Verify a pre-decoded output directory:
       python verify_extended.py <candidate_out_dir> [--shard 0 | --all] [--summary] [--limit N]
                                 [--block-size 6x6] [--syntax 4] [--case SUBSTR] [--strict]
     Expected per-image files under <candidate_out_dir>/<case_id>/:
       L<level>_Y<layer>_F<face>.astc
       L<level>_Y<layer>_F<face>_rgba.png      (or .rgba raw RGBA8 bytes)
       L<level>_Y<layer>_F<face>_deblock.png   (or _deblock.rgba; required when deblock_id == 1)

  5. Extract selected .ktx2 files:
       python verify_extended.py --extract <dest_dir> [--shard 0 | --all] [--limit N]
                                 [--block-size ...] [--syntax ...] [--case SUBSTR]
"""

import argparse
import concurrent.futures
import gzip
import hashlib
import json
import os
import shlex
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib
from collections import defaultdict
from pathlib import Path
from typing import Dict, List, Optional, Tuple


SCRIPT_DIR = Path(__file__).resolve().parent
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
    saw_ihdr = False
    saw_iend = False
    idat_parts: List[bytes] = []

    while pos + 8 <= len(data):
        length, ctype = struct.unpack(">I4s", data[pos : pos + 8])
        pos += 8
        if pos + length + 4 > len(data):
            raise ValueError(f"{path}: truncated PNG chunk {ctype!r}")
        chunk = data[pos : pos + length]
        stored_crc = struct.unpack(">I", data[pos + length : pos + length + 4])[0]
        calc_crc = zlib.crc32(chunk, zlib.crc32(ctype)) & 0xFFFFFFFF
        if stored_crc != calc_crc:
            raise ValueError(
                f"{path}: PNG chunk {ctype!r} CRC32 mismatch (0x{stored_crc:08x} != 0x{calc_crc:08x})"
            )
        pos += length + 4

        if ctype == b"IHDR":
            if saw_ihdr:
                raise ValueError(f"{path}: duplicate IHDR chunk")
            saw_ihdr = True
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
            saw_iend = True
            break

    if not saw_ihdr or width is None or height is None or width == 0 or height == 0:
        raise ValueError(f"{path}: invalid or missing IHDR")
    if not saw_iend:
        raise ValueError(f"{path}: missing IEND chunk")

    bpp = {0: 1, 2: 3, 4: 2, 6: 4}[color_type]
    stride = width * bpp
    expected_raw = height * (1 + stride)
    decomp = zlib.decompressobj()
    raw = decomp.decompress(b"".join(idat_parts), expected_raw + 1)
    if len(raw) == expected_raw:
        raw += decomp.flush(1)
    if not decomp.eof or len(raw) != expected_raw:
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
# Manifest & Shard Selection / TSV Loading
# ---------------------------------------------------------------------------


def load_manifest(manifest_path: Path) -> dict:
    if not manifest_path.is_file():
        raise FileNotFoundError(f"manifest not found: {manifest_path}")
    return json.loads(manifest_path.read_text(encoding="utf-8"))


def select_shards(manifest: dict, shard_arg: Optional[str], use_all: bool) -> List[dict]:
    shards = manifest.get("shards", [])
    if not shards:
        raise ValueError("manifest contains no shards")
    if use_all and shard_arg is not None:
        raise ValueError("cannot combine --shard and --all")
    if use_all or shard_arg is None:
        return list(shards)
    by_idx = {int(s["shard"]): s for s in shards}
    chosen: List[dict] = []
    seen = set()
    for tok in shard_arg.split(","):
        tok = tok.strip()
        if not tok:
            continue
        if tok.lower() == "all":
            return list(shards)
        if tok.lower().startswith("shard_"):
            tok = tok[6:]
        try:
            idx = int(tok)
        except ValueError as exc:
            raise ValueError(f"invalid shard selector {tok!r}") from exc
        if idx not in by_idx:
            raise ValueError(f"shard {idx} not found in manifest (valid: {sorted(by_idx)})")
        if idx not in seen:
            seen.add(idx)
            chosen.append(by_idx[idx])
    if not chosen:
        raise ValueError("empty --shard selection")
    return chosen


def load_shard_tsv_gz(path: Path, shard_idx: int) -> List[dict]:
    rows: List[dict] = []
    with gzip.open(path, "rt", encoding="utf-8") as f:
        header = f.readline().rstrip("\r\n").split("\t")
        if not header or header[0] != "case_id":
            raise ValueError(f"{path}: unexpected header {header!r}")
        for line_no, line in enumerate(f, start=2):
            line = line.rstrip("\r\n")
            if not line:
                continue
            parts = line.split("\t")
            if len(parts) != 20:
                raise ValueError(f"{path}:{line_no}: expected 20 columns, got {len(parts)}")
            rows.append({
                "shard": shard_idx,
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


def load_selected_rows(base_dir: Path, selected_shards: List[dict]) -> Tuple[List[dict], Dict[str, Path]]:
    rows: List[dict] = []
    case_to_zip: Dict[str, Path] = {}
    for s in selected_shards:
        tsv_path = base_dir / s["tsv_gz"]
        zip_path = base_dir / s["zip"]
        if not tsv_path.is_file():
            raise FileNotFoundError(f"missing shard TSV: {tsv_path}")
        srows = load_shard_tsv_gz(tsv_path, int(s["shard"]))
        rows.extend(srows)
        for r in srows:
            case_to_zip[r["case_id"]] = zip_path
    return rows, case_to_zip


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
    if limit is not None and limit <= 0:
        raise ValueError(f"--limit must be >= 1 (got {limit})")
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

        got_rgba, rgba_err = _hash_rgba_output(case_dir, f"{tag}_rgba", im["width"], im["height"])
        if rgba_err:
            errs.append(f"{tag}: {rgba_err}")
            img_ok = False
        elif got_rgba != im["rgba_sha256"]:
            errs.append(f"{tag}: RGBA SHA-256 mismatch (got {got_rgba[:16]} != ref {im['rgba_sha256'][:16]})")
            img_ok = False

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
# Candidate Batch TSV Loader
# ---------------------------------------------------------------------------


def load_candidate_tsv(
    path: Path,
) -> Dict[Tuple[str, int, int, int], Tuple[str, str, str, Optional[Tuple[int, int, int, int, int]]]]:
    out: Dict[Tuple[str, int, int, int], Tuple[str, str, str, Optional[Tuple[int, int, int, int, int]]]] = {}
    opener = gzip.open if path.suffix.lower() == ".gz" else open
    with opener(path, "rt", encoding="utf-8") as f:
        for line_no, raw_line in enumerate(f, start=1):
            line = raw_line.rstrip("\r\n")
            if not line:
                continue
            parts = line.split("\t")
            if line_no == 1 and parts[0] == "case_id":
                continue
            if len(parts) == 12:
                key = (parts[0], int(parts[1]), int(parts[2]), int(parts[3]))
                meta = (int(parts[4]), int(parts[5]), int(parts[6]), int(parts[7]), int(parts[8]))
                val = (parts[9].lower(), parts[10].lower(), parts[11].lower(), meta)
            elif len(parts) == 7:
                key = (parts[0], int(parts[1]), int(parts[2]), int(parts[3]))
                val = (parts[4].lower(), parts[5].lower(), parts[6].lower(), None)
            elif len(parts) == 20:
                key = (parts[0], int(parts[3]), int(parts[4]), int(parts[5]))
                meta = (int(parts[6]), int(parts[7]), int(parts[8]), int(parts[9]), int(parts[16]))
                val = (parts[17].lower(), parts[18].lower(), parts[19].lower(), meta)
            else:
                raise ValueError(f"{path}:{line_no}: unsupported column count {len(parts)} (expected 7, 12, or 20)")
            if key in out:
                raise ValueError(f"{path}:{line_no}: duplicate row for {key!r}")
            out[key] = val
    return out


# ---------------------------------------------------------------------------
# Candidate CLI Runner (--cmd)
# ---------------------------------------------------------------------------


def _split_cmd_template(cmd_template: str, input_path: str, out_dir: str) -> List[str]:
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


def verify_archives(base_dir: Path, selected_shards: List[dict]) -> int:
    ok = True
    total_files = 0
    total_imgs = 0
    total_zip_bytes = 0
    seen_case_ids = set()

    for s in selected_shards:
        name = s["name"]
        zip_path = base_dir / s["zip"]
        tsv_path = base_dir / s["tsv_gz"]
        if not zip_path.is_file():
            print(f"FAIL {name}: missing archive {zip_path}", file=sys.stderr)
            ok = False
            continue
        if not tsv_path.is_file():
            print(f"FAIL {name}: missing TSV {tsv_path}", file=sys.stderr)
            ok = False
            continue

        got_zip_sha = sha256_file(zip_path)
        got_tsv_sha = sha256_file(tsv_path)
        if got_zip_sha != s.get("zip_sha256", ""):
            print(f"FAIL {name}: zip SHA-256 mismatch ({got_zip_sha} != {s.get('zip_sha256', '')})", file=sys.stderr)
            ok = False
        if zip_path.stat().st_size != int(s.get("zip_bytes", -1)):
            print(f"FAIL {name}: zip byte size mismatch", file=sys.stderr)
            ok = False
        if got_tsv_sha != s.get("tsv_gz_sha256", ""):
            print(f"FAIL {name}: tsv.gz SHA-256 mismatch ({got_tsv_sha} != {s.get('tsv_gz_sha256', '')})", file=sys.stderr)
            ok = False
        if tsv_path.stat().st_size != int(s.get("tsv_gz_bytes", -1)):
            print(f"FAIL {name}: tsv.gz byte size mismatch", file=sys.stderr)
            ok = False

        with gzip.open(tsv_path, "rb") as gz_f:
            raw_tsv = gz_f.read()
        if "tsv_uncompressed_sha256" in s and sha256_bytes(raw_tsv) != s["tsv_uncompressed_sha256"]:
            print(f"FAIL {name}: uncompressed TSV SHA-256 mismatch", file=sys.stderr)
            ok = False

        rows = load_shard_tsv_gz(tsv_path, int(s["shard"]))
        expected_ktx2: Dict[str, Tuple[int, str]] = {}
        for r in rows:
            expected_ktx2[r["case_id"]] = (r["ktx2_bytes"], r["ktx2_sha256"])

        if len(expected_ktx2) != int(s.get("files", -1)):
            print(f"FAIL {name}: TSV file count {len(expected_ktx2)} != manifest {s.get('files')}", file=sys.stderr)
            ok = False
        if len(rows) != int(s.get("images", -1)):
            print(f"FAIL {name}: TSV image count {len(rows)} != manifest {s.get('images')}", file=sys.stderr)
            ok = False

        for cid in expected_ktx2:
            if cid in seen_case_ids:
                print(f"FAIL {name}: duplicate case_id across shards: {cid}", file=sys.stderr)
                ok = False
            seen_case_ids.add(cid)

        with zipfile.ZipFile(zip_path, "r") as zf:
            names = sorted(zf.namelist())
            if len(names) != len(set(names)):
                print(f"FAIL {name}: duplicate archive member names", file=sys.stderr)
                ok = False
            if len(names) != len(expected_ktx2):
                print(f"FAIL {name}: zip member count {len(names)} != {len(expected_ktx2)}", file=sys.stderr)
                ok = False
            for mname in names:
                if Path(mname).name != mname or "/" in mname or "\\" in mname or not mname.endswith(".ktx2"):
                    print(f"FAIL {name}: invalid archive member path {mname!r}", file=sys.stderr)
                    ok = False
                    continue
                cid = mname[:-5]
                raw = zf.read(mname)
                exp = expected_ktx2.get(cid)
                if exp is None:
                    print(f"FAIL {name}: unexpected archive member {mname}", file=sys.stderr)
                    ok = False
                    continue
                if len(raw) != exp[0] or sha256_bytes(raw) != exp[1]:
                    print(f"FAIL {name}: member hash/size mismatch on {mname}", file=sys.stderr)
                    ok = False

        total_files += len(expected_ktx2)
        total_imgs += len(rows)
        total_zip_bytes += zip_path.stat().st_size

    if ok:
        print(
            f"ARCHIVES OK: {len(selected_shards)} shard(s), {total_files:,} .ktx2 files, "
            f"{total_imgs:,} images, {total_zip_bytes:,} zip bytes verified"
        )
        return 0
    return 1


def extract_cases(
    selected_ids: List[str],
    case_to_zip: Dict[str, Path],
    dest_dir: Path,
) -> int:
    dest_dir.mkdir(parents=True, exist_ok=True)
    by_zip: Dict[Path, set] = defaultdict(set)
    for cid in selected_ids:
        by_zip[case_to_zip[cid]].add(f"{cid}.ktx2")

    extracted = 0
    for zip_path, wanted in sorted(by_zip.items()):
        try:
            with zipfile.ZipFile(zip_path, "r") as zf:
                for name in zf.namelist():
                    if name in wanted:
                        if Path(name).name != name or "/" in name or "\\" in name:
                            raise ValueError(f"unsafe archive member path: {name!r}")
                        (dest_dir / name).write_bytes(zf.read(name))
                        extracted += 1
        except (OSError, zipfile.BadZipFile, ValueError) as exc:
            print(f"ERROR: failed reading archive {zip_path}: {exc}", file=sys.stderr)
            return 2
    if extracted != len(selected_ids):
        print(f"ERROR: extracted {extracted} != expected {len(selected_ids)} files", file=sys.stderr)
        return 1
    print(f"Extracted {extracted:,} .ktx2 files into {dest_dir}")
    return 0


# ---------------------------------------------------------------------------
# Main CLI
# ---------------------------------------------------------------------------


def main() -> int:
    ap = argparse.ArgumentParser(
        description="Verify a candidate XUASTC LDR decoder against the sharded extended stress corpus."
    )
    ap.add_argument("candidate_dir", nargs="?", type=Path, help="Candidate pre-decoded output directory")
    ap.add_argument("--manifest", type=Path, default=DEFAULT_MANIFEST, help="Path to manifest.json")
    ap.add_argument("--shard", type=str, default=None, help="Shard index or comma list (e.g. 0 or 0,1; default: all)")
    ap.add_argument("--all", action="store_true", help="Select all shards (default)")
    ap.add_argument("--tsv", type=Path, help="Candidate batch TSV (or .tsv.gz) to verify directly")
    ap.add_argument("--cmd", type=str, help="Candidate CLI template using {input} and {out_dir}")
    ap.add_argument("--jobs", type=int, default=max(1, (os.cpu_count() or 4) // 2), help="Parallel jobs for --cmd")
    ap.add_argument("--timeout", type=float, default=60.0, help="Per-case timeout in seconds for --cmd, 0 to disable (default: 60.0)")
    ap.add_argument("--keep-temp", action="store_true", help="Keep temporary extracted inputs/outputs in --cmd mode")
    ap.add_argument("--temp-dir", type=Path, default=None, help="Directory for --cmd extracted inputs/outputs (implies --keep-temp)")
    ap.add_argument("--block-size", type=str, default=None, help="Filter by ASTC block size (e.g. 6x6, 12x12)")
    ap.add_argument("--syntax", type=int, default=None, choices=range(6), help="Filter cases containing syntax 0..5")
    ap.add_argument("--case", type=str, default=None, help="Filter cases whose ID contains substring")
    ap.add_argument("--limit", type=int, default=None, help="Limit verification to first N matching cases")
    ap.add_argument("--summary", action="store_true", help="Print compact summary only (suppress per-case pass lines)")
    ap.add_argument("--strict", action="store_true", help="Strict checks (reject unexpected _deblock or extra image files)")
    ap.add_argument("--verify-archive", action="store_true", help="Verify shard .zip and .tsv.gz SHA-256 and member integrity")
    ap.add_argument("--extract", type=Path, default=None, help="Extract matching .ktx2 files into directory")
    args = ap.parse_args()

    modes_selected = sum(
        1
        for flag in (
            args.verify_archive,
            args.extract is not None,
            args.tsv is not None,
            args.cmd is not None,
            args.candidate_dir is not None,
        )
        if flag
    )
    if modes_selected > 1:
        print(
            "ERROR: specify only one action mode (<candidate_dir>, --tsv, --cmd, --verify-archive, or --extract).",
            file=sys.stderr,
        )
        return 2

    try:
        manifest = load_manifest(args.manifest)
        selected_shards = select_shards(manifest, args.shard, args.all)
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    base_dir = args.manifest.resolve().parent

    if args.verify_archive:
        return verify_archives(base_dir, selected_shards)

    try:
        rows, case_to_zip = load_selected_rows(base_dir, selected_shards)
        selected_ids, by_case = filter_cases(rows, args.block_size, args.syntax, args.case, args.limit)
    except Exception as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2
    if not selected_ids:
        print("ERROR: no cases matched the requested filters.", file=sys.stderr)
        return 2

    if args.extract is not None:
        return extract_cases(selected_ids, case_to_zip, args.extract)

    t0 = time.monotonic()
    total_cases = len(selected_ids)
    total_imgs = sum(len(by_case[cid]) for cid in selected_ids)
    passed_cases = 0
    failed_cases = 0
    failed_imgs = 0
    shown_failures = 0

    if args.tsv is not None:
        if not args.tsv.is_file():
            print(f"ERROR: candidate TSV not found: {args.tsv}", file=sys.stderr)
            return 2
        try:
            cand = load_candidate_tsv(args.tsv)
        except Exception as exc:
            print(f"ERROR: failed parsing candidate TSV {args.tsv}: {exc}", file=sys.stderr)
            return 2
        cand_by_cid: Dict[str, set] = defaultdict(set)
        for ck in cand:
            cand_by_cid[ck[0]].add(ck)
        for cid in selected_ids:
            imgs = by_case[cid]
            case_errs: List[str] = []
            case_img_fails = 0
            expected_keys = set()
            for im in imgs:
                key = (cid, im["level"], im["layer"], im["face"])
                expected_keys.add(key)
                tag = f"L{im['level']}_Y{im['layer']}_F{im['face']}"
                got = cand.get(key)
                if got is None:
                    case_errs.append(f"{tag}: MISSING row in candidate TSV")
                    case_img_fails += 1
                    continue
                ok = True
                if got[3] is not None:
                    exp_meta = (im["width"], im["height"], im["bw"], im["bh"], im["deblock_id"])
                    if got[3] != exp_meta:
                        case_errs.append(f"{tag}: metadata mismatch ({got[3]} != {exp_meta})")
                        ok = False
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
            if args.strict:
                extra_keys = sorted(cand_by_cid.get(cid, set()) - expected_keys)
                for ek in extra_keys:
                    case_errs.append(f"L{ek[1]}_Y{ek[2]}_F{ek[3]}: unexpected extra TSV row (--strict)")
                    case_img_fails = min(len(imgs), max(case_img_fails, 1))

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
            keep_root = Path(tempfile.mkdtemp(prefix="xuastc_ext_stress_run_"))

        def _execute_in(tmp: Path) -> None:
            nonlocal passed_cases, failed_cases, failed_imgs, shown_failures
            in_dir = tmp / "in"
            out_root = tmp / "out"
            in_dir.mkdir(parents=True, exist_ok=True)
            out_root.mkdir(parents=True, exist_ok=True)
            rc = extract_cases(selected_ids, case_to_zip, in_dir)
            if rc != 0:
                failed_cases = total_cases
                failed_imgs = total_imgs
                return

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
            with tempfile.TemporaryDirectory(prefix="xuastc_ext_stress_run_") as tmp_str:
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
        f"\n[{status}] Extended Stress Corpus ({len(selected_shards)} shard(s)): "
        f"{passed_cases}/{total_cases} files passed, "
        f"{total_imgs - failed_imgs}/{total_imgs} images bit-exact ({failed_cases} failed files, "
        f"{failed_imgs} failed images) in {dt:.2f}s"
    )
    return 0 if failed_cases == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
