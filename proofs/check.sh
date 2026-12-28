#!/usr/bin/env bash
# Fail-closed build and kernel axiom audit for XuastcProofs.
set -euo pipefail
cd "$(dirname "$0")"

lean --version
lake build

# Verify every public theorem in AxiomAudit.lean depends ONLY on standard Lean axioms.
if ! audit_out="$(lake env lean XuastcProofs/AxiomAudit.lean 2>&1)"; then
  printf '%s\n' "$audit_out" >&2
  exit 1
fi
printf '%s\n' "$audit_out"

python3 -B -X utf8 - "$audit_out" <<'PY'
import re, sys

out = sys.argv[1]
allowed = {"propext", "Classical.choice", "Quot.sound"}

# Collapse line-wrapped theorem prints (Lean wraps long names across lines).
lines = []
for raw in out.splitlines():
    s = raw.strip()
    if not s:
        continue
    if s.startswith("'"):
        lines.append(s)
    elif lines:
        lines[-1] += " " + s
    else:
        raise SystemExit(f"Unexpected audit output before first declaration: {raw}")

expected_count = 85
found = set()
for line in lines:
    m = re.fullmatch(r"'([^']+)' (?:does not depend on any axioms|depends on axioms: \[(.*)\])", line)
    if not m:
        raise SystemExit(f"Unexpected audit line: {line}")
    name, uses = m.groups()
    found.add(name)
    extra = set(uses.split(", ")) - allowed if uses else set()
    if extra:
        raise SystemExit(f"Disallowed axioms for {name}: {extra}")

if len(found) != expected_count:
    raise SystemExit(f"Theorem count mismatch: audited {len(found)}, expected {expected_count}")

print(f"[PASS] Audited {len(found)}/{expected_count} public XuastcProofs theorems: only standard Lean axioms.")
PY
