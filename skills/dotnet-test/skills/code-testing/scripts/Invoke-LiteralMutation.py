"""Run one reviewed literal mutation against an exact, isolated VSTest snapshot."""

import argparse
import hashlib
import json
import os
import re
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
import uuid
from pathlib import Path
from xml.etree import ElementTree


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"Duplicate JSON key: {key}")
        result[key] = value
    return result


def read_json(path):
    return json.loads(path.read_bytes(), object_pairs_hook=unique_object)


def write_json(path, value):
    path.write_bytes((json.dumps(value, indent=2) + "\n").encode())


def artifact(root, name, *, missing_leaf=False):
    if not isinstance(name, str) or re.search(r'[\\:\x00-\x1f]', name):
        raise ValueError(f"Expected a canonical artifact path: {name}")
    segments = name.split("/")
    if any(not part or part in {".", ".."} or part.endswith((".", " ")) for part in segments):
        raise ValueError(f"Expected a canonical artifact path: {name}")
    path = root
    for index, part in enumerate(segments):
        with os.scandir(path) as entries:
            entry = next((entry for entry in entries if entry.name == part), None)
            if entry is None:
                if missing_leaf and index == len(segments) - 1 and not (path / part).exists():
                    return path / part
                raise ValueError(f"Missing artifact or noncanonical casing: {name}")
            info = entry.stat(follow_symlinks=False)
        if stat.S_ISLNK(info.st_mode) or getattr(info, "st_file_attributes", 0) & 0x400:
            raise ValueError(f"Artifact uses a filesystem alias: {name}")
        path /= part
    return path


def verify_inputs(root, inputs):
    if not isinstance(inputs, dict) or not inputs:
        raise ValueError("Exact input hashes are mandatory")
    identities = set()
    for name, expected in inputs.items():
        path = artifact(root, name)
        info = path.stat()
        if not stat.S_ISREG(info.st_mode):
            raise ValueError(f"Artifact is not a regular file: {name}")
        physical_id = info.st_dev, info.st_ino
        if physical_id in identities:
            raise ValueError(f"Duplicate physical artifact identity: {name}")
        identities.add(physical_id)
        if not isinstance(expected, str) or not re.fullmatch(r"[a-f0-9]{64}", expected) or digest(path) != expected:
            raise ValueError(f"Stale input: {name}")


def mutate(original, candidate):
    encoding = "utf-8-sig" if original.startswith(b"\xef\xbb\xbf") else "utf-8"
    source = original.decode(encoding)
    lines = source.splitlines(keepends=True)
    offsets = []
    for edge in ("start", "end"):
        point = candidate["location"][edge]
        line, column = point["line"], point["column"]
        if type(line) is not int or type(column) is not int or not 1 <= line <= len(lines) or column < 1:
            raise ValueError(f"Invalid candidate {edge} coordinate")
        line_width = len(lines[line - 1].rstrip("\r\n").encode("utf-16-le")) // 2
        if column > line_width + 1:
            raise ValueError(f"Candidate {edge} column falls outside source line")
        offsets.append(len("".join(lines[:line - 1]).encode("utf-16-le")) + (column - 1) * 2)
    start, end = offsets
    data = source.encode("utf-16-le")
    if end <= start or data[start:end].decode("utf-16-le") != candidate["original"]:
        raise ValueError("Candidate span does not match the reviewed original source fragment")
    changed = (data[:start] + candidate["replacement"].encode("utf-16-le") + data[end:]).decode("utf-16-le")
    mutated = changed.encode(encoding)
    if mutated == original:
        raise ValueError("Candidate produces no source change")
    return mutated


def validate_command(command):
    if not isinstance(command, list) or not command or any(
        not isinstance(arg, str) or not arg or "\x00" in arg for arg in command
    ):
        raise ValueError("A trusted command must be a nonempty argument array")
    return command


def stop_process_tree(process, diagnostics=None):
    if os.name == "nt":
        stopped = subprocess.run(
            [str(Path(os.environ["SystemRoot"]) / "System32" / "taskkill.exe"), "/PID", str(process.pid), "/T", "/F"],
            stdout=diagnostics if diagnostics is not None else subprocess.DEVNULL,
            stderr=subprocess.STDOUT if diagnostics is not None else subprocess.DEVNULL,
            timeout=10, check=False,
        )
        if stopped.returncode and process.poll() is None:
            process.kill()
        return stopped.returncode == 0
    else:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        return True


