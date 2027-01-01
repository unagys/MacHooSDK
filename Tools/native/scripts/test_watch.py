#!/usr/bin/env python3
"""Exercise the native development watcher with disposable child processes."""

from __future__ import annotations

import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

if __package__:
    from . import watch
else:
    import watch

SCRIPT_DIR = Path(__file__).resolve().parent
WATCH_SCRIPT = SCRIPT_DIR / "watch.py"


FAKE_PREPARE_CODE = r'''
import json
import os
from pathlib import Path
import sys
import time

launch_file = Path(sys.argv[1])
source_dir = Path(sys.argv[2])
control_dir = Path(sys.argv[3])
host_script = sys.argv[4]
# Verify extra flags passed verbatim after `--` (including `--source`) arrived intact.
extra_args = sys.argv[5:]

events_log = control_dir / "events.jsonl"
counter_file = control_dir / "prepare_count.txt"
pointer_file = control_dir / "active_bundle.json"

def log_event(kind, **fields):
    rec = {"kind": kind, "ts": time.monotonic(), "pid": os.getpid(), **fields}
    with events_log.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(rec) + "\n")

stale_existed = os.path.lexists(str(launch_file))
count = int(counter_file.read_text(encoding="utf-8")) + 1 if counter_file.exists() else 1
counter_file.write_text(str(count), encoding="utf-8")

swift_files = sorted(
    str(p.relative_to(source_dir))
    for p in source_dir.rglob("*.swift")
    if not p.is_symlink() and ".build" not in p.parts and "Tests" not in p.parts
)
content = ""
for rel in swift_files:
    content += f"// {rel}\n" + (source_dir / rel).read_text(encoding="utf-8") + "\n"
pkg_file = source_dir / "Package.swift"
if pkg_file.is_file() and not pkg_file.is_symlink():
    content += "// Package.swift\n" + pkg_file.read_text(encoding="utf-8") + "\n"
pg_file = source_dir / "playground.json"
if pg_file.is_file() and not pg_file.is_symlink():
    content += "// playground.json\n" + pg_file.read_text(encoding="utf-8") + "\n"

log_event(
    "prepare_start",
    count=count,
    stale_existed=stale_existed,
    extra_args=extra_args,
    files=swift_files,
)

# Optional gate for testing edits occurring during an active prepare build.
gate_file = control_dir / f"prepare_gate_{count}"
if gate_file.exists():
    (control_dir / f"prepare_waiting_{count}").write_text("waiting\n", encoding="utf-8")
    deadline = time.monotonic() + 5.0
    while gate_file.exists() and time.monotonic() < deadline:
        time.sleep(0.01)

if "FAIL_COMPILE" in content or (control_dir / "force_fail_prepare").exists():
    log_event("prepare_fail", count=count)
    sys.stderr.write(f"fake prepare failed on build {count}\n")
    sys.exit(1)

if "INVALID_LAUNCH_FILE" in content:
    launch_file.parent.mkdir(parents=True, exist_ok=True)
    launch_file.write_text('{"not": "a list"}\n', encoding="utf-8")
    log_event("prepare_invalid_launch", count=count)
    sys.exit(0)

bundle_dir = control_dir / "bundles" / f"build_{count}.machooext"
bundle_dir.mkdir(parents=True, exist_ok=True)
(bundle_dir / "inputs.txt").write_text(content, encoding="utf-8")
behavior = "normal"
for token in ("FAIL_ACTIVATE", "CLOSE_IMMEDIATELY", "HANG_ON_STDIN", "CRASH_AFTER_PUBLISH"):
    if token in content:
        behavior = token
        break

host_argv = [
    sys.executable,
    host_script,
    "--bundle", str(bundle_dir),
    "--promote-pointer", str(pointer_file),
    "--control-dir", str(control_dir),
    "--build-id", str(count),
    "--behavior", behavior,
    "--watch-stdin",
]
if "NO_POINTER_MODE" in content:
    host_argv = [
        sys.executable,
        host_script,
        "--control-dir", str(control_dir),
        "--build-id", str(count),
        "--behavior", behavior,
        "--watch-stdin",
    ]

launch_file.parent.mkdir(parents=True, exist_ok=True)
tmp = launch_file.with_suffix(".tmp")
tmp.write_text(json.dumps(host_argv) + "\n", encoding="utf-8")
os.replace(tmp, launch_file)
log_event("prepare_ok", count=count, bundle=str(bundle_dir), behavior=behavior)
'''


