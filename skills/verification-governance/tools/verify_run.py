"""Run a frozen shadow plan using stock tools and native report destinations."""
import argparse
from contextlib import contextmanager, nullcontext
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import time

from _shadow import Blocked, checksum_lines, fingerprint, inventory, load_plan, paths, require, selected


def begin_incident(area, now=time.time):
    area.mkdir(parents=True, exist_ok=True)
    try:
        with (area / "started.txt").open("x", encoding="utf-8") as file:
            file.write(f"{now()}\n")
    except FileExistsError:
        pass


@contextmanager
def incident_attempt(area, now=time.time):
    begin_incident(area, now)
    lock = area / ".claimed"
    try:
        lock.mkdir()
    except FileExistsError as exc:
        raise Blocked("incident already claimed by another operator") from exc
    try:
        record = area / "attempts.txt"
        published = record.read_text(encoding="utf-8").splitlines() if record.exists() else []
        current = now()
        started = float((area / "started.txt").read_text(encoding="utf-8"))
        remaining = int(600 - (current - started))
        require(current >= started and remaining > 0 and len(published) < 2,
                "tool incident budget exhausted; record blocker and continue unaffected gates")
        with record.open("a", encoding="utf-8") as file:
            file.write(f"{current}\n")
        yield remaining
    finally:
        lock.rmdir()


def execute(command, root, stream, seconds):
    with subprocess.Popen(command, cwd=root, stdout=stream, stderr=subprocess.STDOUT,
                          start_new_session=os.name == "posix") as process:
        try:
            return process.wait(timeout=seconds)
        except (subprocess.TimeoutExpired, KeyboardInterrupt):
            if os.name == "posix":
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            else:
                subprocess.run(["taskkill", "/F", "/T", "/PID", str(process.pid)],
                               stdout=stream, stderr=subprocess.STDOUT, timeout=10, check=False)
                if process.poll() is None:
                    process.kill()
            process.wait()
            raise


def run_gate(root, base, plan, gate, seconds):
    output = base / gate.id
    command, report = paths(gate, root, output)
    before = fingerprint(root, plan, command)
    output.mkdir(parents=True, exist_ok=False)
    console = report if gate.kind == "tlc" else output / "console.log"
    console.parent.mkdir(parents=True, exist_ok=True)
    start = time.monotonic()
    try:
        with console.open("wb") as stream:
            code = execute(command, root, stream, seconds)
    except subprocess.TimeoutExpired as exc:
        raise Blocked(f"{gate.id}: native deadline expired; partial evidence retained") from exc
    require(before == fingerprint(root, load_plan(root)[0], command), "frozen inputs changed during execution")
    (output / "SHA256SUMS").write_text(checksum_lines(inventory(output)), encoding="utf-8")
    (output / "receipt.txt").write_text(
        f"shadow complete\ninput {before}\nexit {code}\nelapsed {time.monotonic()-start:.3f}\n"
        f"command {json.dumps(command)}\n", encoding="utf-8")
    print(f"{gate.id}: native exit {code}, receipt {output}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, nargs="?")
    parser.add_argument("output", type=Path, nargs="?")
    parser.add_argument("gates", nargs="*")
    parser.add_argument("--seconds", type=int, default=180)
    parser.add_argument("--incident", type=Path, help="shared single-incident directory for supported retry")
    parser.add_argument("--begin-incident", type=Path, help="start the shared clock at triage")
    args = parser.parse_intermixed_args()
    try:
        if args.begin_incident:
            require(not (args.root or args.output or args.gates or args.incident), "begin incident without a run")
            begin_incident(args.begin_incident)
            return 0
        require(args.root and args.output, "frozen input root and dedicated output are required")
        root, output = args.root.resolve(), args.output.resolve()
        require(not output.is_relative_to(root) and not root.is_relative_to(output),
                "use a dedicated run directory outside the frozen fixture")
        require(args.seconds > 0, "native watchdog must be positive")
        plan, gates = load_plan(root)
        assigned = selected(gates, args.gates)
        require(not args.incident or len(assigned) == 1, "one gate per incident attempt")
        blocked = False
        for gate in assigned:
            try:
                budget = incident_attempt(args.incident) if args.incident else nullcontext(args.seconds)
                with budget as remaining:
                    run_gate(root, output, plan, gate, min(remaining, args.seconds))
            except (OSError, ValueError, KeyError) as exc:
                print(f"{gate.id}: blocked: {exc}", file=sys.stderr)
                blocked = True
        return 2 if blocked else 0
    except (OSError, ValueError, KeyError) as exc:
        print(f"blocked: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