def execute(command, cwd, evidence_root, project, label, timeout, *, verify_cleanup=False, environment=None):
    log = evidence_root / f"{label}.log"
    start = time.monotonic()
    timed_out = False
    with log.open("xb") as stream:
        process = subprocess.Popen(
            validate_command(command), cwd=cwd, stdin=subprocess.DEVNULL, stdout=stream, stderr=subprocess.STDOUT,
            start_new_session=os.name != "nt", env=environment,
        )
        try:
            code = process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            timed_out = True
            stopped = stop_process_tree(process, diagnostics=stream if verify_cleanup else None)
            code = process.wait(timeout=10)
            if verify_cleanup and not stopped:
                stream.write(b"Mutation supervisor could not confirm process-tree termination.\n")
                raise RuntimeError("The supervisor could not confirm process-tree termination")
        except BaseException:
            stop_process_tree(process)
            process.wait(timeout=10)
            raise
    record = {
        "command": json.dumps(command, separators=(",", ":"), ensure_ascii=False),
        "exitCode": code,
        "logPath": log.relative_to(project).as_posix(),
        "timedOut": timed_out,
    }
    return record, time.monotonic() - start


def application_process_stopped(pid):
    if os.name == "nt":
        import ctypes
        from ctypes import wintypes

        kernel = ctypes.WinDLL("kernel32", use_last_error=True)
        kernel.OpenProcess.argtypes = (wintypes.DWORD, wintypes.BOOL, wintypes.DWORD)
        kernel.OpenProcess.restype = wintypes.HANDLE
        kernel.WaitForSingleObject.argtypes = (wintypes.HANDLE, wintypes.DWORD)
        kernel.WaitForSingleObject.restype = wintypes.DWORD
        kernel.CloseHandle.argtypes = (wintypes.HANDLE,)
        handle = kernel.OpenProcess(0x00100000, False, pid)  # SYNCHRONIZE
        if not handle:
            return ctypes.get_last_error() == 87  # Process ID no longer exists.
        try:
            return kernel.WaitForSingleObject(handle, 0) == 0
        finally:
            kernel.CloseHandle(handle)
    if Path("/proc").exists():
        try:
            return Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[0] in {"Z", "X"}
        except FileNotFoundError:
            return True
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return True
    return False


def prepare_module_probe(module, project, cwd, configuration, test_assembly):
    production_project = artifact(cwd, module["project"])
    name = module["assemblyName"]
    if production_project.suffix != ".csproj" or not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]*", name):
        raise ValueError("Invalid production module identity")
    outputs = list((production_project.parent / "bin" / configuration).glob(f"*/{name}.dll"))
    if len(outputs) != 1:
        raise ValueError("Reviewed production project must have one conventional build output")
    built = artifact(cwd, outputs[0].relative_to(cwd).as_posix())
    symbols = artifact(cwd, built.with_suffix(".pdb").relative_to(cwd).as_posix())
    expected_copy = artifact(cwd, (test_assembly.parent / built.name).relative_to(cwd).as_posix())
    hook = artifact(project, module["probePath"])
    companion = (Path(__file__).resolve().parent / "MutationModuleProbe/bin/Release/net10.0/MutationModuleProbe.dll")
    if not companion.is_file() or digest(hook) != digest(companion):
        raise ValueError("The frozen startup hook must match the installed provenance probe")
    if any(key in os.environ for key in ("DOTNET_STARTUP_HOOKS", "CODEX_MUTATION_MODULE",
                                         "CODEX_MUTATION_TEST_ASSEMBLY")):
        raise ValueError("An ambient startup hook or mutation probe configuration is present")
    if os.pathsep in str(hook) or hook.suffix != ".dll":
        raise ValueError("Expected one canonical startup hook DLL")
    environment = dict(os.environ, DOTNET_STARTUP_HOOKS=str(hook), CODEX_MUTATION_MODULE=name,
                       CODEX_MUTATION_TEST_ASSEMBLY=str(test_assembly))
    pins = {path: digest(path) for path in (built, symbols, expected_copy, hook)}
    return environment, built, symbols, expected_copy, pins