FAKE_HOST_CODE = r'''
import argparse
import json
import os
from pathlib import Path
import select
import signal
import sys
import time

parser = argparse.ArgumentParser()
parser.add_argument("--bundle", default="")
parser.add_argument("--promote-pointer", default="")
parser.add_argument("--control-dir", required=True)
parser.add_argument("--build-id", required=True)
parser.add_argument("--behavior", default="normal")
parser.add_argument("--watch-stdin", action="store_true")
args = parser.parse_args()

control_dir = Path(args.control_dir)
events_log = control_dir / "events.jsonl"
pid = os.getpid()

def log_event(kind, **fields):
    rec = {
        "kind": kind,
        "ts": time.monotonic(),
        "pid": pid,
        "build_id": args.build_id,
        "behavior": args.behavior,
        **fields,
    }
    with events_log.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(rec) + "\n")

log_event(
    "host_start",
    watch_stdin=args.watch_stdin,
    stdin_isatty=sys.stdin.isatty(),
    bundle=args.bundle,
)

# Optional external trigger to fail activation on rollback (for rollback-loop test).
fail_flag = control_dir / f"fail_activate_build_{args.build_id}"
if args.behavior == "FAIL_ACTIVATE" or fail_flag.exists():
    # Pointerless mode needs an immediate failure. A delayed exit can cross its grace period.
    if args.promote_pointer:
        time.sleep(0.05)
    log_event("host_activate_failed")
    sys.exit(2)

if args.promote_pointer and args.bundle:
    ptr = Path(args.promote_pointer)
    ptr.parent.mkdir(parents=True, exist_ok=True)
    record = {
        "bundlePath": os.path.realpath(args.bundle),
        "buildID": args.build_id,
        "promotedAtISO8601": f"2027-01-01T00:00:{int(args.build_id):02d}Z",
    }
    tmp = ptr.with_suffix(f".tmp.{pid}")
    tmp.write_text(json.dumps(record) + "\n", encoding="utf-8")
    os.replace(tmp, ptr)
    log_event("host_published", bundle=os.path.realpath(args.bundle))

if args.behavior == "CLOSE_IMMEDIATELY":
    time.sleep(0.03)
    log_event("host_close_exit_zero")
    sys.exit(0)

if args.behavior == "CRASH_AFTER_PUBLISH":
    time.sleep(0.08)
    log_event("host_crash_after_publish")
    sys.exit(3)

if args.behavior == "HANG_ON_STDIN":
    # Ignore stdin EOF and SIGTERM? No, ignore stdin EOF so watch.py must escalate to SIGTERM.
    def on_term(_sig, _frame):
        log_event("host_sigterm")
        sys.exit(143)
    signal.signal(signal.SIGTERM, on_term)
    log_event("host_ready")
    while True:
        time.sleep(0.5)

log_event("host_ready")

# Wait for stdin EOF (graceful teardown) or explicit control signal files.
stdin_fd = sys.stdin.fileno()
close_cmd = control_dir / f"close_pid_{pid}"
crash_cmd = control_dir / f"crash_pid_{pid}"

while True:
    if close_cmd.exists():
        log_event("host_close_exit_zero")
        sys.exit(0)
    if crash_cmd.exists():
        log_event("host_unexpected_crash")
        sys.exit(7)
    r, _, _ = select.select([stdin_fd], [], [], 0.02)
    if r:
        data = os.read(stdin_fd, 64)
        if not data:
            log_event("host_stdin_eof")
            sys.exit(0)
'''


def read_events(control_dir: Path) -> list[dict]:
    log_path = control_dir / "events.jsonl"
    if not log_path.exists():
        return []
    out: list[dict] = []
    for line in log_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line:
            out.append(json.loads(line))
    return out


def wait_for_event(
    control_dir: Path,
    predicate,
    *,
    timeout: float = 5.0,
    desc: str = "event",
    proc: subprocess.Popen | None = None,
) -> dict:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        for ev in read_events(control_dir):
            if predicate(ev):
                return ev
        if proc is not None and proc.poll() is not None:
            stderr = proc.stderr.read() if proc.stderr else ""
            events = read_events(control_dir)
            raise AssertionError(
                f"Watcher exited early (rc={proc.returncode}) while waiting for {desc}; "
                f"stderr={stderr!r}; events={events}"
            )
        time.sleep(0.02)
    events = read_events(control_dir)
    raise AssertionError(f"Timed out waiting for {desc}; observed events: {events}")


