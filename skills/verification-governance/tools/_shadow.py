"""Frozen Markdown plan and native checks for the shadow pilot."""
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import xml.etree.ElementTree as ET


class Blocked(ValueError):
    """Execution or evidence integrity did not establish the check."""


class Failed(ValueError):
    """Valid evidence does not meet the frozen expectation."""


@dataclass(frozen=True)
class Gate:
    id: str
    kind: str
    command: list
    report: str
    expected: dict


def require(condition, reason):
    if not condition:
        raise Blocked(reason)


def load_plan(root):
    review = (root / "pr-review.md").read_text(encoding="utf-8-sig")
    start, end = "<!-- verification-plan -->", "<!-- /verification-plan -->"
    require(review.count(start) == review.count(end) == 1, "expected exactly one frozen plan")
    frozen = review.split(start, 1)[1].split(end, 1)[0].strip()
    rows = frozen.splitlines()
    require(len(rows) >= 3 and rows[0] == "| Gate | Tool | Command | Report | Expected |",
            "expected the five-column verification plan")
    gates = {}
    for row in rows[2:]:
        gate_id, kind, cmd, report, expected = (field.strip() for field in row.strip().strip("|").split("|"))
        command, expectation = (json.loads(item.strip("`")) for item in (cmd, expected))
        path = PurePosixPath(report.strip("`"))
        require(re.fullmatch(r"[a-z][a-z0-9-]*", gate_id) and gate_id not in gates, "invalid or repeated gate ID")
        require(kind in {"trx", "stryker", "tlc"}, "unsupported native evidence kind")
        require(isinstance(command, list) and command and all(isinstance(arg, str) and arg for arg in command),
                "expected a nonempty native argument array")
        require(isinstance(expectation, dict), "expected native check parameters")
        require(path.parts and not path.is_absolute() and ".." not in path.parts and "\\" not in str(path)
                and ":" not in str(path) and str(path) not in {"receipt.txt", "SHA256SUMS", "console.log"},
                "unsupported native report path")
        gates[gate_id] = Gate(gate_id, kind, command, str(path), expectation)
    return frozen, gates


def selected(gates, names):
    require(len(set(names)) == len(names) and set(names) <= gates.keys(), "unknown or repeated selected gate")
    return [gates[name] for name in names] if names else list(gates.values())


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def inventory(root, ignored=()):
    hashes = {}
    def unreadable(error):
        raise error
    for directory, folders, files in os.walk(root, followlinks=False, onerror=unreadable):
        folder = Path(directory)
        folders[:] = sorted(name for name in folders if name not in ignored)
        require(not any((folder / name).is_symlink() for name in folders), "linked input or output directory")
        for name in sorted(files):
            path = folder / name
            require(path.is_file() and not path.is_symlink(), "linked or nonregular input or output file")
            hashes[path.relative_to(root).as_posix()] = digest(path)
    return hashes


def fingerprint(root, plan, command):
    files = inventory(root, {".git", "bin", "obj", ".vs", "TestResults", "__pycache__", "states"})
    require("requirements.md" in files, "authoritative requirements are missing")
    for doc in ("pr-review.md", "pr-summary.md"):
        files.pop(doc, None)
    pins = {"plan": hashlib.sha256(plan.encode()).hexdigest(),
            "run": digest(Path(__file__).with_name("verify_run.py")),
            "check": digest(Path(__file__).with_name("verify_check.py")),
            "nativeReaders": digest(Path(__file__))}
    for arg in command:
        path = Path(arg)
        if path.is_absolute() and path.is_file():
            pins[str(path)] = digest(path)
    return hashlib.sha256(json.dumps([files, pins], sort_keys=True).encode()).hexdigest()


def paths(gate, root, output):
    report = output / gate.report
    def resolve(arg):
        arg = re.sub(r"{env:([A-Z][A-Z0-9_]*)}", lambda m: os.environ[m[1]], arg)
        return arg.replace("{root}", str(root)).replace("{out}", str(output)).replace("{report}", str(report))
    command = [resolve(arg) for arg in gate.command]
    exe = shutil.which(command[0])
    require(exe is not None, f"tool unavailable: {command[0]}")
    command[0] = str(Path(exe).resolve())
    return command, report


def checksum_lines(hashes):
    return "".join(f"{value}  {key}\n" for key, value in sorted(hashes.items()))


def check_trx(report, expected, code):
    require(code in (0, 1, 2), "unexpected test runner exit")
    root = ET.parse(report).getroot()
    counters = root.find("./{*}ResultSummary/{*}Counters")
    results = root.findall("./{*}Results/{*}UnitTestResult")
    require(root.tag.rsplit("}", 1)[-1] == "TestRun" and counters is not None and results, "incomplete TRX")
    ids = {row.get("executionId") for row in results}
    names = {row.get("testName"): row.get("outcome") for row in results}
    require(None not in ids and None not in names and len(ids) == len(names) == len(results),
            "missing or ambiguous test identities")
    require(all(int(counters.get(field, "-1")) == len(results) for field in ("total", "executed")),
            "TRX counts do not match complete execution")
    outcomes = set(names.values())
    require(outcomes <= {"Passed", "Failed"}, "test execution contained incomplete outcomes")
    for label, recorded in (("passed", "Passed"), ("failed", "Failed")):
        require(int(counters.get(label, "-1")) == sum(value == recorded for value in names.values()),
                "TRX outcome count disagrees")
    cases = expected["cases"]
    require(isinstance(cases, list) and cases and len(set(cases)) == len(cases), "empty or duplicate expected cases")
    require(set(cases) <= names.keys(), f"TRX missing cases: {', '.join(sorted(set(cases) - names.keys()))}")
    if "Failed" in outcomes:
        raise Failed("failed native tests: " + ", ".join(name for name, result in names.items() if result == "Failed"))
    require(code == 0, "test runner failed despite passing TRX")
    return f"{len(results)} passing native cases, all {len(cases)} required cases present"


