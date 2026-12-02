"""Produce real isolated xUnit MTP observations for reviewed mutation detection."""

import argparse
import hashlib
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path
from xml.etree import ElementTree


HERE = Path(__file__).resolve().parent
FIXTURE = HERE / "fixtures" / "reviewed-detection"
REFERENCES = HERE / "fixtures" / "reviewed-detection-references"
PROJECT = "Fixture.Tests/Fixture.Tests.csproj"
SINGLE_SOURCE = "Fixture.Tests/Sample.cs"
TARGET_PROJECT = "Fixture.Target/Fixture.Target.csproj"
PROBE_PATH = "probe/MutationModuleProbe.dll"
ASSEMBLY = "Fixture.Tests/bin/Release/net10.0/Fixture.Tests.dll"
METHOD = "DetectionProbe.DetectionTests.Given_Sample_When_ComputeRuns_Then_ResultIsOne"
ENVIRONMENT = {
    "DOTNET_CLI_TELEMETRY_OPTOUT": "1",
    "TESTINGPLATFORM_TELEMETRY_OPTOUT": "1",
    "NuGetAudit": "false",
}
REPLACEMENTS = {
    "assertion": "return 2;",
    "application-exception": "throw new FixtureApplicationException();",
    "nontermination": "while (true) { Thread.Sleep(20); }",
}
ENTRY = "fixture:compute-entered"
COMPLETION = "fixture:compute-completed"
ORIGINAL = "return 1;"
DEADLINE_MS = 15_000


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2) + "\n", encoding="utf-8")


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def selected_result(path):
    rows = ElementTree.parse(path).findall(".//{*}UnitTestResult")
    if len(rows) != 1 or rows[0].get("testName") != METHOD:
        raise ValueError(f"{path} lacks one selected xUnit case")
    row = rows[0]
    return {
        "outcome": row.get("outcome"),
        "message": row.findtext(".//{*}Message"),
        "stack": row.findtext(".//{*}StackTrace"),
    }


def fixture_snapshot(output, layout, probe, runner):
    files = sorted(path for path in FIXTURE.rglob("*") if path.is_file())
    inputs = {path.relative_to(FIXTURE).as_posix(): sha(path) for path in files}
    snapshot = output / "pristine-source"
    runner.copy_snapshot(FIXTURE, snapshot, inputs)
    if layout == "single":
        return snapshot, inputs, SINGLE_SOURCE

    project_directory = "Fixture.Bridge" if layout == "transitive" else "Fixture.Target"
    directories = ["Fixture.Target"] + (["Fixture.Bridge"] if layout == "transitive" else [])
    for directory in directories:
        shutil.copytree(REFERENCES / directory, snapshot / directory)
    source_path = "Fixture.Target/Sample.cs"
    (snapshot / SINGLE_SOURCE).replace(snapshot / source_path)
    project = snapshot / PROJECT
    content = project.read_text(encoding="utf-8")
    reference = f'<ProjectReference Include="../{project_directory}/{project_directory}.csproj" />'
    content = content.replace("  </ItemGroup>", f"    {reference}\n  </ItemGroup>")
    # Keep the host deterministic across scratch roots without mapping target source paths.
    content = content.replace(
        "  </PropertyGroup>",
        "    <PathMap>$(MSBuildProjectDirectory)=/_/Fixture.Tests</PathMap>\n  </PropertyGroup>",
    )
    project.write_text(content, encoding="utf-8")
    if layout == "transitive":
        test = snapshot / "Fixture.Tests/DetectionTests.cs"
        content = test.read_text(encoding="utf-8")
        test.write_text(content.replace("Sample.Compute()", "Bridge.Compute()"), encoding="utf-8")
    for root in (snapshot, output):
        destination = root / PROBE_PATH
        destination.parent.mkdir()
        shutil.copyfile(probe, destination)
    inputs = {
        path.relative_to(snapshot).as_posix(): sha(path)
        for path in sorted(snapshot.rglob("*")) if path.is_file()
    }
    return snapshot, inputs, source_path


