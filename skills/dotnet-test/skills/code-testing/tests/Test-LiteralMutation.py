"""Run a literal Counter mutation through actual Roslyn compilation and an xUnit VSTest assertion."""
import hashlib
import json
import re
import shutil
import subprocess
import sys
import uuid
from pathlib import Path


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def write(path, data):
    path.write_text(json.dumps(data), encoding="utf-8")


skill = Path(__file__).resolve().parents[1]
runner = skill / "scripts" / "Invoke-LiteralMutation.py"
fixture = Path.cwd() / "TestResults" / ("literal-fixture-" + uuid.uuid4().hex)
fixture.mkdir(parents=True)
source = fixture / "source"
source.mkdir()
for name in ("Counter", "ObligationExamples"):
    shutil.copytree(skill / "examples" / name, source / name, ignore=shutil.ignore_patterns("bin", "obj"))
template = skill.parents[2] / "verification-governance" / "templates" / "coverage-policy.yaml"
fixture_policy = template.read_text(encoding="utf-8").replace("status: pending", "status: approved").replace(
    "approvedBy: null", "approvedBy: synthetic-executor-fixture"
)
(source / "coverage-policy.yaml").write_bytes(fixture_policy.encode("utf-8"))
write(source / "stryker.json", {"stryker-config": {
    "test-runner": "vstest", "coverage-analysis": "off", "concurrency": 1,
}})
inputs = {path.relative_to(source).as_posix(): digest(path) for path in source.rglob("*") if path.is_file()}
manifest = source / ".verification-snapshot.json"
write(manifest, {"schemaVersion": 1, "baseRevision": "0" * 40, "inputs": inputs})
project = fixture / "project"
shutil.copytree(source, project)
relative = "Counter/Counter.cs"
lines = (source / relative).read_bytes().decode("utf-8-sig").splitlines()
line = next(i for i, value in enumerate(lines, 1) if "amount <= 0" in value)
column = lines[line - 1].index("amount <= 0") + 1
test_project = "ObligationExamples/ObligationExamples.csproj"
test = "ObligationExamples.Tests.Deterministic"
sdk = subprocess.check_output(["dotnet", "--version"], text=True).strip()
sdk_location = subprocess.check_output(["dotnet", "--list-sdks"], text=True)
sdk_entry = next(line for line in sdk_location.splitlines() if line.startswith(f"{sdk} ["))
sdk_root = Path(sdk_entry.split(" [", 1)[1].removesuffix("]"))
csc = sdk_root / sdk / "Roslyn" / "bincore" / "csc.dll"
compiler_command = ["dotnet", "exec", str(csc), "-version"]
compiler = subprocess.check_output(compiler_command, text=True).strip().split()[0]
runtimes = subprocess.check_output(["dotnet", "--list-runtimes"], text=True)
runtime = [line.split()[1] for line in runtimes.splitlines() if line.startswith("Microsoft.NETCore.App 10.")][-1]
runner_help = subprocess.check_output(["dotnet", "vstest", "-?"], text=True)
vstest = re.search(r"(?m)^VSTest version (\S+)", runner_help).group(1)
build = ["dotnet", "build", test_project, "--disable-build-servers", "-p:NuGetAudit=false"]
cache = Path.home() / ".nuget" / "packages"
if cache.is_dir():
    build += ["--source", str(cache)]
request = {
    "schemaVersion": 1,
    "producer": "literal-integration-fixture",
    "candidate": {
        "file": relative, "original": "amount <= 0", "mutator": "Equality mutation",
        "replacement": "amount < 0", "sourceSha256": inputs[relative],
        "location": {
            "start": {"line": line, "column": column},
            "end": {"line": line, "column": column + len("amount <= 0")}
        }
    },
    "inputs": inputs | {".verification-snapshot.json": digest(manifest)},
    "snapshotManifest": ".verification-snapshot.json",
    "tests": [test],
    "toolProbes": {
        "compiler": {"command": compiler_command, "version": compiler},
        "runtime": {"command": ["dotnet", "--list-runtimes"], "version": runtime},
        "runner": {"command": ["dotnet", "vstest", "-?"], "version": vstest}
    },
    "buildCommand": build,
    "testCommand": ["dotnet", "test", test_project, "--no-build", "--no-restore", "--disable-build-servers",
                    "--filter", f"FullyQualifiedName={test}", "--logger", "trx;LogFileName=literal.trx",
                    "--results-directory", ".literal-mutation-results"],
    "testReport": ".literal-mutation-results/literal.trx",
    "timeoutSeconds": 90
}
write(project / "request.json", request)
cmd = [sys.executable, "-B", str(runner), "--project-root", str(project), "--snapshot-root", str(source),
       "--request", "request.json", "--output", "output", "--scratch-root", str(fixture)]
subprocess.run(cmd, check=True)
record = json.loads((project / "output" / "execution.json").read_bytes())
summary = json.loads((project / "output" / "summary.json").read_bytes())
assert record["baseline"]["exitCode"] == record["compilation"]["exitCode"] == 0, record
assert record["mutant"]["exitCode"] != 0 and summary["observation"] == "assertion-failure-observed", summary
assert not record["mutant"]["timedOut"] and record["tests"] == [test], record
assert record["toolVersions"] == {"compiler": compiler, "runtime": runtime, "runner": vstest}, record
assert digest(project / relative) == digest(source / relative) == inputs[relative], "Source was mutated outside the isolated workspace"
for path, expected in record["inputs"].items():
    assert digest(project / path) == expected, path
print(json.dumps(summary, indent=2))
