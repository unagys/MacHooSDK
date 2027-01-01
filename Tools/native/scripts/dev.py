#!/usr/bin/env python3
"""Run one generated Swift package independently of a product host."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import time


def project(root):
    entry = json.loads((root / "playground.json").read_text(encoding="utf-8"))
    name = entry.get("name") if isinstance(entry, dict) else None
    if (not isinstance(name, str) or not re.fullmatch(r"[A-Z][A-Za-z0-9]{1,47}", name)
            or entry.get("target") != name + "Extension"
            or not (root / "Sources" / (name + "Extension")).is_dir()):
        raise ValueError("Check the generated name, target and Sources folder in playground.json.")
    return name


def build(root, product):
    started = time.monotonic()
    subprocess.run(["swift", "build", "--product", product], cwd=root, check=True)
    binary = root / ".build" / "debug" / product
    if not binary.is_file() or not os.access(binary, os.X_OK):
        raise ValueError(f"Cannot find the Debug executable at {binary}. Check the package products.")
    print(f"{product} built in {time.monotonic() - started:.2f}s", flush=True)
    return binary


def prepare(root, product, session):
    binary = build(root, product)
    # Keep the running image independent of the next SwiftPM link, including when a new build fails.
    candidate = Path(tempfile.mkdtemp(prefix="candidate-", dir=session)) / product
    try:
        shutil.copy2(binary, candidate)
        for bundle in binary.parent.glob("*.bundle"):
            shutil.copytree(bundle, candidate.parent / bundle.name)
        (session / "launch.json").write_text(json.dumps([str(candidate), "--watch-stdin"]), encoding="utf-8")
    except OSError:
        shutil.rmtree(candidate.parent)
        raise


def snapshot_cleanup(session):
    """Retire only snapshots this session launched after the previous child has exited."""
    owned = set()

    def keep(current, fallback):
        path = Path(current[0]).parent
        if path.parent == session and path.name.startswith("candidate-"):
            owned.add(path)
        live = {Path(argv[0]).parent for argv in (current, fallback) if argv}
        for old in owned - live:
            if old.is_dir() and not old.is_symlink():
                shutil.rmtree(old)
            owned.remove(old)

    return keep


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["build", "test", "run", "check", "watch"])
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    name = project(root)
    product = name + "Harness"
    if args.command == "build":
        return subprocess.call(["swift", "build", "--target", name + "Extension"], cwd=root)
    if args.command == "test":
        # Scope by module so a renamed suite or new model test still runs after a rewrite.
        return subprocess.call(["swift", "test", "--filter", f"^{name}Tests[.]"], cwd=root)
    if args.command == "check":
        # A smoke run must not change the developer's saved preferences.
        with tempfile.TemporaryDirectory() as state:
            return subprocess.call([build(root, product), "--headless"], cwd=root,
                                   env=dict(os.environ, MACHOO_DEV_STATE_DIR=state))

    state = root / ".machoo-dev"
    if state.is_symlink():
        raise ValueError("Expected a project-local .machoo-dev directory.")
    state.mkdir(mode=0o700, exist_ok=True)
    os.environ["MACHOO_DEV_STATE_DIR"] = str(state)
    with (state / "session.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("A session is already running for this project. Close it before restarting.")
        if args.command == "run":
            return subprocess.call([build(root, product)], cwd=root)

        with tempfile.TemporaryDirectory(prefix="watch-", dir=state) as session:
            from watch import PlaygroundWatchSupervisor
            os.environ["MACHOO_DEV_WATCH_DIR"] = session
            script = Path(__file__).resolve()
            return PlaygroundWatchSupervisor(
                source_root=root, launch_file=Path(session) / "launch.json",
                prepare_argv=(sys.executable, str(script), "_prepare", session),
                on_launch=snapshot_cleanup(Path(session)),
            ).run()


if __name__ == "__main__":
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "_prepare":
            folder = Path(__file__).resolve().parents[1]
            session_dir = Path(sys.argv[2]).resolve(strict=True)
            if session_dir.parent != folder / ".machoo-dev" or not session_dir.name.startswith("watch-"):
                raise ValueError("Invalid watch workspace.")
            prepare(folder, project(folder) + "Harness", session_dir)
        else:
            sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(f"dev.py: {error}")