def run_fixture(output, package_source, runner, layout, probe, bound_ms):
    snapshot, inputs, source_path = fixture_snapshot(output, layout, probe, runner)
    stages = {}

    def stage(label, arguments, workspace, timeout=120):
        run, seconds = runner.execute(arguments, workspace, output, output, label, timeout)
        stages[label] = run | {"elapsedMs": round(seconds * 1000)}
        return run, stages[label]["elapsedMs"]

    def successful_stage(label, arguments, workspace):
        result, _ = stage(label, arguments, workspace)
        if result["exitCode"] != 0 or result["timedOut"]:
            raise RuntimeError(f"{label} failed, see {output / result['logPath']}")
        return result

    build = [
        "dotnet", "build", PROJECT, "--configuration", "Release", "--disable-build-servers",
        "--source", str(package_source),
    ]
    workspaces = output.with_name(output.name + "-isolated")
    workspaces.mkdir()
    pristine = workspaces / "pristine"
    runner.copy_snapshot(snapshot, pristine, inputs)
    pristine_build = successful_stage("pristine-build", build, pristine)
    diagnostic = output / "discovery"
    successful_stage(
        "discovery",
        [
            "dotnet", ASSEMBLY, "--list-tests", "--diagnostic", "--diagnostic-verbosity", "Trace",
            "--results-directory", str(diagnostic),
        ],
        pristine,
    )
    trace, = diagnostic.glob("*.diag")
    uid, = re.findall(
        rf"Uid = TestNodeUid \{{ Value = ([a-f0-9]{{64}}) \}}, DisplayName = {re.escape(METHOD)},"
        r"[^\n]*DiscoveredTestNodeStateProperty",
        trace.read_text(encoding="utf-8"),
    )
    command = [
        "dotnet", "run", "--project", PROJECT, "--configuration", "Release", "--no-build",
        "--no-restore", "--", "--filter-uid", uid, "--pre-enumerate-theories", "on",
        "--report-xunit-trx", "--report-xunit-trx-filename", "literal.trx",
        "--results-directory", ".literal-mutation-results",
    ]

    conditions = output / "conditions.json"
    write_json(conditions, {
        "schemaVersion": 1,
        "environment": ENVIRONMENT,
        "sdk": subprocess.check_output(["dotnet", "--version"], text=True).strip(),
        "testProject": PROJECT,
        "test": METHOD,
        "caseId": uid,
        "configuration": "Release",
        "networkDependencies": [],
        "isolation": "Separate frozen build trees. One test case per process. No services or network traffic.",
    })
    source = (pristine / source_path).read_bytes()
    line = next(index for index, value in enumerate(source.decode("utf-8").splitlines(), 1) if ORIGINAL in value)
    column = source.decode("utf-8").splitlines()[line - 1].index(ORIGINAL) + 1
    candidates = {}
    for role, replacement in REPLACEMENTS.items():
        candidate = {
            "file": source_path,
            "sourceSha256": inputs[source_path],
            "location": {
                "start": {"line": line, "column": column},
                "end": {"line": line, "column": column + len(ORIGINAL)},
            },
            "original": ORIGINAL,
            "replacement": replacement,
            "mutator": "Literal fixture mutation",
        }
        workspace = workspaces / role
        runner.copy_snapshot(snapshot, workspace, inputs)
        changed = runner.mutate(source, candidate)
        mutant_path = output / f"{role}.source.txt"
        mutant_path.write_bytes(changed)
        (workspace / source_path).write_bytes(changed)
        candidates[role] = {
            "candidate": candidate,
            "source": mutant_path.name,
            "compilation": successful_stage(f"{role}-build", build, workspace),
        }

    budget = output / "deadline-plan.json"
    write_json(budget, {
        "boundMs": bound_ms,
        "rationale": "One local MTP case has no network or data work. The bound includes cold runner startup and was frozen before the paired executions.",
        "selection": uid,
        "command": command,
        "conditionsSha256": sha(conditions),
    })

    def run_case(label, workspace, observation_plan=None, role="pristine", expect_deadline=False):
        if observation_plan:
            observation_path = runner.observe_reviewed_case(
                observation_plan, workspace, output, output, label, role, workspace / ASSEMBLY,
            )
            attempt = json.loads(observation_path.read_bytes())
            outcome = {
                "command": attempt["command"], "exitCode": attempt["exitCode"],
                "logPath": attempt["logPath"], "timedOut": attempt["outcome"] == "deadline",
            }
            elapsed = attempt["elapsedMs"]
            stages[label] = outcome | {"elapsedMs": elapsed, "observationPath": observation_path.name}
        else:
            observation_path = None
            outcome, elapsed = stage(label, command, workspace, bound_ms / 1000)
        log = (output / outcome["logPath"]).read_text(encoding="utf-8", errors="replace")
        observed_pid, = re.findall(r"^fixture:application-pid=(\d+)$", log, re.M)
        if log.splitlines().count(ENTRY) != 1:
            raise AssertionError(f"{label} lacks unique application entry")
        if (outcome["timedOut"] != expect_deadline or
                not runner.application_process_stopped(int(observed_pid))):
            raise AssertionError(f"{label} violates expected deadline or process cleanup")
        assembly = (workspace / ASSEMBLY).as_posix()
        details = outcome | {
            "elapsedMs": elapsed, "assembly": assembly, "applicationPid": int(observed_pid),
            "applicationExited": True,
        }
        if observation_path:
            details["observationPath"] = observation_path.name
        trx = workspace / ".literal-mutation-results/literal.trx"
        if expect_deadline:
            if (outcome["exitCode"] == 0 or elapsed < bound_ms or
                    COMPLETION in log.splitlines() or trx.exists()):
                raise AssertionError(f"Unexpected terminal output from {label}")
        else:
            archived = output / f"{label}.trx"
            shutil.copyfile(trx, archived)
            details["trxPath"] = archived.name
            details["selectedResult"] = selected_result(archived)
            if outcome["exitCode"] != (0 if details["selectedResult"]["outcome"] == "Passed" else 2):
                raise AssertionError(f"Unexpected xUnit terminal exit from {label}")
        return details

    plans = {}
    reviewed = ("application-exception", "nontermination")
    if layout != "single":
        reviewed += ("assertion",)
    for kind in reviewed:
        candidate = candidates[kind]["candidate"]
        keys = ("file", "location", "mutator", "replacement", "original", "sourceSha256")
        canonical = json.dumps({key: candidate[key] for key in keys}, separators=(",", ":"), ensure_ascii=False)
        path = output / f"{kind}-observer-plan.json"
        mechanism = "assertion-failure" if kind == "assertion" else kind
        plan = {
            "schemaVersion": 1,
            "candidateIdentity": hashlib.sha256(canonical.encode()).hexdigest(),
            "mechanism": mechanism,
            "caseId": uid,
            "command": json.dumps(command, separators=(",", ":")),
            "conditionsPath": conditions.name,
            "applicationEntryRationale": "The selected fact calls Sample.Compute and its entry marker originates in that method.",
            "timeoutMs": bound_ms,
            "timeoutRationale": json.loads(budget.read_bytes())["rationale"],
            "entryMarker": ENTRY,
            "completionMarker": COMPLETION,
            "applicationPidPrefix": "fixture:application-pid=",
        }
        if kind == "application-exception":
            plan.update(
                exceptionType="DetectionProbe.FixtureApplicationException",
                applicationFrame="DetectionProbe.Sample.Compute",
            )
        elif kind == "nontermination":
            plan["progressEvidencePath"] = "progress.json"
            write_json(output / "progress.json", {
                "schemaVersion": 1,
                "candidateIdentity": plan["candidateIdentity"],
                "caseId": uid,
                "analysis": "The replacement is an unconditional loop with a finite sleep per iteration and no exit statement.",
            })
        if layout != "single":
            plan["productionModule"] = {
                "project": TARGET_PROJECT, "assemblyName": "Fixture.Target", "probePath": PROBE_PATH,
            }
        write_json(path, plan)
        plans[kind] = path.name
    baseline = run_case("pristine", pristine)
    reviewed_baselines = {
        kind: run_case(f"{kind}-pristine", pristine, path)
        for kind, path in plans.items()
    }
    if any(control["selectedResult"]["outcome"] != "Passed" or control["elapsedMs"] >= bound_ms
           for control in (baseline, *reviewed_baselines.values())):
        raise AssertionError("Pristine selection must complete within the predeclared bound")
    assertion = run_case("assertion", workspaces / "assertion", plans.get("assertion"), "mutant")
    if not assertion["selectedResult"]["message"].startswith("Assert.Equal() Failure"):
        raise AssertionError("Expected the selected arithmetic assertion to fail")
    exception = run_case("application-exception", workspaces / "application-exception",
                         plans["application-exception"], "mutant")
    if ("DetectionProbe.FixtureApplicationException" not in exception["selectedResult"]["message"] or
            "DetectionProbe.Sample.Compute()" not in exception["selectedResult"]["stack"]):
        raise AssertionError("Expected the selected result to carry the application exception and frame")
    deadlines = [
        run_case(f"nontermination-{number}", workspaces / "nontermination",
                 plans["nontermination"], "mutant", expect_deadline=True)
        for number in (1, 2)
    ]
    summary = {
        "schemaVersion": 1, "layout": layout, "inputs": inputs, "candidateVariants": candidates, "test": METHOD,
        "testProject": PROJECT, "caseId": uid, "pristineBuild": pristine_build, "baseline": baseline,
        "reviewedBaselines": reviewed_baselines, "observerPlans": plans,
        "assertion": assertion, "exception": exception, "deadlineAttempts": deadlines,
        "deadlinePlan": budget.name, "conditions": conditions.name, "stages": stages,
        "outputs": {
            path.relative_to(output).as_posix(): sha(path)
            for path in output.rglob("*") if path.is_file() and workspaces not in path.parents
        },
    }
    write_json(output / "summary.json", summary)


