import pathlib
import tempfile
import unittest

from _shadow import Blocked, Failed, check_stryker
from verify_run import begin_incident, incident_attempt


class ShadowChecks(unittest.TestCase):
    def test_native_scope_and_named_critical_attribution(self):
        candidate = {
            "id": "41", "status": "Killed", "mutatorName": "Arithmetic mutation",
            "replacement": "value - 1", "killedBy": ["required"],
            "location": {"start": {"line": 2, "column": 4}, "end": {"line": 2, "column": 13}},
        }
        report = {"projectRoot": "/work", "files": {"/work/Target.cs": {"source": "class Target {}\n", "mutants": [candidate]}},
                  "testFiles": {"Tests.cs": {"tests": [{"id": "required", "name": "Suite.Named"}]}}}
        expected = {"threshold": 80, "files": ["Target.cs"], "critical": {
            "file": "Target.cs", "line": 2, "column": 4, "endLine": 2, "endColumn": 13,
            "mutator": "Arithmetic mutation", "replacement": "value - 1", "test": "Suite.Named",
        }}
        with tempfile.TemporaryDirectory() as work:
            root = pathlib.Path(work)
            (root / "Target.cs").write_text("class Target {}\n", encoding="utf-8")
            log = "4 total mutants will be tested\nThe final mutation score is 100.00 %\n"
            with self.assertRaisesRegex(Blocked, "scheduled count"):
                check_stryker(report, expected, root, log)
            self.assertIn("100.00", check_stryker(report, expected, root, log.replace("4 total", "1 total")))
            report["testFiles"]["Tests.cs"]["tests"][0]["name"] = "Suite.Wrong"
            with self.assertRaises((Failed, Blocked)):
                check_stryker(report, expected, root)
            candidate["status"] = "Pending"
            with self.assertRaises(Blocked):
                check_stryker(report, expected, root)

    def test_incident_uses_both_limits_across_attempts(self):
        with tempfile.TemporaryDirectory() as work:
            area = pathlib.Path(work)
            with incident_attempt(area / "attempts", now=lambda: 100.0) as seconds:
                self.assertEqual(600, seconds)
            with incident_attempt(area / "attempts", now=lambda: 110.0) as seconds:
                self.assertEqual(590, seconds)
            with self.assertRaises(Blocked):
                with incident_attempt(area / "attempts", now=lambda: 120.0):
                    self.fail("third attempt started")
            with incident_attempt(area / "elapsed", now=lambda: 100.0):
                pass
            with self.assertRaises(Blocked):
                with incident_attempt(area / "elapsed", now=lambda: 700.0):
                    self.fail("attempt started after deadline")

    def test_triage_time_and_concurrent_claim_are_shared(self):
        with tempfile.TemporaryDirectory() as work:
            area = pathlib.Path(work) / "incident"
            begin_incident(area, now=lambda: 100.0)
            begin_incident(area, now=lambda: 599.0)
            with incident_attempt(area, now=lambda: 695.0) as seconds:
                self.assertEqual(5, seconds)
                with self.assertRaisesRegex(Blocked, "already claimed"):
                    with incident_attempt(area, now=lambda: 696.0):
                        self.fail("concurrent attempt started")


if __name__ == "__main__":
    unittest.main()