def check_tlc(text, expected, code):
    require(re.search(r"^Finished in ", text, re.M), "TLC did not finalize")
    found = re.findall(r"^Error: Invariant (\w+) is violated\.", text, re.M)
    if "invariant" in expected:
        if code == 0 and "No error has been found" in text:
            raise Failed("model mutation survived")
        require(code == 12 and found == [expected["invariant"]]
                and "State 1:" in text, "missing expected named TLC invariant counterexample")
        return f"model defect detected by {found[0]}"
    if code == 12 and found:
        raise Failed(f"model invariant violation: {', '.join(found)}")
    require(code == 0 and "Model checking completed. No error has been found." in text
            and re.search(r"[1-9][0-9,]* distinct states found", text), "no successful exhaustive TLC result")
    return "native TLC exhaustive check passed"


def unique_rows(rows, label):
    values = {}
    for row in rows:
        key = str(row["id"])
        require(key and key not in values, f"duplicate {label} identity")
        values[key] = row
    return values


def check_stryker(native, expected, root, console=""):
    files = expected["files"]
    require(isinstance(files, list) and files and len(set(files)) == len(files), "empty or duplicate mutation scope")
    require(isinstance(native, dict) and isinstance(native.get("files"), dict)
            and isinstance(native.get("testFiles"), dict), "invalid Stryker report structure")
    if "version" in expected:
        require(re.findall(r"^Version:\s+(\S+)\s*$", console, re.M) == [expected["version"]],
                "unexpected Stryker version")
    tests = unique_rows((item for file in native["testFiles"].values() for item in file["tests"]), "test")
    require(tests, "native test participation absent")
    for case in expected.get("cases", []):
        require(sum(row["name"] == case for row in tests.values()) == 1, f"required native test absent or ambiguous: {case}")
    seen, mutants = set(), []
    for path, file in native["files"].items():
        native_path = path.replace("\\", "/")
        matches = [name for name in files if native_path == name or native_path.endswith("/" + name)]
        require(len(matches) <= 1, "ambiguous native file scope")
        if matches:
            name = matches[0]
            source = root / name
            require(name not in seen and source.resolve().is_relative_to(root.resolve()) and source.is_file(),
                    "duplicate or missing frozen mutation source")
            require(file["source"].replace("\r\n", "\n") == source.read_text(encoding="utf-8-sig"),
                    "native source differs from frozen input")
            seen.add(name)
        for mutant in file["mutants"]:
            status = mutant["status"]
            require(status in {"Killed", "Survived", "NoCoverage", "Timeout", "Ignored", "CompileError"},
                    f"incomplete or invalid Stryker disposition: {status}")
            require(matches or status in {"Ignored", "CompileError"}, "execution outside frozen mutation scope")
            killed = [str(x) for x in mutant.get("killedBy", [])]
            require(set(killed) <= tests.keys() and (status != "Killed" or killed), "invalid native test attribution")
            mutants.append((matches[0] if matches else None, mutant))
    require(seen == set(files), "expected mutation files missing")
    unique_rows((mutant for _, mutant in mutants), "mutant")
    selected = [row for name, row in mutants if name and row["status"] not in {"Ignored", "CompileError"}]
    require(selected and all(any(name == f and row["status"] not in {"Ignored", "CompileError"} for name, row in mutants)
                             for f in files),
            "empty scoreable population or missing native execution in expected scope")
    if expected.get("singleton"):
        require(len(selected) == 1, "fresh-worker target did not produce exactly one scoreable candidate")
    counts = {status: sum(x["status"] == status for x in selected)
              for status in ("Killed", "Timeout", "Survived", "NoCoverage")}
    score = 100 * (counts["Killed"] + counts["Timeout"]) / len(selected)
    if console:
        native_scores = re.findall(r"The final mutation score is (\d+(?:\.\d+)?)\s*%", console)
        scheduled = re.findall(r"\b(\d+)\s+total mutants will be tested", console)
        require(len(native_scores) == 1 and abs(float(native_scores[0]) - score) <= 0.011,
                "native console and report scores disagree")
        require(scheduled == [str(len(selected) - counts["NoCoverage"])], "native scheduled count and report disagree")
    critical = expected.get("critical")
    if critical:
        test_ids = {key for key, row in tests.items() if row["name"] == critical["test"]}
        require(len(test_ids) == 1, "named critical case absent or ambiguous")
        matched = []
        for name, row in mutants:
            start, end = row["location"]["start"], row["location"]["end"]
            if (name, start["line"], start["column"], end["line"], end["column"], row["mutatorName"], row["replacement"]) == (
                critical["file"], critical["line"], critical["column"], critical["endLine"], critical["endColumn"],
                critical["mutator"], critical["replacement"],
            ):
                matched.append(row)
        require(len(matched) <= 1, "ambiguous exact critical transformation")
        if not matched or matched[0]["status"] != "Killed" or not test_ids.intersection(map(str, matched[0].get("killedBy", []))):
            raise Failed(f"critical transformation lacks a named kill (native score {score:.2f}%)")
    if score < expected["threshold"]:
        raise Failed(f"native score {score:.2f}% below {expected['threshold']}% ({counts})")
    ignored = sum(name is not None and row["status"] == "Ignored" for name, row in mutants)
    compiler = sum(name is not None and row["status"] == "CompileError" for name, row in mutants)
    return f"native score {score:.2f}% {counts}; ignored={ignored}, compile errors={compiler}"