def reject_stale_runtime_copy(output, fixture, runner):
    """Run the actual observer against a stale DLL in a fresh toy test-output copy."""
    fixture = fixture.resolve(strict=True)
    summary = json.loads((fixture / "summary.json").read_bytes())
    if summary["layout"] not in {"direct", "transitive"}:
        raise ValueError("A stale-copy check requires a separate target fixture")
    plan_path = summary["observerPlans"]["assertion"]
    plan = json.loads((fixture / plan_path).read_bytes())
    module = plan["productionModule"]
    for path in (plan_path, plan["conditionsPath"], module["probePath"]):
        source = fixture / path
        if sha(source) != summary["outputs"][path]:
            raise ValueError(f"Stale fixture input: {path}")
        destination = output / path
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, destination)
    source_workspaces = fixture.with_name(fixture.name + "-isolated")
    workspace = output.with_name(output.name + "-isolated")
    shutil.copytree(source_workspaces / "assertion", workspace)
    observed_variant = json.loads((fixture / summary["assertion"]["observationPath"]).read_bytes())
    built_relative = Path(observed_variant["productionModule"]["builtAssembly"]).relative_to(source_workspaces / "assertion")
    built = workspace / built_relative
    assembly = workspace / ASSEMBLY
    copy_relative = Path(ASSEMBLY).parent / built.name
    selected_copy = workspace / copy_relative
    built_hash = sha(built)
    if built_hash != observed_variant["productionModule"]["sha256"] or sha(selected_copy) != built_hash:
        raise ValueError("Expected the frozen mutant module and its matching original output copy")
    shutil.copyfile(source_workspaces / "pristine" / copy_relative, selected_copy)
    stale_hash = sha(selected_copy)
    if stale_hash == built_hash or sha(built) != built_hash:
        raise AssertionError("Only the selected test-output copy may change")
    started = time.monotonic()
    try:
        runner.observe_reviewed_case(plan_path, workspace, output, output, "stale-module-copy", "mutant", assembly)
    except RuntimeError as failure:
        if str(failure) != "Loaded production module does not match the reviewed build output":
            raise
        log_path = output / "stale-module-copy.log"
        log = log_path.read_text(encoding="utf-8")
        observed_pid, = re.findall(r"^fixture:application-pid=(\d+)$", log, re.M)
        events = [json.loads(line.removeprefix("MUTATION-MODULE "))
                  for line in log.splitlines() if line.startswith("MUTATION-MODULE ")]
        event, = events
        if (event["pid"] != int(observed_pid) or event["sha256"] != stale_hash
                or not runner.application_process_stopped(int(observed_pid))
                or "Test run summary: Passed!" not in log
                or (output / "stale-module-copy-observation.json").exists()):
            raise AssertionError("Expected a completed run with stale bytes and no admissible observer record")
        write_json(output / "summary.json", {
            "schemaVersion": 1,
            "result": "rejected",
            "boundMs": plan["timeoutMs"],
            "elapsedMs": round((time.monotonic() - started) * 1000),
            "mutantBuiltSha256": built_hash,
            "loadedCopySha256": stale_hash,
            "applicationExited": True,
            "logPath": log_path.name,
            "logSha256": sha(log_path),
            "diagnostic": str(failure),
        })
    else:
        raise AssertionError("A stale runtime copy should have been rejected")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--package-source", type=Path, default=Path.home() / ".nuget" / "packages")
    parser.add_argument("--layout", choices=("single", "direct", "transitive"), default="single")
    parser.add_argument("--probe", type=Path, help="Prebuilt MutationModuleProbe.dll for reference layouts")
    parser.add_argument("--bound-ms", type=int, default=DEADLINE_MS)
    parser.add_argument("--stale-copy-from", type=Path, help="Reject a stale DLL in a copy of a completed reference fixture")
    options = parser.parse_args()
    if (options.layout != "single") != (options.probe is not None):
        parser.error("--probe is required for direct and transitive layouts only")
    if options.bound_ms < 1:
        parser.error("--bound-ms must be positive")
    output = options.output.resolve()
    output.mkdir(parents=True)
    os.environ.update(ENVIRONMENT)
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("literal_runner", HERE.parent / "scripts" / "Invoke-LiteralMutation.py")
    runner = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(runner)
    if options.stale_copy_from:
        reject_stale_runtime_copy(output, options.stale_copy_from, runner)
        print("Actual isolated MTP observer rejected a stale runtime copy after the toy process exited.")
    else:
        run_fixture(output, options.package_source.resolve(strict=True), runner,
                    options.layout, options.probe, options.bound_ms)
        print("Actual isolated MTP fixture passed assertion, application exception, two deadline observations and process cleanup checks.")


if __name__ == "__main__":
    main()