def capture_module_probe(log, pid, module, built, symbols, expected_copy, pins, evidence_root, project, label, entry):
    events = []
    boundary = None
    for index, line in enumerate(log.splitlines()):
        if line == f"MUTATION-MODULE-ERROR {pid}":
            raise RuntimeError("The startup hook could not attest to the selected production module")
        if line.startswith("MUTATION-MODULE "):
            event = json.loads(line.removeprefix("MUTATION-MODULE "), object_pairs_hook=unique_object)
            if event["pid"] == pid:
                events.append((index, event))
        if line == entry and boundary is None:
            boundary = index
    if len(events) != 1 or boundary is None or events[0][0] >= boundary:
        raise RuntimeError("Expected one production module load before application entry in the selected process")
    event = events[0][1]
    loaded = Path(event["path"])
    if (event["assemblyName"] != module["assemblyName"] or loaded not in {built, expected_copy}
            or event["sha256"] != pins[built] or not re.fullmatch(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}", event["mvid"])):
        raise RuntimeError("Loaded production module does not match the reviewed build output")
    for path, digest_before in pins.items():
        if digest(path) != digest_before:
            raise RuntimeError("A production module or probe input changed during observation")
    dll_path = evidence_root / f"{label}-production.dll"
    pdb_path = evidence_root / f"{label}-production.pdb"
    for source, target in ((built, dll_path), (symbols, pdb_path)):
        with target.open("xb") as archive:
            archive.write(source.read_bytes())
        if digest(target) != pins[source]:
            raise RuntimeError("The archived production artifact differs from the observed build")
    return {
        "builtAssembly": built.as_posix(),
        "loadedPath": loaded.as_posix(),
        "assemblyEvidencePath": dll_path.relative_to(project).as_posix(),
        "pdbEvidencePath": pdb_path.relative_to(project).as_posix(),
        "sha256": event["sha256"],
        "mvid": event["mvid"],
    }


def observe_reviewed_case(plan_path, cwd, evidence_root, project, label, role, assembly):
    """Capture a bounded observation in a caller-prepared isolated MTP build root."""
    project = project.resolve(strict=True)
    cwd = cwd.resolve(strict=True)
    evidence_root = evidence_root.resolve(strict=True)
    if not evidence_root.is_relative_to(project) or cwd.is_relative_to(project) or project.is_relative_to(cwd):
        raise ValueError("The prepared execution root must be isolated from the evidence project")
    if role not in {"pristine", "mutant"} or not re.fullmatch(r"[a-z0-9][a-z0-9-]*", label):
        raise ValueError("Invalid reviewed execution role or observation label")
    plan = read_json(artifact(project, plan_path))
    conditions_path = artifact(project, plan["conditionsPath"])
    conditions_raw = conditions_path.read_bytes()
    conditions = json.loads(conditions_raw, object_pairs_hook=unique_object)
    if conditions["schemaVersion"] != 1 or not isinstance(conditions["environment"], dict):
        raise ValueError("Expected reviewed execution conditions with explicit environment pins")
    if any(not isinstance(value, str) or os.environ.get(key) != value
           for key, value in conditions["environment"].items()):
        raise ValueError("Observed environment differs from the precommitted conditions")
    command = validate_command(json.loads(plan["command"]))
    bound_ms = plan["timeoutMs"]
    if type(bound_ms) is not int or not 1 <= bound_ms <= 3_600_000 or not plan["timeoutRationale"].strip():
        raise ValueError("Expected a bounded, precommitted deployment-independent deadline")
    if len(command) != 18 or command[:3] != ["dotnet", "run", "--project"]:
        raise ValueError("Expected the pinned, single-case MTP dotnet invocation")
    project_file, configuration = command[3], command[5]
    case_id = plan["caseId"]
    expected = [
        "dotnet", "run", "--project", project_file, "--configuration", configuration, "--no-build",
        "--no-restore", "--", "--filter-uid", case_id, "--pre-enumerate-theories", "on",
        "--report-xunit-trx", "--report-xunit-trx-filename", "literal.trx",
        "--results-directory", ".literal-mutation-results",
    ]
    if command != expected or not re.fullmatch(r"[a-f0-9]{64}", case_id):
        raise ValueError("MTP invocation differs from the selected case")
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._-]*", configuration):
        raise ValueError("Invalid selected MTP build configuration")
    test_project = artifact(cwd, project_file)
    if test_project.suffix != ".csproj" or not test_project.is_file():
        raise ValueError("The selected MTP test project must exist in the isolated build root")
    assembly = assembly.resolve(strict=True)
    build_directory = test_project.parent / "bin" / configuration
    assembly_name = test_project.with_suffix(".dll").name
    outputs = [candidate for candidate in build_directory.glob(f"*/{assembly_name}") if candidate.is_file()]
    if len(outputs) != 1 or artifact(cwd, outputs[0].relative_to(cwd).as_posix()) != assembly:
        raise ValueError("Reviewed assembly must be the sole selected project and configuration build output")
    assembly_sha = digest(assembly)
    module = plan.get("productionModule")
    if module:
        environment, built, symbols, expected_copy, pins = prepare_module_probe(module, project, cwd, configuration, assembly)
    else:
        environment = None
    observed, seconds = execute(command, cwd, evidence_root, project, label, bound_ms / 1000,
                                verify_cleanup=True, environment=environment)
    log = (project / observed["logPath"]).read_text(encoding="utf-8", errors="replace")
    observed_pids = re.findall(r"^" + re.escape(plan["applicationPidPrefix"]) + r"([1-9][0-9]*)$", log, re.M)
    if len(observed_pids) != 1:
        with (project / observed["logPath"]).open("a", encoding="utf-8") as diagnostics:
            diagnostics.write("\nMutation supervisor found no unique application process identity.\n")
        raise RuntimeError("The supervisor did not capture one application process identity")
    application_pid = int(observed_pids[0])
    cleanup_deadline = time.monotonic() + 2
    while not application_process_stopped(application_pid):
        if time.monotonic() >= cleanup_deadline:
            with (project / observed["logPath"]).open("a", encoding="utf-8") as diagnostics:
                diagnostics.write("\nMutation supervisor could not confirm observed application process exit.\n")
            raise RuntimeError("The observed application process did not terminate")
        time.sleep(0.01)
    assembly_bytes = assembly.read_bytes()
    if hashlib.sha256(assembly_bytes).hexdigest() != assembly_sha:
        raise RuntimeError("The isolated test assembly changed during the observation")
    assembly_evidence = evidence_root / f"{label}-assembly.dll"
    with assembly_evidence.open("xb") as output:
        output.write(assembly_bytes)
    attempt = {
        "schemaVersion": 1,
        "attemptId": uuid.uuid4().hex,
        "candidateIdentity": plan["candidateIdentity"],
        "caseId": plan["caseId"],
        "command": observed["command"],
        "conditionsSha256": hashlib.sha256(conditions_raw).hexdigest(),
        "role": role,
        "outcome": "deadline" if observed["timedOut"] else "completed",
        "elapsedMs": int(seconds * 1000),
        "boundMs": bound_ms,
        "logPath": observed["logPath"],
        "exitCode": observed["exitCode"],
        "cleanup": "complete",
        "assembly": assembly.as_posix(),
        "applicationPid": application_pid,
        "applicationExited": True,
        "assemblyEvidencePath": assembly_evidence.relative_to(project).as_posix(),
        "assemblySha256": assembly_sha,
    }
    if module:
        attempt["productionModule"] = capture_module_probe(
            log, application_pid, module, built, symbols, expected_copy, pins, evidence_root, project,
            label, plan["entryMarker"],
        )
    attempt_path = evidence_root / f"{label}-observation.json"
    with attempt_path.open("x", encoding="utf-8") as output:
        json.dump(attempt, output, indent=2)
        output.write("\n")
    return attempt_path


