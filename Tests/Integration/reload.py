"""Run after swift build --product machoo-dev. Uses a private socket and disposable SwiftPM checkout."""

import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile
import time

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


def run(root):
    package = root / "Reload"
    shutil.copytree(Path(__file__).parent / "Reload", package, ignore=shutil.ignore_patterns(".build", ".swiftpm"))
    socket = root / "host.sock"
    feature = package / "Sources/ReloadProbe"
    shared = package / "Sources/Shared"
    source = feature / "probe.swift"
    original = source.read_text()
    build = root / "cache"
    env = dict(os.environ, MACHOO_LOCAL_SDK=str(sdk), MACHOO_IPC_SOCKET=str(socket),
               MACHOO_BUILD_DIR=str(build), MACHOO_WATCH_PATHS=str(shared))
    command = [str(cli), "dev", "--package", str(package), "--product", "ReloadProbe", "--watch", str(feature)]
    log = root / "session.log"
    children = []

    with log.open("wb") as stream:
        def launch(arguments):
            child = subprocess.Popen(arguments, env=env, stdout=stream, stderr=stream)
            children.append(child)
            return child

        def contents():
            return log.read_text(errors="replace")

        def generation(number, label, shared_value, value, event="restored"):
            pattern = rf"Generation #{number} ready \(PID (\d+)\)"
            pid = int(wait_for(lambda: re.search(pattern, contents())).group(1))
            match = re.search(rf"{event} {pid} {label} {shared_value} {value} ([0-9.]+)", contents())
            assert match and alive(pid), (number, pid)
            assert "duplicate " not in contents()
            assert server.poll() is None and sibling.poll() is None
            print(f"generation={number} host={server.pid} sibling={sibling.pid} pid={pid} state={value}", flush=True)
            return pid, float(match.group(1))

        try:
            subprocess.run(["swift", "build", "--package-path", str(package), "--scratch-path", str(build),
                            "--product", "ReloadProbe", "--jobs", "4"], env=env, stdout=stream, stderr=stream,
                           check=True, timeout=180)
            binary = str(build / "debug/ReloadProbe")
            server = launch([binary, "--server"])
            wait_for(socket.exists)
            waiting = launch([binary, "--waiting"])
            wait_for(lambda: "waiting for power" in contents())
            waiting.terminate()
            assert waiting.wait(timeout=3) == 0 and "activation cancelled" in contents()
            print("termination cancelled a suspended activation", flush=True)
            sibling = launch([binary, "--sibling"])
            wait_for(lambda: f"activated {sibling.pid}" in contents())
            supervisor = launch(command)
            pid, _ = generation(1, "initial", 1, 41, "activated")
            duplicate = subprocess.run(command, env=env, capture_output=True, text=True, timeout=8)
            assert duplicate.returncode != 0 and "Another development session" in duplicate.stderr
            # Removing @main must not leave the repaired single-file executable in top-level script mode.
            replace(source, "broken swift syntax\n")
            wait_for(lambda: "Previous generation running" in contents())
            assert alive(pid) and "Generation #2" not in contents()
            print("duplicate refused, failed compile retained original PID", flush=True)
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
                print(f"save_to_restore={ready - saved:.3f}s interruption={ready - stopped:.3f}s", flush=True)
            replace(source, original.replace('= "initial"', '= "reject"'))
            wait_for(lambda: "Rolling back" in contents())
            old = pid
            pid, _ = generation(6, "v4", 2, 45)
            assert not alive(old)
            os.kill(pid, signal.SIGKILL)
            pid, _ = generation(7, "v4", 2, 41, "activated")
            supervisor.terminate()
            assert supervisor.wait(timeout=8) == 0
            wait_for(lambda: not alive(pid))
            assert server.poll() is None and sibling.poll() is None
            assert not (package / ".build").exists()
            print("rollback, crash restart, isolated scratch directory and teardown verified", flush=True)
        except BaseException:
            print(contents()[-3000:])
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
