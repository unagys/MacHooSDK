"""Run after swift build --product machoo-dev. Uses a private socket and disposable SwiftPM checkout."""

import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile
import time
import uuid

sdk = Path(__file__).resolve().parents[2]
cli = sdk / ".build/debug/machoo-dev"


def wait_for(read, timeout=45):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        result = read()
        if result:
            return result
        time.sleep(0.03)
    raise TimeoutError("No expected transition")


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def replace(path, text):
    staged = path.with_suffix(".new")
    staged.write_text(text)
    staged.replace(path)


def run_supervisor_session(
    *,
    root,
    package,
    source,
    shared,
    original,
    original_shared,
    env,
    server,
    sibling,
    children,
    mode,
    extra_args,
):
    replace(source, original)
    replace(shared / "value.swift", original_shared)
    log = root / f"session_{mode}.log"
    command = [
        str(cli),
        "dev",
        "--package",
        str(package),
        "--product",
        "ReloadProbe",
        "--watch",
        str(source.parent),
    ] + extra_args

    with log.open("wb") as stream:
        def contents():
            return log.read_text(errors="replace")

        def generation(number, label, shared_value, value, event="restored"):
            pattern = rf"Generation #{number} ready \(PID (\d+)\)"
            pid = int(wait_for(lambda: re.search(pattern, contents())).group(1))
            match = re.search(rf"{event} {pid} {label} {shared_value} {value} ([0-9.]+)", contents())
            assert match and alive(pid), (mode, number, pid, contents()[-1200:])
            assert "duplicate " not in contents(), (mode, "duplicate restore detected")
            assert server.poll() is None and sibling.poll() is None
            print(
                f"mode={mode} generation={number} host={server.pid} sibling={sibling.pid} pid={pid} state={value}",
                flush=True,
            )
            return pid, float(match.group(1))

        supervisor = subprocess.Popen(command, env=env, stdout=stream, stderr=stream)
        children.append(supervisor)
        try:
            pid, _ = generation(1, "initial", 1, 41, "activated")
            duplicate = subprocess.run(command, env=env, capture_output=True, text=True, timeout=8)
            assert duplicate.returncode != 0 and "Another development session" in duplicate.stderr
            # Removing @main must not leave the repaired single-file executable in top-level script mode.
            replace(source, "broken swift syntax\n")
            wait_for(lambda: "Previous generation running" in contents())
            assert alive(pid) and "Generation #2" not in contents()
            print(f"mode={mode} duplicate refused, failed compile retained original PID", flush=True)
            for number in [2, 3, 4]:
                saved = time.time()
                if number == 3:
                    replace(shared / "value.swift", "public let sharedValue = 2\n")
                else:
                    replace(source, original.replace('= "initial"', f'= "v{number}"'))
                old = pid
                pid, ready = generation(number, "v2" if number < 4 else "v4", 1 if number == 2 else 2, 40 + number)
                assert "'main' attribute cannot be used" not in contents()
                assert pid != old and not alive(old)
                stopped = float(re.search(rf"stopped {old} \S+ \d+ \d+ ([0-9.]+)", contents()).group(1))
                print(
                    f"mode={mode} save_to_restore={ready - saved:.3f}s interruption={ready - stopped:.3f}s",
                    flush=True,
                )
            replace(source, original.replace('= "initial"', '= "reject"'))
            wait_for(lambda: "Rolling back" in contents())
            old = pid
            pid, _ = generation(6, "v4", 2, 45)
            assert not alive(old)

            # Kill generation 6 unexpectedly after rollback.
            os.kill(pid, signal.SIGKILL)
            if mode == "legacy":
                # Default opt-out branch: no checkpoint exists, so crash restart stays cold (41).
                pid, _ = generation(7, "v4", 2, 41, "activated")
                assert f"restored {pid} " not in contents()
            else:
                # Opt-in checkpoint branch: generation 7 recovers generation 6's confirmed checkpoint (46),
                # and the next fixed save (v5) preserves it into generation 8 (47) without duplicate restores.
                pid, _ = generation(7, "v4", 2, 46, "restored")
                old = pid
                replace(source, original.replace('= "initial"', '= "v5"'))
                pid, _ = generation(8, "v5", 2, 47, "restored")
                assert pid != old and not alive(old)

                # Crash-loop guard: first crash after v5 recovers checkpoint (48), second consecutive crash
                # without a source change discards the checkpoint and falls back to a clean cold start (41).
                os.kill(pid, signal.SIGKILL)
                pid, _ = generation(9, "v5", 2, 48, "restored")
                os.kill(pid, signal.SIGKILL)
                pid, _ = generation(10, "v5", 2, 41, "activated")
                assert f"restored {pid} " not in contents()
                assert "Discarding checkpoint after repeated crash" in contents()

            supervisor.terminate()
            assert supervisor.wait(timeout=8) == 0
            wait_for(lambda: not alive(pid))
            assert server.poll() is None and sibling.poll() is None
            assert not (package / ".build").exists()
            print(f"mode={mode} rollback, crash restart, isolated scratch directory and teardown verified", flush=True)
        except BaseException:
            print(f"--- {mode} session log tail ---")
            print(contents()[-3000:])
            raise


