#!/usr/bin/env python3
"""
Standalone zero-dependency verifier for corpus/traces/.

Checks:
  1. manifest.json SHA-256 & byte-length integrity for every state/*.jsonl and dct/*_dct.jsonl file.
  2. Every state/*.jsonl reconstructs the exact physical ASTC block payload matching
     corpus/ref/<case>/L<level>_Y<layer>_F<face>.astc (100% SHA-256 exact).
  3. Every dct/*_dct.jsonl passes:
     - JSONL schema & IEEE-754 float32 round-trip (decimal == exact 8-hex-char binary32 bits)
     - Independent pure-Python float32 formula checks (q_clamped, jpeg_q_scale, mean_weight,
       adaptive_factor, level_scale, dequant_deadzone, weight_idx_0_64 = clamp(int((idct+mean)+0.5),0,64))
     - Exact bise_weights match against the paired state/*.jsonl block weights (for all paired files).
"""

import argparse
import hashlib
import json
import math
import struct
import sys
from pathlib import Path


def f32(x: float) -> float:
    return struct.unpack("<f", struct.pack("<f", float(x)))[0]


def f32_hex(x: float) -> str:
    return f"0x{struct.unpack('<I', struct.pack('<f', float(x)))[0]:08x}"


def check_f32_pair(val, hex_str: str, ctx: str) -> float:
    got_bits = struct.unpack("<I", struct.pack("<f", float(val)))[0]
    exp_bits = int(hex_str, 16)
    if got_bits != exp_bits:
        raise AssertionError(f"{ctx}: float32 round-trip mismatch {val!r} -> 0x{got_bits:08x} != {hex_str}")
    return struct.unpack("<f", struct.pack("<I", exp_bits))[0]


