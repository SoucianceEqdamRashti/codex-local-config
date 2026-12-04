"""Check sealed shadow execution without modifying reports or official decisions."""
import argparse
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

from _shadow import (Failed, check_stryker, check_tlc, check_trx, checksum_lines, fingerprint,
                     inventory, load_plan, paths, require, selected)


def check_gate(root, output, plan, gate):
    command, report = paths(gate, root, output)
    receipt = (output / "receipt.txt").read_text(encoding="utf-8").splitlines()
    require(len(receipt) == 5 and receipt[0] == "shadow complete", "missing completed native receipt")
    require(receipt[1] == f"input {fingerprint(root, plan, command)}", "stale frozen inputs or plan")
    require(receipt[2].startswith("exit ") and receipt[3].startswith("elapsed ")
            and receipt[4] == f"command {json.dumps(command)}", "invalid or incompatible native receipt")
    actual = inventory(output)
    for name in ("SHA256SUMS", "receipt.txt"):
        actual.pop(name, None)
    require(checksum_lines(actual) == (output / "SHA256SUMS").read_text(encoding="utf-8"),
            "missing, changed or unexpected native output")
    require(gate.report in actual, "expected native report absent")
    code = int(receipt[2].split()[1])
    if gate.kind == "trx":
        return check_trx(report, gate.expected, code)
    if gate.kind == "tlc":
        return check_tlc(report.read_text(encoding="utf-8-sig"), gate.expected, code)
    console = (output / "console.log").read_text(encoding="utf-8-sig")
    if code != 0 and "initial test run" in console.lower() and "failed" in console.lower():
        raise Failed("native mutation pristine tests failed")
    require(code == 0 and "the final mutation score is" in console.lower(),
            "Stryker did not finalize a valid standard execution")
    for failure in ("coverage capture failed", "failed to get coverage", "failed to restart", "test runner crashed"):
        require(failure not in console.lower(), f"native runner integrity signal: {failure}")
    return check_stryker(json.loads(report.read_text(encoding="utf-8-sig")), gate.expected, root, console)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("gates", nargs="*")
    args = parser.parse_args()
    root, output = args.root.resolve(), args.output.resolve()
    try:
        plan, gates = load_plan(root)
        assigned = selected(gates, args.gates)
    except (OSError, ValueError, KeyError) as exc:
        print(f"blocked: {exc}", file=sys.stderr)
        return 2
    statuses = set()
    for gate in assigned:
        try:
            print(f"{gate.id}: passed: {check_gate(root, output / gate.id, plan, gate)}")
        except Failed as exc:
            print(f"{gate.id}: failed: {exc}")
            statuses.add(1)
        except (OSError, ValueError, TypeError, KeyError, ET.ParseError) as exc:
            print(f"{gate.id}: blocked: {exc}")
            statuses.add(2)
    result = 1 if 1 in statuses else 2 if 2 in statuses else 0
    print(f"shadow {'selected checks' if args.gates else 'plan'}: {('passed', 'failed', 'blocked')[result]}")
    return result


if __name__ == "__main__":
    sys.exit(main())