def run(root):
    package = root / "Reload"
    shutil.copytree(Path(__file__).parent / "Reload", package, ignore=shutil.ignore_patterns(".build", ".swiftpm"))
    socket = root / "host.sock"
    feature = package / "Sources/ReloadProbe"
    shared = package / "Sources/Shared"
    source = feature / "probe.swift"
    original = source.read_text()
    original_shared = (shared / "value.swift").read_text()
    build = root / "cache"
    env = dict(
        os.environ,
        MACHOO_LOCAL_SDK=str(sdk),
        MACHOO_IPC_SOCKET=str(socket),
        MACHOO_BUILD_DIR=str(build),
        MACHOO_WATCH_PATHS=str(shared),
    )
    boot_log = root / "boot.log"
    children = []

    with boot_log.open("wb") as stream:
        def launch(arguments):
            child = subprocess.Popen(arguments, env=env, stdout=stream, stderr=stream)
            children.append(child)
            return child

        def boot_contents():
            return boot_log.read_text(errors="replace")

        try:
            subprocess.run(
                [
                    "swift",
                    "build",
                    "--package-path",
                    str(package),
                    "--scratch-path",
                    str(build),
                    "--product",
                    "ReloadProbe",
                    "--jobs",
                    "4",
                ],
                env=env,
                stdout=stream,
                stderr=stream,
                check=True,
                timeout=180,
            )
            binary = str(build / "debug/ReloadProbe")
            server = launch([binary, "--server"])
            wait_for(socket.exists)
            waiting = launch([binary, "--waiting"])
            wait_for(lambda: "waiting for power" in boot_contents())
            waiting.terminate()
            assert waiting.wait(timeout=3) == 0 and "activation cancelled" in boot_contents()
            print("termination cancelled a suspended activation", flush=True)
            sibling = launch([binary, "--sibling"])
            wait_for(lambda: f"activated {sibling.pid}" in boot_contents())

            # A rejected readiness marker must preserve the predecessor for rollback.
            ready = root / "occupied"
            ready.write_text("occupied")
            session = str(uuid.uuid4()).upper()
            for kind in ("handoff", "checkpoint"):
                handoff = root / "reload.json"
                checkpoint = root / "checkpoint.json"
                prior = handoff if kind == "handoff" else checkpoint
                payload = json.dumps(dict(
                    pluginID="dev.machoo.test.reload", generation=1, epoch=session,
                    capturedAt="2026-01-01T00:00:00Z", payload="LQ==", kind=kind, developmentSession=session
                ))
                prior.write_text(payload)
                prior.chmod(0o600)
                failed = subprocess.run(
                    [binary, "--reject-ready"],
                    env=dict(env, MACHOO_READY_FILE=str(ready), MACHOO_RELOAD_GENERATION="2",
                             MACHOO_DEVELOPMENT_SESSION=session, MACHOO_RELOAD_EPOCH=session,
                             MACHOO_PREDECESSOR="1", MACHOO_RELOAD_STATE_FILE=str(handoff),
                             MACHOO_RELOAD_CHECKPOINT_FILE=str(checkpoint), MACHOO_RELOAD_CHECKPOINT_REPLAY="1"),
                    stdout=stream, stderr=stream, timeout=15, check=True
                )
                assert failed.returncode == 0 and ready.read_text() == "occupied"
                assert prior.is_file(), kind
                restored = json.loads(prior.read_text())
                assert restored == json.loads(payload), (kind, restored)
                assert not (checkpoint if kind == "handoff" else handoff).exists(), kind
                prior.unlink()
                print(f"failed readiness retained {kind}", flush=True)

            # Branch 1: legacy default (no checkpoint recovery opt-in) preserves cold crash restart.
            run_supervisor_session(
                root=root,
                package=package,
                source=source,
                shared=shared,
                original=original,
                original_shared=original_shared,
                env=env,
                server=server,
                sibling=sibling,
                children=children,
                mode="legacy",
                extra_args=[],
            )

            # Branch 2: opt-in checkpoint recovery restores confirmed state after rollback+crash,
            # carries it across the next fixed save, and breaks repeated crash loops cleanly.
            run_supervisor_session(
                root=root,
                package=package,
                source=source,
                shared=shared,
                original=original,
                original_shared=original_shared,
                env=env,
                server=server,
                sibling=sibling,
                children=children,
                mode="checkpoint",
                extra_args=["--", "--checkpoint-recovery"],
            )
        except BaseException:
            print(boot_contents()[-3000:])
            raise
        finally:
            for child in reversed(children):
                if child.poll() is None:
                    child.terminate()
                    try:
                        child.wait(timeout=8)
                    except subprocess.TimeoutExpired:
                        child.kill()
                        child.wait()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="mh-", dir="/tmp") as directory:
        run(Path(directory))