def sha256_bytes(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def verify_state_file(path: Path, entry: dict, corpus_dir: Path) -> dict:
    lines = path.read_text(encoding="utf-8").splitlines()
    if len(lines) < 3:
        raise AssertionError(f"{path.name}: too few lines ({len(lines)})")

    hdr = json.loads(lines[0])
    if hdr.get("type") != "level_header":
        raise AssertionError(f"{path.name}: line 1 must be level_header")

    bx_cnt, by_cnt = hdr["blocks_x"], hdr["blocks_y"]
    expected_blocks = bx_cnt * by_cnt
    stripes_seen = set()
    stripe_ends = set()
    blocks = {}
    astc_payload = bytearray()

    for idx, raw in enumerate(lines[1:], start=2):
        rec = json.loads(raw)
        t = rec.get("type")
        if t == "stripe_header":
            stripes_seen.add(rec["stripe"])
        elif t == "stripe_end":
            if not rec.get("sync_ok"):
                raise AssertionError(f"{path.name}:{idx}: sync_ok is false")
            stripe_ends.add(rec["stripe"])
        elif t == "block":
            key = (rec["bx"], rec["by"])
            if key in blocks:
                raise AssertionError(f"{path.name}:{idx}: duplicate block {key}")
            hex_s = rec["astc_hex"]
            if len(hex_s) != 32:
                raise AssertionError(f"{path.name}:{idx}: astc_hex length != 32")
            blk_bytes = bytes.fromhex(hex_s)
            astc_payload.extend(blk_bytes)
            blocks[key] = rec
        else:
            raise AssertionError(f"{path.name}:{idx}: unknown record type {t!r}")

    if len(blocks) != expected_blocks:
        raise AssertionError(f"{path.name}: block count {len(blocks)} != {expected_blocks}")
    if len(stripes_seen) != hdr["stripes"] or stripes_seen != stripe_ends:
        raise AssertionError(f"{path.name}: stripe header/end mismatch ({stripes_seen} vs {stripe_ends})")

    # Verify raster order & match against corpus/ref/*.astc
    ref_astc = corpus_dir / entry["ref_astc"]
    ref_bytes = ref_astc.read_bytes()
    if len(ref_bytes) != 16 + expected_blocks * 16:
        raise AssertionError(f"{path.name}: ref .astc size mismatch")
    if ref_bytes[16:] != bytes(astc_payload):
        for i in range(expected_blocks):
            if ref_bytes[16 + i * 16 : 32 + i * 16] != astc_payload[i * 16 : (i + 1) * 16]:
                raise AssertionError(f"{path.name}: physical ASTC mismatch at block index {i}")
    if sha256_bytes(ref_bytes) != entry["ref_astc_sha256"]:
        raise AssertionError(f"{path.name}: ref .astc sha256 mismatch")

    return {"hdr": hdr, "blocks": blocks}


def verify_dct_file(path: Path, entry: dict, paired_state: dict | None) -> tuple[int, int]:
    lines = path.read_text(encoding="utf-8").splitlines()
    if len(lines) < 2:
        raise AssertionError(f"{path.name}: too few lines ({len(lines)})")

    hdr = json.loads(lines[0])
    if hdr.get("type") != "dct_level_header":
        raise AssertionError(f"{path.name}: line 1 must be dct_level_header")

    dct_q = f32(hdr["int_q"] / 2.0)
    q_clamped = f32(min(max(dct_q, 1.0), 100.0))
    jqs = f32(f32(5000.0 / q_clamped) if q_clamped < 50.0 else f32(200.0 - f32(2.0 * q_clamped)))
    jqs = f32(jqs * f32(1.0 / 100.0))
    if f32_hex(jqs) != hdr["jpeg_q_scale_hex"]:
        raise AssertionError(f"{path.name}: jpeg_q_scale mismatch {f32_hex(jqs)} != {hdr['jpeg_q_scale_hex']}")
    check_f32_pair(hdr["jpeg_q_scale"], hdr["jpeg_q_scale_hex"], f"{path.name}:hdr.jpeg_q_scale")
    check_f32_pair(hdr["sx"], hdr["sx_hex"], f"{path.name}:hdr.sx")
    check_f32_pair(hdr["sy"], hdr["sy_hex"], f"{path.name}:hdr.sy")

    planes_checked = 0
    samples_checked = 0

    for idx, raw in enumerate(lines[1:], start=2):
        rec = json.loads(raw)
        if rec.get("type") != "dct_plane":
            raise AssertionError(f"{path.name}:{idx}: expected dct_plane")
        planes_checked += 1
        bx, by, pl, np = rec["bx"], rec["by"], rec["plane"], rec["num_planes"]
        gw, gh = rec["gw"], rec["gh"]
        total = gw * gh

        mean_w = check_f32_pair(rec["mean_weight"], rec["mean_weight_hex"], f"{path.name}:{idx}:mean_weight")
        exp_mean = f32(f32(rec["dc_sym"]) / f32(rec["coding_scale"]))
        if f32_hex(mean_w) != f32_hex(exp_mean):
            raise AssertionError(f"{path.name}:{idx}: mean_weight mismatch")

        span_len = check_f32_pair(rec["span_len"], rec["span_len_hex"], f"{path.name}:{idx}:span_len")
        af = check_f32_pair(rec["adaptive_factor"], rec["adaptive_factor_hex"], f"{path.name}:{idx}:adaptive_factor")
        wqf = check_f32_pair(rec["weight_quant_factor"], rec["weight_quant_factor_hex"], f"{path.name}:{idx}:weight_quant_factor")
        ls = check_f32_pair(rec["level_scale"], rec["level_scale_hex"], f"{path.name}:{idx}:level_scale")

        exp_af = f32(f32(64.0 / f32(max(span_len, 14.0))) * wqf)
        exp_ls = f32(jqs * exp_af)
        if f32_hex(af) != f32_hex(exp_af) or f32_hex(ls) != f32_hex(exp_ls):
            raise AssertionError(f"{path.name}:{idx}: adaptive quant mismatch")

        for ci, c in enumerate(rec["ac"]):
            q_base = check_f32_pair(c["q_base"], c["q_base_hex"], f"{path.name}:{idx}:ac[{ci}].q_base")
            dq = check_f32_pair(c["dequant"], c["dequant_hex"], f"{path.name}:{idx}:ac[{ci}].dequant")
            exp_q = 1 if q_clamped >= 100.0 else max(1, int(f32(f32(q_base * ls) + 0.5)))
            if c["quant"] != exp_q:
                raise AssertionError(f"{path.name}:{idx}:ac[{ci}]: quant {c['quant']} != {exp_q}")
            x, y, coeff = c["x"], c["y"], c["coeff"]
            if (x == 1 and y == 0) or (x == 0 and y == 1):
                exp_dq = f32(f32(coeff) * f32(exp_q))
            else:
                tau = f32(0.5 * f32(exp_q))
                mag = f32(tau + f32(f32(abs(coeff)) * f32(exp_q)))
                exp_dq = f32(-mag) if coeff < 0 else mag
            if f32_hex(dq) != f32_hex(exp_dq):
                raise AssertionError(f"{path.name}:{idx}:ac[{ci}]: dequant {f32_hex(dq)} != {f32_hex(exp_dq)}")

        idct_f32 = rec["idct_f32"]
        idct_hex = rec["idct_hex"]
        widx = rec["weight_idx_0_64"]
        bise = rec["bise_weights"]
        if not (len(idct_f32) == len(idct_hex) == len(widx) == len(bise) == total):
            raise AssertionError(f"{path.name}:{idx}: array length mismatch vs {total}")

        for i in range(total):
            v = check_f32_pair(idct_f32[i], idct_hex[i], f"{path.name}:{idx}:idct[{i}]")
            t = f32(f32(v + mean_w) + 0.5)
            t = 0.0 if not (t > 0.0) else t
            t = 64.0 if not (t < 64.0) else t
            exp_idx = int(t)
            if widx[i] != exp_idx:
                raise AssertionError(f"{path.name}:{idx}:i={i}: weight_idx {widx[i]} != {exp_idx}")
        samples_checked += total

        if paired_state is not None:
            blk = paired_state["blocks"].get((bx, by))
            if blk is None:
                raise AssertionError(f"{path.name}:{idx}: block {(bx, by)} missing in paired state trace")
            if blk.get("w_mode") != "DCT":
                raise AssertionError(f"{path.name}:{idx}: block {(bx, by)} is not DCT in state trace")
            st_weights = blk["weights"]
            plane_slice = [st_weights[i * np + pl] for i in range(total)]
            if plane_slice != bise:
                raise AssertionError(f"{path.name}:{idx}: bise_weights != paired state trace weights")

    return planes_checked, samples_checked


def main() -> int:
    ap = argparse.ArgumentParser(description="Verify corpus/traces/ integrity and cross-consistency")
    ap.add_argument("--traces-dir", type=Path, default=Path(__file__).resolve().parent)
    ap.add_argument("--corpus", type=Path, default=None, help="Path to corpus/ directory (default: parent of traces-dir)")
    args = ap.parse_args()

    traces_dir = args.traces_dir
    corpus_dir = args.corpus if args.corpus else traces_dir.parent
    manifest = json.loads((traces_dir / "manifest.json").read_text(encoding="utf-8"))

    state_cache = {}
    total_state_blocks = 0
    for e in manifest["state_traces"]:
        p = traces_dir / e["path"]
        data = p.read_bytes()
        if len(data) != e["bytes"] or sha256_bytes(data) != e["sha256"]:
            raise AssertionError(f"Manifest mismatch on {e['path']}")
        res = verify_state_file(p, e, corpus_dir)
        state_cache[(e["case"], e["level"], e["layer"], e["face"])] = res
        total_state_blocks += len(res["blocks"])

    total_dct_planes = 0
    total_dct_samples = 0
    paired_dct_files = 0
    for e in manifest["dct_traces"]:
        p = traces_dir / e["path"]
        data = p.read_bytes()
        if len(data) != e["bytes"] or sha256_bytes(data) != e["sha256"]:
            raise AssertionError(f"Manifest mismatch on {e['path']}")
        paired = state_cache.get((e["case"], e["level"], e["layer"], e["face"]))
        if paired is not None:
            paired_dct_files += 1
        pc, sc = verify_dct_file(p, e, paired)
        total_dct_planes += pc
        total_dct_samples += sc

    print(
        f"PASS: {len(manifest['state_traces'])} state traces ({total_state_blocks} blocks, 100% ref .astc SHA-256 exact) + "
        f"{len(manifest['dct_traces'])} DCT traces ({total_dct_planes} planes, {total_dct_samples} samples, "
        f"{paired_dct_files}/{len(manifest['dct_traces'])} cross-checked vs state weights, 100% IEEE-754 f32 bit-exact)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
