"""Unit checks for package isolation. The actual build and watch loop are exercised separately."""

import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

import dev


class DevTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.entry = self.root / "playground.json"
        (self.root / "Sources/ClockExtension").mkdir(parents=True)
        self.entry.write_text(json.dumps({"name": "Clock", "target": "ClockExtension"}))

    def test_descriptor_must_match_target(self):
        self.assertEqual(dev.project(self.root), "Clock")
        for wrong in ([], {}, {"name": "Clock", "target": "OtherExtension"},
                      {"name": "../Clock", "target": "../ClockExtension"}):
            self.entry.write_text(json.dumps(wrong))
            with self.assertRaises(ValueError):
                dev.project(self.root)

    def test_test_command_includes_developer_suites_in_the_generated_target(self):
        with patch.object(dev, "__file__", str(self.root / "scripts/dev.py")), \
                patch.object(sys, "argv", ["dev.py", "test"]), \
                patch.object(dev.subprocess, "call", return_value=1) as run:
            self.assertEqual(dev.main(), 1)
        command = run.call_args.args[0]
        self.assertEqual(command[:3], ["swift", "test", "--filter"])
        self.assertRegex("ClockTests.OtherSuite/newBehavior()", command[3])
        self.assertNotRegex("AnotherClockTests.ClockExtensionTests/test()", command[3])

    def test_prepare_keeps_executable_and_resources_together(self):
        binary = self.root / "ClockHarness"
        bundle = self.root / "Clock_ClockExtension.bundle"
        bundle.mkdir()
        session = self.root / "session"
        session.mkdir()
        with patch.object(dev, "build", return_value=binary):
            results = []
            for body in ("initial", "edited"):
                binary.write_text(body)
                (bundle / "label").write_text(body)
                dev.prepare(self.root, binary.name, session)
                argv = json.loads((session / "launch.json").read_text())
                self.assertIn("--watch-stdin", argv)
                results.append(Path(argv[0]))
            for snapshot, expected in zip(results, ("initial", "edited")):
                self.assertEqual(snapshot.read_text(), expected)
                self.assertEqual((snapshot.parent / bundle.name / "label").read_text(), expected)

    def test_cleanup_preserves_active_fallback_and_unrelated_folders(self):
        keep = dev.snapshot_cleanup(self.root)
        a, b, c, stray = [(str(self.root / f"candidate-{i}" / "Tool"),) for i in range(4)]
        for argv in (a, b, c, stray):
            Path(argv[0]).parent.mkdir()
        keep(a, None)
        keep(b, a)
        self.assertTrue(Path(a[0]).parent.exists())
        keep(c, b)
        self.assertFalse(Path(a[0]).parent.exists())
        for argv in (b, c, stray):
            self.assertTrue(Path(argv[0]).parent.exists())


if __name__ == "__main__":
    unittest.main()
