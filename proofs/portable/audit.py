"""Check pinned source inventories and logical dependencies with Lean."""
from pathlib import Path
import os
import re
import subprocess


def declarations(source):
    # Restricted style used by this library. Named sections do not qualify names.
    stack = []
    for number, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
        tokens = line.split("--", 1)[0].split()
        if not tokens:
            continue
        head = tokens[0]
        if head in ("namespace", "section"):
            stack.append((head, tokens[1] if len(tokens) > 1 else ""))
        elif head == "end":
            label = tokens[1] if len(tokens) > 1 else ""
            if not stack or stack.pop()[1] != label:
                raise SystemExit(f"Scope mismatch at {source}:{number}")
        elif head in ("def", "theorem", "abbrev"):
            scope = [name for tag, name in stack if tag == "namespace"]
            yield head, ".".join([*scope, tokens[1]])
    if stack:
        raise SystemExit(f"Unclosed scope in {source}")


def inventory(files):
    return sorted(f"{source.name} {kind} {name}" for source in files
                  for kind, name in declarations(source))


def check_inventory(files, pin, omit=()):
    expected = sorted(line for line in pin.read_text(encoding="utf-8").splitlines()
                      if line.split()[0] not in omit)
    actual = inventory(files)
    if actual != expected or not expected:
        raise SystemExit(f"Inventory mismatch in {pin}. Missing {set(expected)-set(actual)}, "
                         f"unexpected {set(actual)-set(expected)} or duplicate entries.")


def audit(files, imports, log):
    items = [item for f in files for item in declarations(f)]
    targets = [name for _, name in items]
    if not targets or len(set(targets)) != len(targets):
        raise SystemExit("Missing or duplicate audit targets")
    program = "".join(f"import {n}\n" for n in imports)
    program += "".join(f"#print axioms {n}\n" for n in targets)
    proc = subprocess.run(["lean", "--stdin"], input=program, encoding="utf-8",
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log.write_text(proc.stdout, encoding="utf-8")
    if proc.returncode:
        raise SystemExit(proc.stdout[:2000])
    allowed = {"propext", "Classical.choice", "Quot.sound"}
    found = set()
    for line in proc.stdout.splitlines():
        match = re.fullmatch(r"'([^']+)' (?:does not depend on any axioms|depends on axioms: \[(.*)\])", line)
        if not match:
            raise SystemExit(f"Unexpected audit output: {line}")
        name, uses = match.groups()
        found.add(name)
        extra = set(uses.split(", ")) - allowed if uses else set()
        if extra:
            raise SystemExit(f"Disallowed dependencies for {name}: {extra}")
    if found != set(targets):
        raise SystemExit(f"Unexpected audit coverage: {found ^ set(targets)}")
    n = sum(kind == "theorem" for kind, _ in items)
    print(f"Checked {n} theorems and {len(found)-n} definitions or abbreviations. "
          "Only standard Lean logical dependencies allowed.")

if __name__ == "__main__":
    base = Path(os.environ["LEAN_PATH"])
    files = sorted(Path("XuastcLaws").glob("*.lean"))
    check_inventory(files + [Path("XuastcLaws.lean"), Path("Examples.lean")],
                    Path("inventory.txt"))
    if len(files) != 11:
        raise SystemExit("Expected eleven modules")
    expected = {"XuastcLaws." + f.stem for f in files}
    imports = {s.split()[1] for s in Path("XuastcLaws.lean").read_text(encoding="utf-8").splitlines()
               if s.startswith("import ")}
    if imports != expected:
        raise SystemExit("The umbrella module must import every library module.")
    audit(files + [Path("XuastcLaws.lean")], ["XuastcLaws"], base / "axioms.log")
    audit([Path("Examples.lean")], ["Examples"], base / "examples-axioms.log")
