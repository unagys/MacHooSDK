#!/usr/bin/env python3
"""Reproducible macOS integration check for the native MacHooSDK project generator."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PIN, NAME, PLUGIN_ID, VERSION = "2.1.0", "HarborTile", "dev.example.harbor-tile", "1.2.3"
REVISION = "a71cbfa8fca9f6480acd3775133ffd202366b12d"
PROBE_SUITE, PROBE_TEST = "DiscoveryProbeSuite", "discoveryProbeSentinel"
FAIL_MARKER = "DISCOVERY_PROBE_INTENTIONAL_FAILURE"


def require(cond: bool, msg: str) -> None:
    if not cond:
        raise RuntimeError(msg)


def run_step(label: str, argv: list[str], cwd: Path, env: dict[str, str], expected_exit: int = 0):
    proc = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True, timeout=300)
    if proc.returncode != expected_exit:
        raise RuntimeError(
            f"{label}: expected exit {expected_exit}, got {proc.returncode}\n{proc.stdout}\n{proc.stderr}"
        )
    return proc


def json_report(output: str, label: str) -> dict:
    for line in reversed(output.splitlines()):
        s = line.strip()
        if s.startswith("{") and s.endswith("}"):
            data = json.loads(s)
            require(isinstance(data, dict), f"{label} JSON line must be an object")
            return data
    raise RuntimeError(f"{label} emitted no JSON report line:\n{output.strip()}")


def probe_source(expected: int, fail: bool) -> str:
    msg = f', "{FAIL_MARKER}"' if fail else ""
    return (
        f'import Testing\n@testable import {NAME}Extension\n'
        f'@Suite("{PROBE_SUITE}")\n@MainActor\nstruct DiscoveryProbeTests {{\n'
        f'    @Test("{PROBE_TEST}")\n    func {PROBE_TEST}() {{\n'
        f'        let state = {NAME}State()\n        #expect(state.count == {expected}{msg})\n    }}\n}}\n'
    )


def prepare_env(local_sdk: str | None) -> tuple[dict[str, str], str]:
    overrides = ("MACHOO_LOCAL_SDK", "MACHOO_DEV_STATE_DIR", "MACHOO_DEV_WATCH_DIR")
    env = {k: v for k, v in os.environ.items() if k not in overrides}
    raw = (local_sdk if local_sdk is not None else os.environ.get("MACHOO_LOCAL_SDK", "")).strip()
    if not raw:
        return env, f"public:{PIN}"
    sdk = Path(raw).resolve()
    require((sdk / "Package.swift").is_file(), f"Invalid local SDK override (missing Package.swift): {sdk}")
    env["MACHOO_LOCAL_SDK"] = str(sdk)
    return env, f"local:{sdk}"


def check_report(rep: dict, label: str, *, restored: bool, before: int, after: int, state_file: Path | None) -> None:
    actual = rep.get("stateFile")
    require(
        rep.get("ok") is True and rep.get("pluginID") == PLUGIN_ID and rep.get("storageMode") == "file"
        and rep.get("restoredFromStorage") is restored and rep.get("countBefore") == before
        and rep.get("count") == after and rep.get("settingsStep") == 2 and rep.get("settingsLabel") == f"{NAME} Dev"
        and isinstance(actual, str) and (state_file is None or Path(actual).resolve() == state_file.resolve()),
        f"Unexpected {label} report: {rep}",
    )


def verify(local_sdk: str | None = None) -> dict[str, object]:
    create_py = Path(__file__).resolve().parent / "create.py"
    require(create_py.is_file(), f"Missing generator script: {create_py}")
    env, sdk_mode = prepare_env(local_sdk)

    with tempfile.TemporaryDirectory(prefix="machoo native check ") as tmp_raw:
        root = Path(tmp_raw).resolve()
        proj = root / "Space Project" / NAME
        args = [sys.executable, str(create_py), "--name", NAME, "--id", PLUGIN_ID,
                "--version", VERSION, "--output", str(proj)]
        created = json.loads(run_step("create", args, root, env).stdout)
        require(created.get("ok") is True and created.get("descriptor", {}).get("id") == PLUGIN_ID,
                f"Bad create output: {created}")

        dev_py = proj / "scripts" / "dev.py"
        run_step("dev build", [sys.executable, str(dev_py), "build"], proj, env)
        if sdk_mode.startswith("public:"):
            resolved = proj / "Package.resolved"
            require(resolved.is_file(), f"Missing Package.resolved at {resolved}")
            pins = json.loads(resolved.read_text(encoding="utf-8")).get("pins", [])
            require(
                len(pins) == 1 and pins[0].get("identity") == "machoosdk"
                and pins[0].get("kind") == "remoteSourceControl"
                and pins[0].get("location", "").removesuffix(".git") == "https://github.com/unagys/MacHooSDK"
                and pins[0].get("state", {}).get("version") == PIN
                and pins[0].get("state", {}).get("revision") == REVISION,
                f"Unexpected MacHooSDK pin: {pins}",
            )
        else:
            graph = run_step("local dependency", ["swift", "package", "show-dependencies", "--format", "json"],
                             proj, env)
            direct = json.loads(graph.stdout).get("dependencies", [])
            require(len(direct) == 1 and Path(direct[0]["path"]).resolve() == Path(env["MACHOO_LOCAL_SDK"]),
                    "Generated package did not use the requested local checkout")

        tests = proj / "Tests" / f"{NAME}Tests"
        shutil.copyfile(create_py.parents[1] / "Examples/service_lifecycle.swift", tests / "service_lifecycle.swift")
        test_cmd = [sys.executable, str(dev_py), "test"]
        base = run_step("dev test", test_cmd, proj, env)
        base_out = f"{base.stdout}\n{base.stderr}"
        for suite in (f"{NAME} Extension Tests", "Service Lifecycle Example (Simulated)"):
            require(f'Suite "{suite}" passed' in base_out, f"Missing suite {suite}:\n{base_out}")

        chk = json_report(run_step("dev check", [sys.executable, str(dev_py), "check"], proj, env).stdout, "dev check")
        check_report(chk, "dev check", restored=False, before=0, after=2, state_file=None)
        require(not (proj / ".machoo-dev").exists() and not Path(chk["stateFile"]).exists(),
                "dev check was not disposable")

        binary = proj / ".build" / "debug" / f"{NAME}Harness"
        require(binary.is_file() and os.access(binary, os.X_OK), f"Missing built harness binary: {binary}")
        state_dir = root / "state dir"
        state_dir.mkdir()
        state_file, state_env = state_dir / "settings.json", dict(env, MACHOO_DEV_STATE_DIR=str(state_dir))

        r1 = json_report(run_step("headless 1", [str(binary), "--headless"], proj, state_env).stdout, "headless 1")
        check_report(r1, "headless 1", restored=False, before=0, after=2, state_file=state_file)
        bytes_r1 = state_file.read_bytes()
        env1 = json.loads(bytes_r1.decode("utf-8"))
        require(env1.get("schemaVersion") == 1 and env1.get("pluginID") == PLUGIN_ID
                and {"settings", "count"} <= env1.get("entriesBase64", {}).keys(),
                f"Unexpected persisted state: {env1}")

        r2 = json_report(run_step("headless 2", [str(binary), "--headless"], proj, state_env).stdout, "headless 2")
        check_report(r2, "headless 2", restored=True, before=2, after=4, state_file=state_file)
        require(state_file.read_bytes() != bytes_r1, "Headless run 2 did not persist updated action state")

        probe = tests / "discovery_probe.tests.swift"
        probe.write_text(probe_source(999, fail=True), encoding="utf-8")
        fail_p = run_step("discovery fail", test_cmd, proj, env, expected_exit=1)
        fail_out = f"{fail_p.stdout}\n{fail_p.stderr}"
        for needle in (FAIL_MARKER, f'Test "{PROBE_TEST}" failed', f'Suite "{PROBE_SUITE}" failed',
                       f'Suite "{NAME} Extension Tests" passed', "with 1 issue."):
            require(needle in fail_out, f"Discovery failure missing {needle!r}:\n{fail_out.strip()}")

        probe.write_text(probe_source(0, fail=False), encoding="utf-8")
        pass_p = run_step("discovery pass", test_cmd, proj, env)
        pass_out = f"{pass_p.stdout}\n{pass_p.stderr}"
        for needle in (f'Test "{PROBE_TEST}" passed', f'Suite "{PROBE_SUITE}" passed',
                       f'Suite "{NAME} Extension Tests" passed'):
            require(needle in pass_out, f"Discovery pass missing {needle!r}:\n{pass_out.strip()}")
        require(FAIL_MARKER not in pass_out, "Failure marker lingered in passing discovery output")

        for label, payload, token in (
            ("malformed", b"{not valid json\n", "corrupt"),
            ("wrong-owner", json.dumps(dict(env1, pluginID="dev.example.other-owner")).encode(), "does not match"),
            ("future-schema", json.dumps(dict(env1, schemaVersion=999)).encode(), "schemaVersion 999"),
        ):
            cdir = root / f"refuse {label}"
            cdir.mkdir()
            cfile = cdir / "settings.json"
            cfile.write_bytes(payload)
            bad = run_step(f"refuse {label}", [str(binary), "--headless"], proj,
                           dict(env, MACHOO_DEV_STATE_DIR=str(cdir)), expected_exit=1)
            combined = f"{bad.stdout}\n{bad.stderr}"
            require(token.lower() in combined.lower(), f"Refusal '{label}' missed '{token}':\n{combined.strip()}")
            require(cfile.read_bytes() == payload and list(cdir.iterdir()) == [cfile],
                    f"Refusal '{label}' clobbered state directory")

    return {"ok": True, "sdk": sdk_mode, "project": NAME, "pluginID": PLUGIN_ID}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local-sdk", help="Select a checkout instead of MACHOO_LOCAL_SDK. Use '' for the public pin.")
    args = parser.parse_args(argv)
    try:
        print(json.dumps(verify(args.local_sdk), indent=2, sort_keys=True))
    except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as exc:
        sys.stderr.write(f"verify_project.py failed: {exc}\n")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