def pid_exists(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


class WatchHarnessMixin:
    def make_workspace(self) -> tuple[Path, Path, Path, Path, Path]:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(os.path.realpath(tmp.name))
        source = root / "sample_ext"
        (source / "Sources" / "SampleExtension").mkdir(parents=True)
        (source / "Package.swift").write_text("// swift-tools-version: 6.0\n", encoding="utf-8")
        (source / "playground.json").write_text(
            json.dumps({
                "schemaVersion": 1,
                "target": "SampleExtension",
                "pluginType": "SamplePlugin",
                "id": "dev.example.sample",
                "name": "Sample",
                "version": "1.0.0",
            }) + "\n",
            encoding="utf-8",
        )
        (source / "Sources" / "SampleExtension" / "plugin.swift").write_text(
            "public let rev = 1\n",
            encoding="utf-8",
        )
        control = root / "control"
        control.mkdir()
        prepare_script = root / "fake_prepare.py"
        prepare_script.write_text(FAKE_PREPARE_CODE, encoding="utf-8")
        host_script = root / "fake_host.py"
        host_script.write_text(FAKE_HOST_CODE, encoding="utf-8")
        launch_file = root / "managed" / "launch.json"
        return root, source, control, launch_file, prepare_script, host_script

    def start_watcher(
        self,
        source: Path,
        launch_file: Path,
        prepare_script: Path,
        control: Path,
        host_script: Path,
        *,
        debounce_ms: int = 40,
        stop_timeout_ms: int = 400,
        publish_grace_ms: int = 120,
        extra_prepare_args: list[str] | None = None,
    ) -> subprocess.Popen:
        cmd = [
            sys.executable,
            str(WATCH_SCRIPT),
            "--source", str(source),
            "--launch-file", str(launch_file),
            "--debounce-ms", str(debounce_ms),
            "--stop-timeout-ms", str(stop_timeout_ms),
            "--publish-grace-ms", str(publish_grace_ms),
            "--",
            sys.executable,
            str(prepare_script),
            str(launch_file),
            str(source),
            str(control),
            str(host_script),
            *(extra_prepare_args or []),
        ]
        proc = subprocess.Popen(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            close_fds=True,
        )

        def cleanup():
            if proc.poll() is None:
                proc.send_signal(signal.SIGINT)
                try:
                    proc.wait(timeout=3.0)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=2.0)
            if proc.stdout:
                proc.stdout.close()
            if proc.stderr:
                proc.stderr.close()

        self.addCleanup(cleanup)
        return proc


