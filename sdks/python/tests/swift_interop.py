"""Exercise both thin clients against a running Swift simulator, without touching the host."""

import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import select
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(root / "sdks/python"))
import machoo_sdk as ui


@contextmanager
def simulator(binary: Path):
    with tempfile.TemporaryDirectory(prefix="mh-interop-", dir="/tmp") as temporary:
        endpoint = Path(temporary) / "sim.sock"
        child = subprocess.Popen(
            [str(binary.resolve(strict=True)), "--headless", "--socket", str(endpoint)],
            stdout=subprocess.PIPE, text=True,
        )
        try:
            if not select.select([child.stdout], [], [], 10)[0]:
                raise TimeoutError("Simulator readiness timed out")
            line = child.stdout.readline()
            if str(endpoint) not in line or not endpoint.is_socket():
                raise RuntimeError(f"Simulator failed before readiness: {line}")
            yield str(endpoint)
        finally:
            if child.poll() is None:
                child.terminate()
            try:
                result = child.wait(timeout=5)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
                raise
            child.stdout.close()
            assert result == 0 and not endpoint.exists(), (result, endpoint)


def binding_nodes():
    for name, builder in (
        (ui.TEXT_SOURCES, ui.bound_text), (ui.IMAGE_SOURCES, ui.bound_image),
        (ui.SYMBOL_SOURCES, ui.bound_symbol), (ui.PROGRESS_SOURCES, ui.bound_progress),
        (ui.LIST_SOURCES, ui.bound_list),
    ):
        for field in name:
            yield builder(field)
    for command in ui.NATIVE_ACTIONS:
        yield ui.bound_action(command, "Control")
    for control in ui.NATIVE_TOGGLES:
        yield ui.bound_toggle(control, "Toggle")
    for condition in ui.SIMPLE_CONDITIONS:
        yield ui.bound_when(condition, ui.divider())
    for domain in ui.BINDING_DOMAINS:
        for state in ui.BINDING_STATUSES:
            yield ui.bound_when(ui.status_condition(domain, state), ui.divider())


def exercise(endpoint: str, version: str):
    modern = version == "1.8.0"
    grants = ["ipc", "expandedPanel"]
    if modern:
        grants += ["mediaRead", "mediaControl", "weather", "systemEvents", "activeApp",
                   "calendar", "devices", "systemStats"]

    def accepted(reply):
        assert reply["protocolVersion"] == version, reply
        assert reply["type"] == "ack" and reply["payload"]["accepted"], reply

    nodes = list(binding_nodes()) if modern else []
    client = ui.MacHooClient(
        "dev.machoo.interop.python", "Python interop", permissions=grants,
        socket_path=endpoint, protocol_version=version, report_permissions=modern,
    )
    try:
        accepted(client.connect())
        if modern:
            assert client.granted_permissions == frozenset(grants), client.granted_permissions
            for node in nodes:
                accepted(client.upsert_surface("status", "expandedPanel", "Status", node))
        else:
            try:
                client.upsert_surface("status", "expandedPanel", "Status", ui.bound_text("musicTitle"))
            except ValueError:
                pass
            else:
                raise AssertionError("Legacy client published a wire 1.8 binding")
        accepted(client.upsert_surface("status", "expandedPanel", "Status", ui.keyed("item", ui.text("Initial"))))
        replacement = ui.bound_text("musicTitle") if modern else ui.text("Updated")
        accepted(client.patch_surface("status", "expandedPanel", [("item", replacement)]))
        accepted(client.dismiss_surface("status", "expandedPanel"))
    finally:
        client.close()
    assert client.granted_permissions is None
    node_result = subprocess.run(
        ["node", str(root / "sdks/typescript/test/swift_interop.mjs"), endpoint, version],
        check=True, stdout=subprocess.PIPE, text=True, timeout=30,
    )
    canonical = lambda items: sorted(json.dumps(item, sort_keys=True) for item in items)
    assert canonical(json.loads(node_result.stdout)) == canonical(nodes)
    print(f"Swift accepted Python and Node wire {version}, {len(nodes)} identical binding nodes plus keyed edits.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", type=Path, default=root / ".build/debug/machoo-sim")
    parser.add_argument("--legacy-simulator", type=Path)
    args = parser.parse_args()
    if not __debug__:
        raise RuntimeError("Integration assertions must remain enabled")
    with simulator(args.simulator) as socket_path:
        exercise(socket_path, "1.8.0")
        exercise(socket_path, "1.7.0")
    if args.legacy_simulator:
        with simulator(args.legacy_simulator) as socket_path:
            exercise(socket_path, "1.7.0")