def copy_snapshot(snapshot, target, manifest):
    target.mkdir()
    for name in sorted(manifest):
        src = artifact(snapshot, name)
        dst = target / name
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(src, dst, follow_symlinks=False)
    verify_inputs(target, manifest)


def capture_trx(workspace, report, evidence, project, label, stage, expected):
    source = artifact(workspace, report)
    if not source.is_file():
        raise ValueError("VSTest report is not a regular file")
    target = evidence / f"{label}.trx"
    shutil.copyfile(source, target, follow_symlinks=False)
    stage["trxPath"] = target.relative_to(project).as_posix()
    xml = ElementTree.fromstring(target.read_bytes())
    methods = {}
    for definition in xml.findall(".//{*}UnitTest"):
        method = definition.find("{*}TestMethod")
        if method is not None:
            adapter = method.get("adapterTypeName", "").lower()
            if "xunit" not in adapter:
                raise ValueError("Literal execution supports the xUnit VSTest adapter")
            methods[definition.attrib["id"]] = f"{method.attrib['className']}.{method.attrib['name']}"
    cases = {}
    for result in xml.findall(".//{*}UnitTestResult"):
        name = methods[result.attrib["testId"]]
        outcome = result.attrib["outcome"]
        if name in cases or outcome not in {"Passed", "Failed"}:
            raise ValueError(f"Expected one completed outcome for {name}")
        cases[name] = (outcome, result.findtext(".//{*}ErrorInfo/{*}Message") or "",
                       result.findtext(".//{*}ErrorInfo/{*}StackTrace") or "")
    counters = xml.find(".//{*}Counters")
    if counters is None or any(int(counters.get(key, "0")) for key in ("error", "timeout", "aborted", "notExecuted")):
        raise ValueError("The VSTest host did not complete successfully")
    if (int(counters.get("total", "-1")) != len(cases) or
        int(counters.get("passed", "-1")) != sum(case[0] == "Passed" for case in cases.values()) or
        int(counters.get("failed", "-1")) != sum(case[0] == "Failed" for case in cases.values()) or
        set(cases) != set(expected)):
        raise ValueError("VSTest did not execute exactly the reviewed test set")
    return cases