class WatchBehaviorTests(WatchHarnessMixin, unittest.TestCase):
    def test_initial_build_removes_stale_launch_passes_prepare_argv_verbatim_and_close_exits_zero(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        launch_file.parent.mkdir(parents=True, exist_ok=True)
        launch_file.write_text('["stale"]\n', encoding="utf-8")

        proc = self.start_watcher(
            source,
            launch_file,
            prepare_script,
            control,
            host_script,
            extra_prepare_args=["--source", "verbatim-arg", "--launch-file", "kept"],
        )
        ready = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")
        prep = wait_for_event(control, lambda e: e["kind"] == "prepare_start" and e["count"] == 1)
        start = wait_for_event(control, lambda e: e["kind"] == "host_start" and e["build_id"] == "1")

        self.assertFalse(prep["stale_existed"], "stale launch-file must be removed before prepare")
        self.assertEqual(prep["extra_args"], ["--source", "verbatim-arg", "--launch-file", "kept"])
        self.assertTrue(start["watch_stdin"])
        self.assertFalse(start["stdin_isatty"])

        # Simulate Close button (exit 0) -> ends watch cleanly with exit 0.
        (control / f"close_pid_{ready['pid']}").write_text("close\n", encoding="utf-8")
        rc = proc.wait(timeout=5.0)
        self.assertEqual(rc, 0, proc.stderr.read())
        self.assertFalse(pid_exists(ready["pid"]))

    def test_edit_burst_debounces_and_stops_prior_host_only_after_new_prepare_succeeds(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        proc = self.start_watcher(
            source,
            launch_file,
            prepare_script,
            control,
            host_script,
            debounce_ms=80,
        )
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        # Write a burst. A scheduler can stretch a requested sleep past the entire debounce interval.
        for i in range(2, 8):
            swift_file.write_text(f"public let rev = {i}\n", encoding="utf-8")

        host2 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "2")
        time.sleep(0.15)
        events = read_events(control)
        prep_counts = [e["count"] for e in events if e["kind"] == "prepare_start"]
        self.assertEqual(prep_counts, [1, 2], f"edit burst should collapse into one rebuild: {events}")
        inputs = control / "bundles" / "build_2.machooext" / "inputs.txt"
        self.assertIn("public let rev = 7\n", inputs.read_text(encoding="utf-8"))

        # Verify strict graceful reload order: prepare_ok(2) -> host_stdin_eof(1) -> host_start(2).
        idx_prep2_ok = next(i for i, e in enumerate(events) if e["kind"] == "prepare_ok" and e["count"] == 2)
        idx_host1_eof = next(i for i, e in enumerate(events) if e["kind"] == "host_stdin_eof" and e["pid"] == host1["pid"])
        idx_host2_start = next(i for i, e in enumerate(events) if e["kind"] == "host_start" and e["build_id"] == "2")
        self.assertLess(idx_prep2_ok, idx_host1_eof)
        self.assertLess(idx_host1_eof, idx_host2_start)
        self.assertFalse(pid_exists(host1["pid"]))

        (control / f"close_pid_{host2['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_atomic_replace_retracks_new_inode_across_consecutive_saves(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        for build_num in (2, 3):
            tmp_file = swift_file.parent / f".plugin.swift.atomic.{build_num}"
            tmp_file.write_text(f"public let rev = {build_num}\n", encoding="utf-8")
            os.replace(tmp_file, swift_file)
            wait_for_event(
                control,
                lambda e, n=str(build_num): e["kind"] == "host_ready" and e["build_id"] == n,
                desc=f"atomic replace build {build_num}",
            )

        host3 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "3")
        (control / f"close_pid_{host3['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_edits_during_active_prepare_trigger_trailing_rebuild(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        # Hold build #2 open until a mid-build edit lands.
        gate2 = control / "prepare_gate_2"
        gate2.write_text("hold\n", encoding="utf-8")

        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        swift_file.write_text("public let rev = 2\n", encoding="utf-8")

        deadline = time.monotonic() + 5.0
        waiting_marker = control / "prepare_waiting_2"
        while not waiting_marker.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertTrue(waiting_marker.exists(), "prepare #2 never reached gate")

        # Edit while build #2 is actively running, then release build #2.
        swift_file.write_text("public let rev = 3\n", encoding="utf-8")
        time.sleep(0.05)
        gate2.unlink()

        host3 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "3")
        (control / f"close_pid_{host3['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_failed_compile_and_invalid_launch_file_retain_prior_host(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        swift_file.write_text("// FAIL_COMPILE\npublic let rev = 2\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "prepare_fail" and e["count"] == 2)
        prep2 = wait_for_event(control, lambda e: e["kind"] == "prepare_start" and e["count"] == 2)
        self.assertFalse(prep2["stale_existed"], "stale launch-file must be removed before failed compile too")
        time.sleep(0.1)
        self.assertTrue(pid_exists(host1["pid"]), "prior host must stay alive after compile failure")

        # Invalid launch-file payload on exit 0 must also retain prior host.
        swift_file.write_text("// INVALID_LAUNCH_FILE\npublic let rev = 3\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "prepare_invalid_launch" and e["count"] == 3)
        time.sleep(0.1)
        self.assertTrue(pid_exists(host1["pid"]), "prior host must stay alive after invalid launch file")

        # Fixing code cleanly replaces retained host1 with host4.
        swift_file.write_text("public let rev = 4\n", encoding="utf-8")
        host4 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "4")
        self.assertFalse(pid_exists(host1["pid"]))
        (control / f"close_pid_{host4['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_activation_failure_before_publish_rolls_back_once_and_skips_loops(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        # Build #2 compiles cleanly, launches, and exits nonzero BEFORE updating active_bundle.json.
        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        swift_file.write_text("// FAIL_ACTIVATE\npublic let rev = 2\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_activate_failed" and e["build_id"] == "2")

        # Watcher must roll back ONCE to previous immutable build #1 argv.
        rollback_host = wait_for_event(
            control,
            lambda e: e["kind"] == "host_ready"
            and e["build_id"] == "1"
            and len([x for x in read_events(control) if x["kind"] == "host_start" and x["build_id"] == "1"]) >= 2,
            desc="rollback to build 1",
        )

        # Now make build #1 ALSO fail activation so when build #3 fails activation and rolls back to #1,
        # the failed rollback does NOT loop infinitely.
        (control / "fail_activate_build_1").write_text("fail\n", encoding="utf-8")
        swift_file.write_text("// FAIL_ACTIVATE\npublic let rev = 3\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_activate_failed" and e["build_id"] == "3")
        wait_for_event(control, lambda e: e["kind"] == "host_activate_failed" and e["build_id"] == "1")
        time.sleep(0.25)

        starts_build_1 = [e for e in read_events(control) if e["kind"] == "host_start" and e["build_id"] == "1"]
        self.assertEqual(
            len(starts_build_1),
            3,
            f"rollback must be attempted only once (initial + first rollback + second failed rollback): {starts_build_1}",
        )
        self.assertIsNone(proc.poll(), "watcher must remain alive after failed rollback waiting for next save")

        # Next valid save recovers cleanly.
        swift_file.write_text("public let rev = 4\n", encoding="utf-8")
        host4 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "4")
        self.assertFalse(pid_exists(rollback_host["pid"]))
        (control / f"close_pid_{host4['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_unexpected_nonzero_crash_after_publish_leaves_watcher_ready_for_next_save(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        # Crash host #1 AFTER it published active_bundle.json.
        (control / f"crash_pid_{host1['pid']}").write_text("crash\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_unexpected_crash" and e["pid"] == host1["pid"])
        time.sleep(0.2)

        self.assertIsNone(proc.poll(), "watcher must stay alive after unexpected child crash")
        starts_build_1 = [e for e in read_events(control) if e["kind"] == "host_start" and e["build_id"] == "1"]
        self.assertEqual(len(starts_build_1), 1, "post-publish unexpected crash must not trigger rollback loop")

        # Next save recovers cleanly.
        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        swift_file.write_text("public let rev = 2\n", encoding="utf-8")
        host2 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "2")
        (control / f"close_pid_{host2['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_ctrl_c_performs_graceful_stdin_teardown_and_leaves_no_orphan_host(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        proc.send_signal(signal.SIGINT)
        rc = proc.wait(timeout=5.0)
        self.assertEqual(rc, 130, proc.stderr.read())
        wait_for_event(control, lambda e: e["kind"] == "host_stdin_eof" and e["pid"] == host1["pid"])
        self.assertFalse(pid_exists(host1["pid"]))

    def test_hung_host_stop_is_bounded_and_never_kills_unrelated_process(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        (source / "Sources" / "SampleExtension" / "plugin.swift").write_text(
            "// HANG_ON_STDIN\npublic let rev = 1\n",
            encoding="utf-8",
        )
        unrelated = subprocess.Popen([sys.executable, "-c", "import time; time.sleep(30)"])
        self.addCleanup(lambda: (unrelated.kill(), unrelated.wait()) if unrelated.poll() is None else None)

        proc = self.start_watcher(
            source,
            launch_file,
            prepare_script,
            control,
            host_script,
            stop_timeout_ms=150,
        )
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        (source / "Sources" / "SampleExtension" / "plugin.swift").write_text(
            "public let rev = 2\n",
            encoding="utf-8",
        )
        host2 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "2")
        wait_for_event(control, lambda e: e["kind"] == "host_sigterm" and e["pid"] == host1["pid"])
        self.assertFalse(pid_exists(host1["pid"]))
        self.assertIsNone(unrelated.poll(), "unrelated process must never be signaled")

        (control / f"close_pid_{host2['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_watches_only_allowed_inputs_handles_subdirs_rename_delete_and_ignores_build_and_symlinks(self):
        root, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        # Create ignored build/cache/test/doc directories + external symlink target BEFORE starting.
        (source / ".build" / "debug").mkdir(parents=True)
        (source / ".build" / "debug" / "ignored.swift").write_text("// ignored\n", encoding="utf-8")
        (source / "Tests" / "SampleTests").mkdir(parents=True)
        (source / "Tests" / "SampleTests" / "sample.tests.swift").write_text("// test\n", encoding="utf-8")
        external_dir = root / "external_secret"
        external_dir.mkdir()
        external_swift = external_dir / "linked.swift"
        external_swift.write_text("public let ext = 1\n", encoding="utf-8")
        os.symlink(external_dir, source / "Sources" / "SampleExtension" / "linked_dir")

        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1")

        # Edits in .build, Tests, README.md, and symlink target must trigger ZERO rebuilds.
        (source / ".build" / "debug" / "ignored.swift").write_text("// changed\n", encoding="utf-8")
        (source / "Tests" / "SampleTests" / "sample.tests.swift").write_text("// changed\n", encoding="utf-8")
        (source / "README.md").write_text("docs only\n", encoding="utf-8")
        external_swift.write_text("public let ext = 2\n", encoding="utf-8")
        time.sleep(0.2)
        prep_events = [e for e in read_events(control) if e["kind"] == "prepare_start"]
        self.assertEqual(len(prep_events), 1, f"ignored paths must not trigger rebuild: {prep_events}")

        # Edit playground.json -> triggers build #2.
        pg = json.loads((source / "playground.json").read_text(encoding="utf-8"))
        pg["version"] = "1.0.1"
        (source / "playground.json").write_text(json.dumps(pg) + "\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "2")

        # Edit Package.swift -> triggers build #3.
        (source / "Package.swift").write_text("// swift-tools-version: 6.0\n// edited\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "3")

        # New nested subdir + Swift file under Sources -> triggers build #4.
        sub = source / "Sources" / "SampleExtension" / "Views"
        sub.mkdir()
        card = sub / "card.swift"
        card.write_text("public let card = 1\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "4")

        # Rename Swift file -> triggers build #5.
        renamed = sub / "card_v2.swift"
        os.rename(card, renamed)
        wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "5")

        # Delete Swift file -> triggers build #6.
        renamed.unlink()
        host6 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "6")

        (control / f"close_pid_{host6['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)

    def test_refuses_symlink_source_and_symlink_launch_file(self):
        root, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        symlink_source = root / "link_source"
        os.symlink(source, symlink_source)

        res_src = subprocess.run(
            [
                sys.executable,
                str(WATCH_SCRIPT),
                "--source", str(symlink_source),
                "--launch-file", str(launch_file),
                "--",
                sys.executable, str(prepare_script), str(launch_file), str(source), str(control), str(host_script),
            ],
            capture_output=True,
            text=True,
            timeout=5.0,
        )
        self.assertNotEqual(res_src.returncode, 0)
        self.assertIn("symlink", res_src.stderr.lower())

        launch_file.parent.mkdir(parents=True, exist_ok=True)
        victim = root / "victim.txt"
        victim.write_text("do not delete\n", encoding="utf-8")
        os.symlink(victim, launch_file)

        res_lf = subprocess.run(
            [
                sys.executable,
                str(WATCH_SCRIPT),
                "--source", str(source),
                "--launch-file", str(launch_file),
                "--",
                sys.executable, str(prepare_script), str(launch_file), str(source), str(control), str(host_script),
            ],
            capture_output=True,
            text=True,
            timeout=5.0,
        )
        self.assertNotEqual(res_lf.returncode, 0)
        self.assertTrue(victim.exists(), "refusing symlink launch-file must never delete target")

    def test_deleting_source_root_stops_host_gracefully_and_exits_nonzero(self):
        import shutil  # noqa: PLC0415

        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1", proc=proc)

        shutil.rmtree(source)
        rc = proc.wait(timeout=5.0)
        self.assertEqual(rc, 1)
        wait_for_event(control, lambda e: e["kind"] == "host_stdin_eof" and e["pid"] == host1["pid"])
        self.assertFalse(pid_exists(host1["pid"]))

    def test_close_button_during_active_prepare_ends_watch_without_reopening_host(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        gate2 = control / "prepare_gate_2"
        gate2.write_text("hold\n", encoding="utf-8")

        proc = self.start_watcher(source, launch_file, prepare_script, control, host_script)
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1", proc=proc)

        (source / "Sources" / "SampleExtension" / "plugin.swift").write_text("public let rev = 2\n", encoding="utf-8")
        deadline = time.monotonic() + 5.0
        waiting_marker = control / "prepare_waiting_2"
        while not waiting_marker.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        self.assertTrue(waiting_marker.exists())

        # User clicks Close on host1 while prepare #2 is mid-flight.
        (control / f"close_pid_{host1['pid']}").write_text("close\n", encoding="utf-8")
        rc = proc.wait(timeout=5.0)
        self.assertEqual(rc, 0, proc.stderr.read())
        starts_build_2 = [e for e in read_events(control) if e["kind"] == "host_start" and e["build_id"] == "2"]
        self.assertEqual(starts_build_2, [], "closing during prepare must not spawn a replacement host")

    def test_no_pointer_fallback_rolls_back_once_and_allows_post_grace_crash_recovery(self):
        _, source, control, launch_file, prepare_script, host_script = self.make_workspace()
        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        swift_file.write_text("// NO_POINTER_MODE\npublic let rev = 1\n", encoding="utf-8")

        proc = self.start_watcher(
            source,
            launch_file,
            prepare_script,
            control,
            host_script,
            publish_grace_ms=120,
        )
        host1 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "1", proc=proc)
        # Wait past fallback publish grace so host1 counts as published.
        time.sleep(0.16)

        # Build #2 exits nonzero quickly (< publish_grace_ms) -> rolls back once to build #1.
        swift_file.write_text("// NO_POINTER_MODE\n// FAIL_ACTIVATE\npublic let rev = 2\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_activate_failed" and e["build_id"] == "2", proc=proc)
        rb1 = wait_for_event(
            control,
            lambda e: e["kind"] == "host_ready" and e["build_id"] == "1" and e["pid"] != host1["pid"],
            proc=proc,
            desc="fallback rollback to build 1",
        )
        time.sleep(0.16)

        # Crash rolled-back host after grace -> watcher stays alive, no rollback loop, next save recovers.
        (control / f"crash_pid_{rb1['pid']}").write_text("crash\n", encoding="utf-8")
        wait_for_event(control, lambda e: e["kind"] == "host_unexpected_crash" and e["pid"] == rb1["pid"], proc=proc)
        time.sleep(0.15)
        self.assertIsNone(proc.poll())

        swift_file.write_text("// NO_POINTER_MODE\npublic let rev = 3\n", encoding="utf-8")
        host3 = wait_for_event(control, lambda e: e["kind"] == "host_ready" and e["build_id"] == "3", proc=proc)
        (control / f"close_pid_{host3['pid']}").write_text("close\n", encoding="utf-8")
        self.assertEqual(proc.wait(timeout=5.0), 0)


class WatchUnitTests(WatchHarnessMixin, unittest.TestCase):
    def test_each_distinct_save_restarts_the_quiet_window(self):
        _, source, _, launch, _, _ = self.make_workspace()
        supervisor = watch.PlaygroundWatchSupervisor(source, launch, ("unused",), debounce_s=0.08)
        self.addCleanup(supervisor._shutdown)
        swift_file = source / "Sources" / "SampleExtension" / "plugin.swift"
        with patch.object(watch.time, "monotonic") as clock:
            for revision in range(2, 8):
                now = 1.0 + (revision - 2) * 0.079
                clock.return_value = now
                swift_file.write_text(f"public let rev = {revision}\n", encoding="utf-8")
                supervisor._handle_vnode_change()
                self.assertAlmostEqual(supervisor.next_timeout(now), 0.08)
                clock.return_value = now + 0.045
                supervisor._handle_vnode_change()  # Duplicate notification for unchanged bytes.
                self.assertAlmostEqual(supervisor.next_timeout(now + 0.079), 0.001)
            self.assertEqual(supervisor.next_timeout(now + 0.081), 0)

    def test_delayed_reap_does_not_promote_an_exited_pointerless_host(self):
        with patch.object(watch.subprocess, "Popen") as spawn:
            host = watch.ManagedHost(("example",), is_rollback=False, publish_grace_s=0.120)
            spawn.return_value.poll.return_value = 2
            self.assertFalse(host.check_published(host.started_at + 0.124))

    def test_pointerless_host_needs_one_live_grace_check_without_idle_polling(self):
        _, source, _, launch, _, _ = self.make_workspace()
        supervisor = watch.PlaygroundWatchSupervisor(source, launch, ("unused",))
        self.addCleanup(supervisor._shutdown)
        with patch.object(watch.subprocess, "Popen") as spawn:
            host = watch.ManagedHost(("example",), is_rollback=False, publish_grace_s=0.120)
            spawn.return_value.poll.return_value = None
            supervisor.active_host = host
            try:
                self.assertFalse(host.check_published(host.started_at + 0.119))
                self.assertAlmostEqual(supervisor.next_timeout(host.started_at + 0.119), 0.001)
                self.assertTrue(host.check_published(host.started_at + 0.121))
                self.assertIsNone(supervisor.next_timeout())
                spawn.return_value.poll.return_value = 7
                self.assertTrue(host.check_published(host.started_at + 0.124))
            finally:
                supervisor.active_host = None

    def test_explicit_readiness_file_never_uses_the_fallback_clock(self):
        root, _, _, _, _, _ = self.make_workspace()
        argv = ("example", "--promote-pointer", str(root / "missing.json"), "--bundle", str(root / "app"))
        with patch.object(watch.subprocess, "Popen") as spawn:
            host = watch.ManagedHost(argv, is_rollback=False, publish_grace_s=0.120)
            spawn.return_value.poll.return_value = None
            self.assertIsNone(host.grace_deadline)
            self.assertFalse(host.check_published(host.started_at + 5))

    def test_kqueue_watcher_tracks_only_allowed_paths_is_idle_without_polling_and_closes_fds(self):
        with tempfile.TemporaryDirectory() as tmp_raw:
            root = Path(os.path.realpath(tmp_raw))
            source = root / "ext"
            (source / "Sources" / "MyExtension" / "Sub").mkdir(parents=True)
            (source / "Sources" / "MyExtension" / "Sub" / "view.swift").write_text("struct V {}\n", encoding="utf-8")
            (source / "Sources" / "MyExtension" / "notes.txt").write_text("ignore\n", encoding="utf-8")
            (source / "Package.swift").write_text("// pkg\n", encoding="utf-8")
            (source / "playground.json").write_text("{}\n", encoding="utf-8")
            (source / ".build" / "cache").mkdir(parents=True)
            (source / ".build" / "cache" / "dep.swift").write_text("// dep\n", encoding="utf-8")
            (source / "Tests").mkdir()
            (source / "Tests" / "t.swift").write_text("// test\n", encoding="utf-8")
            ext_dir = root / "outside"
            ext_dir.mkdir()
            (ext_dir / "leak.swift").write_text("// leak\n", encoding="utf-8")
            os.symlink(ext_dir, source / "Sources" / "MyExtension" / "sym_dir")
            os.symlink(ext_dir / "leak.swift", source / "Sources" / "MyExtension" / "sym.swift")

            fd_before = len(os.listdir("/dev/fd"))
            watcher = watch.KqueueSourceWatcher(source)
            try:
                watched = watcher.watched_paths()
                expected = {
                    source,
                    source / "Package.swift",
                    source / "playground.json",
                    source / "Sources",
                    source / "Sources" / "MyExtension",
                    source / "Sources" / "MyExtension" / "Sub",
                    source / "Sources" / "MyExtension" / "Sub" / "view.swift",
                }
                self.assertEqual(watched, expected)
            finally:
                watcher.close()
            fd_after = len(os.listdir("/dev/fd"))
            self.assertEqual(fd_before, fd_after, "closing KqueueSourceWatcher must leak zero FDs")

            # Also verify root-level Swift files are watched when Sources/ does not exist.
            flat = root / "flat_ext"
            flat.mkdir()
            (flat / "root.swift").write_text("struct R {}\n", encoding="utf-8")
            (flat / "ignored.md").write_text("hi\n", encoding="utf-8")
            watcher2 = watch.KqueueSourceWatcher(flat)
            try:
                self.assertEqual(watcher2.watched_paths(), {flat, flat / "root.swift"})
            finally:
                watcher2.close()

    def test_supervisor_idle_timeout_is_none_and_shutdown_leaks_zero_fds(self):
        with tempfile.TemporaryDirectory() as tmp_raw:
            root = Path(os.path.realpath(tmp_raw))
            source = root / "ext"
            (source / "Sources" / "MyExtension").mkdir(parents=True)
            (source / "Sources" / "MyExtension" / "main.swift").write_text("let x = 1\n", encoding="utf-8")
            launch = root / "launch.json"

            fd_before = len(os.listdir("/dev/fd"))
            sup = watch.PlaygroundWatchSupervisor(source, launch, (sys.executable, "-c", "pass"))
            try:
                self.assertIsNone(sup.next_timeout(), "idle kqueue timeout must be None (no idle polling)")
                now = time.monotonic()
                sup.debounce_deadline = now + 0.2
                timeout = sup.next_timeout(now)
                self.assertIsNotNone(timeout)
                self.assertAlmostEqual(timeout, 0.2, places=6)
            finally:
                sup._shutdown()
            fd_after = len(os.listdir("/dev/fd"))
            self.assertEqual(fd_before, fd_after, "supervisor shutdown must leak zero FDs")


if __name__ == "__main__":
    unittest.main()
