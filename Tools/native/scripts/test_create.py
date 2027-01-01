"""Exercise the native project generator from a clean directory."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


def run_create(*args):
    return subprocess.run(
        [sys.executable, str(Path(__file__).with_name("create.py")), *args],
        capture_output=True, text=True, timeout=15,
    )


class GeneratorTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.tmp = Path(temp.name).resolve()

    def test_generate_two_packages(self):
        for name, plugin_id, prefix in [
            ("Counter", "dev.example.counter", "counter"),
            ("PulseBoard", "io.acme.pulse-board", "pulse_board"),
        ]:
            with self.subTest(name=name):
                out = self.tmp / f"Package {name}"
                proc = run_create("--name", name, "--id", plugin_id, "--output", str(out))
                self.assertEqual(proc.returncode, 0, proc.stderr)
                descriptor = json.loads((out / "playground.json").read_text())
                self.assertEqual(descriptor, dict(schemaVersion=1, name=name, id=plugin_id, version="1.0.0",
                                                  target=name + "Extension", pluginType=name + "Plugin"))
                sources = out / "Sources" / descriptor["target"]
                for role in ("plugin", "settings", "views", "motion", "state"):
                    self.assertTrue((sources / f"{prefix}.{role}.swift").is_file())
                for item in (out / "Sources" / (name + "Harness") / "main.swift",
                             out / "Tests" / (name + "Tests") / f"{prefix}.tests.swift",
                             out / "scripts/dev.py", out / "scripts/watch.py", out / "README.md"):
                    self.assertTrue(item.is_file(), item)
                for item in out.rglob("*"):
                    if item.is_file():
                        self.assertNotRegex(item.read_text(), r"\{\{[A-Z0-9_]+\}\}")
                manifest = (out / "Package.swift").read_text()
                self.assertIn('exact: "2.1.0"', manifest)
                self.assertIn("MACHOO_LOCAL_SDK", manifest)
                self.assertIn("MACHOO_NATIVE_RUNTIME", manifest)
                self.assertIn('"MacHooSDKRuntime"', manifest)
                self.assertIn('.define("MACHOO_NATIVE_RUNTIME")', manifest)

                plugin_src = (sources / f"{prefix}.plugin.swift").read_text()
                self.assertIn("#if MACHOO_NATIVE_RUNTIME", plugin_src)
                self.assertIn("@MainActor\n@_cdecl(\"machoo_create_plugin\")", plugin_src)
                self.assertIn("-> UnsafeMutableRawPointer?", plugin_src)
                self.assertIn(f"guard {name}Resources.bundle != nil else {{ return nil }}", plugin_src)
                self.assertIn(f"MacHooDynamicPluginBox(plugin: {name}Plugin())", plugin_src)
                self.assertIn("Unmanaged.passRetained(box).toOpaque()", plugin_src)
                self.assertNotIn("UInt(bitPattern:", plugin_src)

                views_src = (sources / f"{prefix}.views.swift").read_text()
                self.assertIn("#if MACHOO_NATIVE_RUNTIME", views_src)
                self.assertIn(f'bundleName = "{name}_" + String(#fileID.prefix', views_src)
                self.assertIn("MACHOO_NATIVE_REVISION", manifest)
                self.assertIn(f'extensionModule = "{name}Extension_r', manifest)
                self.assertIn(f'path: "Sources/{name}Extension"', manifest)
                self.assertIn("dladdr(", views_src)
                self.assertIn("lstat(candidate.path", views_src)
                self.assertIn("static let bundle: Bundle = .module", views_src)
                self.assertIn("static func localized(", views_src)
                self.assertIn(f'Text("reset", bundle: {name}Resources.bundle)', views_src)
                self.assertNotIn('Text("reset", bundle: .module)', views_src)
                self.assertNotIn("Bundle.main", views_src)
                self.assertIn(f'{name}Resources.localized("reset")', plugin_src)

    def test_extension_target_never_declares_testing_dependency(self):
        out = self.tmp / "RuntimeCheck"
        proc = run_create("--name", "RuntimeCheck", "--id", "dev.example.runtime-check", "--output", str(out))
        self.assertEqual(proc.returncode, 0, proc.stderr)
        manifest = (out / "Package.swift").read_text()
        ext_block = manifest.split("let extensionDependencies:", 1)[1].split("if !useNativeRuntime", 1)[0]
        self.assertIn('name: "RuntimeCheckExtension"', ext_block)
        self.assertIn("dependencies: extensionDependencies", ext_block)
        self.assertNotIn("MacHooSDKTesting", ext_block)
        self.assertIn("MACHOO_NATIVE_RUNTIME=1 requires MACHOO_LOCAL_SDK", manifest)

    def test_parent_alias_is_rejected(self):
        (self.tmp / "alias").symlink_to(self.tmp)
        dest = self.tmp / "alias/NewProject"
        proc = run_create("--name", "Counter", "--id", "dev.example.counter", "--output", str(dest))
        self.assertNotEqual(proc.returncode, 0)
        self.assertFalse(dest.exists())

    def test_invalid_identifiers_versions_and_relative_or_traversal_paths_rejected(self) -> None:
        bad_names = [
            "",
            "A",
            "counter",
            "1Counter",
            "My Counter",
            "My-Counter",
            "My/Counter",
            "Struct",
            "MacHooSDK",
            "SwiftUI",
            "A" * 49,
        ]
        for bad in bad_names:
            out_dir = self.tmp / f"bad_name_{abs(hash(bad))}"
            proc = run_create("--name", bad, "--id", "dev.example.ok", "--output", str(out_dir))
            self.assertNotEqual(proc.returncode, 0, f"Expected bad --name {bad!r} to fail")
            self.assertFalse(out_dir.exists(), f"Should not create directory on invalid --name {bad!r}")

        bad_ids = [
            "",
            "counter",
            "Dev.Example.Counter",
            "dev..counter",
            ".dev.counter",
            "dev.counter.",
            "dev.-counter",
            "dev.counter-",
            "dev.counter_1",
            "../dev.counter",
            "dev." + "a" * 130,
        ]
        for bad in bad_ids:
            out_dir = self.tmp / f"bad_id_{abs(hash(bad))}"
            proc = run_create("--name", "Counter", "--id", bad, "--output", str(out_dir))
            self.assertNotEqual(proc.returncode, 0, f"Expected bad --id {bad!r} to fail")
            self.assertFalse(out_dir.exists(), f"Should not create directory on invalid --id {bad!r}")

        for bad_ver in ["v1.0.0", "1.0", "01.0.0", "1.0.0-beta", "abc"]:
            out_dir = self.tmp / f"bad_ver_{abs(hash(bad_ver))}"
            proc = run_create("--name", "Counter", "--id", "dev.example.ok", "--version", bad_ver, "--output", str(out_dir))
            self.assertNotEqual(proc.returncode, 0, f"Expected bad --version {bad_ver!r} to fail")
            self.assertFalse(out_dir.exists())

        # Relative path and '..' segments rejected.
        for bad_out in ["relative/newdir", str(self.tmp / "a" / ".." / "escaped")]:
            proc = run_create("--name", "Counter", "--id", "dev.example.ok", "--output", bad_out)
            self.assertNotEqual(proc.returncode, 0, f"Expected bad --output {bad_out!r} to fail")

    def test_refuses_to_overwrite_existing_file_dirs_or_symlinks(self) -> None:
        # 1. Existing non-empty directory with sentinel.
        existing_dir = self.tmp / "existing_dir"
        existing_dir.mkdir()
        sentinel = existing_dir / "DO_NOT_TOUCH.txt"
        sentinel.write_text("precious", encoding="utf-8")
        r1 = run_create("--name", "Counter", "--id", "dev.example.counter", "--output", str(existing_dir))
        self.assertNotEqual(r1.returncode, 0)
        self.assertIn("Refusing to overwrite", r1.stderr)
        self.assertEqual(sentinel.read_text(encoding="utf-8"), "precious")
        self.assertFalse((existing_dir / "Package.swift").exists())

        # 2. Existing empty directory.
        empty_dir = self.tmp / "empty_dir"
        empty_dir.mkdir()
        r2 = run_create("--name", "Counter", "--id", "dev.example.counter", "--output", str(empty_dir))
        self.assertNotEqual(r2.returncode, 0)
        self.assertEqual(list(empty_dir.iterdir()), [])

        # 3. Existing regular file.
        existing_file = self.tmp / "existing_file"
        existing_file.write_text("file-sentinel", encoding="utf-8")
        r3 = run_create("--name", "Counter", "--id", "dev.example.counter", "--output", str(existing_file))
        self.assertNotEqual(r3.returncode, 0)
        self.assertEqual(existing_file.read_text(encoding="utf-8"), "file-sentinel")

        # 4. Existing symlink (live target AND dangling symlink).
        symlink_live = self.tmp / "symlink_live"
        symlink_live.symlink_to(existing_dir)
        r4 = run_create("--name", "Counter", "--id", "dev.example.counter", "--output", str(symlink_live))
        self.assertNotEqual(r4.returncode, 0)
        self.assertEqual(sentinel.read_text(encoding="utf-8"), "precious")

        symlink_dangling = self.tmp / "symlink_dangling"
        symlink_dangling.symlink_to(self.tmp / "missing_target_dir")
        r5 = run_create("--name", "Counter", "--id", "dev.example.counter", "--output", str(symlink_dangling))
        self.assertNotEqual(r5.returncode, 0)
        self.assertTrue(os.path.lexists(str(symlink_dangling)))
        self.assertFalse((self.tmp / "missing_target_dir").exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