def is_assertion_from_test(message, stack, tests):
    return bool(re.search(r"(?m)^(?:Xunit\.Sdk\.|Assert\.)", message)) and any(
        f"{test}(" in stack for test in tests
    )


def run(project, snapshot, scratch_root, request_path, output_path):
    project, snapshot, scratch_root = (path.resolve(strict=True) for path in (project, snapshot, scratch_root))
    if project.is_relative_to(snapshot) or snapshot.is_relative_to(project) or any(
        scratch_root.is_relative_to(root) for root in (project, snapshot)
    ):
        raise ValueError("Project, snapshot and scratch execution must be isolated")
    request_file = artifact(project, request_path)
    request = read_json(request_file)
    required = {
        "schemaVersion", "producer", "candidate", "inputs", "snapshotManifest", "tests",
        "toolProbes", "buildCommand", "testCommand", "testReport", "timeoutSeconds",
    }
    if set(request) != required or request["schemaVersion"] != 1:
        raise ValueError("Expected a complete schema-v1 literal execution request")
    if set(request["toolProbes"]) != {"compiler", "runtime", "runner"}:
        raise ValueError("A probe is required for each compiler, runtime and runner")
    inputs = dict(request["inputs"])
    verify_inputs(project, inputs)
    manifest_path = request["snapshotManifest"]
    manifest_hash = inputs.get(manifest_path)
    if not manifest_hash or digest(artifact(snapshot, ".verification-snapshot.json")) != manifest_hash:
        raise ValueError("Snapshot manifest differs from the frozen request")
    snapshot_data = read_json(artifact(project, manifest_path))
    manifest = snapshot_data["inputs"]
    if snapshot_data["schemaVersion"] != 1 or any(inputs.get(name) != sha for name, sha in manifest.items()):
        raise ValueError("The request must pin every source snapshot artifact")
    if "coverage-policy.yaml" not in manifest:
        raise ValueError("The approved policy must be present in the source snapshot")
    verify_inputs(snapshot, manifest)
    candidate = request["candidate"]
    path = candidate["file"]
    if path not in manifest or candidate["sourceSha256"] != manifest[path]:
        raise ValueError("Candidate source pin differs from the snapshot")
    original = artifact(snapshot, path).read_bytes()
    if hashlib.sha256(original).hexdigest() != manifest[path]:
        raise ValueError("Candidate source changed after validation")
    mutated = mutate(original, candidate)
    expected = request["tests"]
    if not isinstance(expected, list) or not expected or any(
        not isinstance(name, str) or not name.strip() for name in expected
    ) or len(expected) != len(set(expected)):
        raise ValueError("Expected distinct fully qualified test names")
    if not request["producer"].strip():
        raise ValueError("Supplemental evidence requires a producer")
    timeout = request["timeoutSeconds"]
    if type(timeout) is not int or not 1 <= timeout <= 3600:
        raise ValueError("Specify a bounded per-command timeout in seconds")
    build_command = validate_command(request["buildCommand"])
    test_command = validate_command(request["testCommand"])
    if build_command == test_command or "--no-build" not in test_command or "--no-restore" not in test_command:
        raise ValueError("The VSTest command must execute the separately built snapshot without restore or build")
    report = request["testReport"]
    if report in manifest:
        raise ValueError("The VSTest report path belongs to the source snapshot")
    inputs[request_path] = digest(request_file)
    output = artifact(project, output_path, missing_leaf=True)
    output.mkdir()
    scratch = scratch_root / ("literal-mutation-" + uuid.uuid4().hex)
    scratch.mkdir()
    stages = {}
    durations = {}
    observation = "unresolved"

    def stage(command, workspace, label):
        result, duration = execute(command, workspace, output, project, label, timeout)
        stages[label] = result
        durations[label] = round(duration, 3)
        return result

    try:
        pristine, literal = (scratch / label for label in ("pristine", "literal"))
        copy_snapshot(snapshot, pristine, manifest)
        copy_snapshot(snapshot, literal, manifest)
        tools = {}
        for role in ("compiler", "runtime", "runner"):
            probe = request["toolProbes"][role]
            version = probe["version"]
            if not isinstance(version, str) or not re.fullmatch(r"\d+(?:\.\d+)+(?:[-+][\w.+-]+)?", version):
                raise ValueError(f"Expected a numeric version with optional version suffix: {role}")
            result = stage(probe["command"], pristine, f"{role}-version")
            output_text = (project / result["logPath"]).read_text(encoding="utf-8", errors="replace")
            if result["exitCode"] != 0 or result["timedOut"] or not re.search(
                rf"(?<![\w.+-]){re.escape(version)}(?![\w.+-])", output_text
            ):
                raise ValueError(f"Tool version differs from the frozen request: {role}")
            tools[role] = version

        control_build = stage(build_command, pristine, "baseline-build")
        if control_build["exitCode"] != 0 or control_build["timedOut"]:
            raise ValueError("The pristine snapshot did not build successfully")
        baseline = stage(test_command, pristine, "baseline")
        if baseline["exitCode"] != 0 or baseline["timedOut"]:
            raise ValueError("The pristine test command did not complete successfully")
        control = capture_trx(pristine, report, output, project, "baseline", baseline, expected)
        if any(outcome != "Passed" for outcome, _, _ in control.values()):
            raise ValueError("The pristine snapshot did not pass the reviewed tests")
        verify_inputs(pristine, manifest)

        literal_path = artifact(literal, path)
        literal_path.write_bytes(mutated)
        mutated_hash = digest(literal_path)
        literal_inputs = manifest | {path: mutated_hash}
        compilation = stage(build_command, literal, "compilation")
        record = {
            "schemaVersion": 1, "producer": request["producer"], "candidate": candidate,
            "inputs": inputs, "toolVersions": tools, "mutatedSourceSha256": mutated_hash,
            "tests": expected, "compilation": compilation, "baseline": baseline,
        }
        if not compilation["timedOut"] and compilation["exitCode"] == 0:
            verify_inputs(literal, literal_inputs)
            mutant = stage(test_command, literal, "mutant")
            try:
                cases = capture_trx(literal, report, output, project, "mutant", mutant, expected)
                record["mutant"] = mutant
                if not mutant["timedOut"]:
                    failed = [(message, stack) for outcome, message, stack in cases.values() if outcome == "Failed"]
                    if mutant["exitCode"] != 0 and failed and all(
                        is_assertion_from_test(message, stack, expected) for message, stack in failed
                    ):
                        observation = "assertion-failure-observed"
                    elif mutant["exitCode"] == 0 and not failed:
                        observation = "survivor-observed"
            except (ValueError, OSError, KeyError, ElementTree.ParseError):
                if mutant.get("trxPath"):
                    record["mutant"] = mutant
        elif not compilation["timedOut"]:
            observation = "compile-failure-observed"
        verify_inputs(literal, literal_inputs)
        verify_inputs(snapshot, manifest)
        verify_inputs(project, inputs)
        for execution in stages.values():
            for kind in ("logPath", "trxPath"):
                if kind in execution:
                    relative = execution[kind]
                    inputs[relative] = digest(artifact(project, relative))
        write_json(output / "execution.json", record)
    finally:
        if scratch.resolve(strict=True).parent != scratch_root or not re.fullmatch(r"literal-mutation-[a-f0-9]{32}", scratch.name):
            raise RuntimeError(f"Refusing cleanup of unexpected scratch directory: {scratch}")
        shutil.rmtree(scratch)
        write_json(output / "summary.json", {"observation": observation, "elapsedSeconds": durations, "stages": stages})
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--snapshot-root", required=True, type=Path)
    parser.add_argument("--request", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--scratch-root", type=Path, default=Path(tempfile.gettempdir()))
    args = parser.parse_args()
    try:
        return run(args.project_root, args.snapshot_root, args.scratch_root, args.request, args.output)
    except (ValueError, OSError, KeyError, TypeError) as failure:
        print(f"Literal mutation execution refused: {failure}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
