"""Validate literal spans and distinguish process timeouts and unrelated failures."""
import importlib.util
import sys
import unittest
import uuid
from pathlib import Path

runner = Path(__file__).resolve().parents[1] / "scripts" / "Invoke-LiteralMutation.py"
spec = importlib.util.spec_from_file_location("literal_mutation", runner)
literal = importlib.util.module_from_spec(spec)
spec.loader.exec_module(literal)


class LiteralValidation(unittest.TestCase):
    def test_exact_utf16_span_preserves_bom_and_crlf(self):
        original = "😀 a\r\n".encode("utf-8-sig")
        candidate = {
            "location": {"start": {"line": 1, "column": 4}, "end": {"line": 1, "column": 5}},
            "original": "a",
            "replacement": "b",
        }
        self.assertEqual("😀 b\r\n".encode("utf-8-sig"), literal.mutate(original, candidate))
        candidate["original"] = "x"
        with self.assertRaisesRegex(ValueError, "reviewed original"):
            literal.mutate(original, candidate)

    def test_unrelated_failure_cannot_be_an_assertion(self):
        test = ["Fixture.Tests.Deterministic"]
        stack = "at Fixture.Tests.Deterministic()"
        self.assertTrue(literal.is_assertion_from_test("Assert.False() Failure", stack, test))
        self.assertFalse(literal.is_assertion_from_test("Connection refused", stack, test))
        self.assertFalse(literal.is_assertion_from_test("Assert.False() Failure", "at Other.Test()", test))

    def test_timeout_remains_observable_without_success(self):
        root = Path.cwd()
        output = root / "TestResults" / ("literal-timeout-" + uuid.uuid4().hex)
        output.mkdir(parents=True)
        result, duration = literal.execute(
            [sys.executable, "-B", "-c", "import time; time.sleep(20)"], root, output, root, "timeout", 1
        )
        self.assertTrue(result["timedOut"])
        self.assertNotEqual(result["exitCode"], 0)


if __name__ == "__main__":
    unittest.main()
