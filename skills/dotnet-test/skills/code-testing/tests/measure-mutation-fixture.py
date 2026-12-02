"""Compare the same Counter tests and mutants across Stryker 5.2.0 modes."""

import argparse
import hashlib
import json
import os
import platform
import shutil
import subprocess
import time
from collections import Counter
from pathlib import Path
from xml.etree import ElementTree


def run(command, project, log, environment):
    start = time.monotonic()
    with log.open("wb") as stream:
        completed = subprocess.run(command, cwd=project, env=environment, stdout=stream, stderr=subprocess.STDOUT, check=False)
    return {
        "command": command,
        "log": log.name,
        "elapsedSeconds": round(time.monotonic() - start, 3),
        "exitCode": completed.returncode,
    }


def read_mutants(output):
    report_path = output / "reports" / "mutation-report.json"
    if not report_path.is_file():
        return {}
    report = json.loads(report_path.read_bytes())
    production_root = report["projectRoot"].replace("\\", "/").rstrip("/") + "/"
    mutants = {}
    for absolute_path, source in report["files"].items():
        relative_path = absolute_path.replace("\\", "/").removeprefix(production_root)
        for mutant in source["mutants"]:
            identity = json.dumps([
                relative_path,
                mutant["mutatorName"],
                mutant["replacement"],
                mutant["location"],
            ], sort_keys=True)
            if identity in mutants:
                raise ValueError(f"Duplicate candidate identity: {identity}")
            mutants[identity] = mutant["status"]
    return mutants


def write_json(path, value):
    path.write_bytes((json.dumps(value, indent=2) + "\n").encode())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stryker", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--package-source", type=Path)
    options = parser.parse_args()
    tool = options.stryker.resolve(strict=True)
    output = options.output.resolve()
    output.mkdir(parents=True)
    fixture = Path(__file__).resolve().parents[1] / "examples"
    for folder in ("Counter", "ObligationExamples"):
        shutil.copytree(fixture / folder, output / folder, ignore=shutil.ignore_patterns("bin", "obj"))
    project = output / "ObligationExamples"
    inputs = {
        file.relative_to(output).as_posix(): hashlib.sha256(file.read_bytes()).hexdigest()
        for file in sorted(output.rglob("*")) if file.is_file()
    }
    environment = os.environ | {
        "UseMicrosoftTestingPlatformRunner": "true",
        "NuGetAudit": "false",
        "MSBUILDDISABLENODEREUSE": "1",
    }
    summary = {
        "schemaVersion": 1,
        "platform": platform.platform(),
        "sdk": subprocess.check_output(["dotnet", "--version"], cwd=project, text=True).strip(),
        "expectedStryker": "5.2.0",
        "fixtureInputs": inputs,
        "measurements": [],
    }
    measurements = summary["measurements"]
    restore = ["dotnet", "restore"]
    if options.package_source is not None:
        package_source = options.package_source.resolve(strict=True)
        config = ElementTree.Element("configuration")
        sources = ElementTree.SubElement(config, "packageSources")
        ElementTree.SubElement(sources, "clear")
        ElementTree.SubElement(sources, "add", key="benchmark-source", value=str(package_source))
        ElementTree.ElementTree(config).write(output / "NuGet.Config", encoding="utf-8")
    measurements.append(run(restore, project, output / "restore.log", environment))
    if measurements[-1]["exitCode"] != 0:
        write_json(output / "benchmark.json", summary)
        return 1
    tests = ["dotnet", "test", "--no-restore", "--disable-build-servers", "--logger", "console;verbosity=detailed"]
    for label, selection in (("normal", []), ("property", ["--no-build", "--filter", "Obligation=OBL-PROP-01"])):
        measurements.append(run(tests + selection, project, output / f"{label}.log", environment) | {"label": label})
    if any(row["exitCode"] != 0 for row in measurements):
        write_json(output / "benchmark.json", summary)
        return 1

    baseline = {}
    for mode, parallelism in (("off", 1), ("off", 2), ("perTest", 1), ("perTest", 2)):
        label = f"{mode}-{parallelism}"
        configuration = project / f"{label}.json"
        write_json(configuration, {"stryker-config": {
            "project": "Counter.csproj",
            "reporters": ["json", "cleartext"],
            "concurrency": parallelism,
            "coverage-analysis": mode,
            "test-runner": "mtp",
        }})
        arguments = [
            str(tool), "--config-file", str(configuration), "--output", str(output / label),
            "--skip-version-check", "--break-on-initial-test-failure",
        ]
        result = run(arguments, project, output / f"{label}.log", environment)
        mutants = read_mutants(output / label)
        version = "Version: 5.2.0" in (output / result["log"]).read_text(encoding="utf-8", errors="replace")
        sentinel = [status for identity, status in mutants.items() if json.loads(identity)[2] == "amount < 0"]
        if label == "off-1":
            baseline = mutants
        measurements.append(result | {
            "label": label,
            "observedExpectedVersion": version,
            "statuses": dict(Counter(mutants.values())),
            "sentinelStatuses": sentinel,
            "matchesBaselineCandidatesAndOutcomes": bool(baseline) and baseline == mutants,
        })
        write_json(output / "benchmark.json", summary)
    reliable = all(row["exitCode"] == 0 and row["observedExpectedVersion"] and
                   row["sentinelStatuses"] == ["Killed"] and row["matchesBaselineCandidatesAndOutcomes"]
                   for row in measurements if "sentinelStatuses" in row)
    return 0 if reliable else 1


if __name__ == "__main__":
    raise SystemExit(main())
