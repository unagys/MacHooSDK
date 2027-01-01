"""Cross-language wire 1.8.0 binding, schema, permission, and legacy-version tests."""

from __future__ import annotations

import base64
import json
import math
import os
from pathlib import Path
import re
import socket
import tempfile
import threading
import unittest
from typing import Any

from machoo_sdk import (
    BINDING_DOMAINS,
    BINDING_STATUSES,
    IMAGE_SOURCES,
    LIST_SOURCES,
    NATIVE_ACTIONS,
    NATIVE_TOGGLES,
    PROGRESS_SOURCES,
    PROTOCOL_VERSION,
    SIMPLE_CONDITIONS,
    SYMBOL_SOURCES,
    TEXT_SOURCES,
    BindingRequirements,
    MacHooClient,
    MacHooWireError,
    PermissionReport,
    ProtocolVersion,
    apply_patches,
    binding,
    bound_action,
    bound_enabled,
    bound_image,
    bound_list,
    bound_progress,
    bound_symbol,
    bound_text,
    bound_tint,
    bound_toggle,
    bound_when,
    color_token,
    condition,
    custom_color,
    decode_host_event_data,
    default_additional_events,
    divider,
    is_compatible_protocol_version,
    is_host_event_allowed,
    keyed,
    normalize_host_event_kind,
    normalize_wire_error_code,
    parse_protocol_version,
    presentation,
    status_condition,
    text,
    timed_lyrics,
    validate_handshake_payload,
    validate_node,
    validated_binding_requirements,
    vstack,
)

SCHEMA_PATH = Path(__file__).resolve().parents[3] / "schemas" / "wire-protocol-v2.schema.json"


def _resolve_ref(root: dict[str, Any], ref: str) -> dict[str, Any]:
    if not ref.startswith("#/"):
        raise AssertionError(f"Unsupported external ref: {ref}")
    target: Any = root
    for part in ref[2:].split("/"):
        target = target[part]
    return target


def _json_equal(lhs: Any, rhs: Any) -> bool:
    if isinstance(lhs, bool) or isinstance(rhs, bool):
        return type(lhs) is type(rhs) and lhs == rhs
    if isinstance(lhs, (int, float)) and isinstance(rhs, (int, float)):
        return lhs == rhs
    if type(lhs) is not type(rhs):
        return False
    if isinstance(lhs, list):
        return len(lhs) == len(rhs) and all(_json_equal(a, b) for a, b in zip(lhs, rhs))
    if isinstance(lhs, dict):
        return lhs.keys() == rhs.keys() and all(_json_equal(lhs[k], rhs[k]) for k in lhs)
    return lhs == rhs


def _matches_schema(instance: Any, schema: dict[str, Any], root: dict[str, Any]) -> list[str]:
    """Zero-dependency Draft 2020-12 validator covering every keyword used in wire-protocol-v2.schema.json."""
    errors: list[str] = []
    if "$ref" in schema:
        return _matches_schema(instance, _resolve_ref(root, schema["$ref"]), root)

    expected_type = schema.get("type")
    if expected_type is not None:
        if expected_type == "object" and not isinstance(instance, dict):
            return [f"expected object, got {type(instance).__name__}"]
        if expected_type == "array" and not isinstance(instance, list):
            return [f"expected array, got {type(instance).__name__}"]
        if expected_type == "string" and not isinstance(instance, str):
            return [f"expected string, got {type(instance).__name__}"]
        if expected_type == "boolean" and not isinstance(instance, bool):
            return [f"expected boolean, got {type(instance).__name__}"]
        if expected_type == "integer" and (isinstance(instance, bool) or not isinstance(instance, int)):
            return [f"expected integer, got {type(instance).__name__}"]
        if expected_type == "number" and (
            isinstance(instance, bool) or not isinstance(instance, (int, float)) or not math.isfinite(instance)
        ):
            return [f"expected number, got {type(instance).__name__}"]

    if "const" in schema and instance != schema["const"]:
        errors.append(f"expected const {schema['const']!r}, got {instance!r}")
    if "enum" in schema and instance not in schema["enum"]:
        errors.append(f"value {instance!r} not in enum")

    if isinstance(instance, str):
        if "minLength" in schema and len(instance) < schema["minLength"]:
            errors.append(f"string length {len(instance)} < {schema['minLength']}")
        if "maxLength" in schema and len(instance) > schema["maxLength"]:
            errors.append(f"string length {len(instance)} > {schema['maxLength']}")
        if "pattern" in schema and re.search(schema["pattern"], instance) is None:
            errors.append(f"string {instance!r} did not match {schema['pattern']}")

    if not isinstance(instance, bool) and isinstance(instance, (int, float)):
        if "minimum" in schema and instance < schema["minimum"]:
            errors.append(f"number {instance} < {schema['minimum']}")
        if "maximum" in schema and instance > schema["maximum"]:
            errors.append(f"number {instance} > {schema['maximum']}")

    if isinstance(instance, list):
        if "minItems" in schema and len(instance) < schema["minItems"]:
            errors.append(f"array length {len(instance)} < {schema['minItems']}")
        if "maxItems" in schema and len(instance) > schema["maxItems"]:
            errors.append(f"array length {len(instance)} > {schema['maxItems']}")
        if schema.get("uniqueItems") is True:
            seen: list[Any] = []
            for idx, item in enumerate(instance):
                if any(_json_equal(item, prev) for prev in seen):
                    errors.append(f"[{idx}]: duplicate array item")
                else:
                    seen.append(item)
        if "items" in schema:
            for idx, item in enumerate(instance):
                for err in _matches_schema(item, schema["items"], root):
                    errors.append(f"[{idx}]: {err}")

    if isinstance(instance, dict):
        if "maxProperties" in schema and len(instance) > schema["maxProperties"]:
            errors.append(f"object has {len(instance)} > {schema['maxProperties']} properties")
        for req in schema.get("required", ()):
            if req not in instance:
                errors.append(f"missing required property '{req}'")
        for prop, reqs in schema.get("dependentRequired", {}).items():
            if prop in instance:
                for req in reqs:
                    if req not in instance:
                        errors.append(f"property '{prop}' requires '{req}'")
        props = schema.get("properties", {})
        addl = schema.get("additionalProperties", True)
        for key, val in instance.items():
            if key in props:
                for err in _matches_schema(val, props[key], root):
                    errors.append(f".{key}: {err}")
            elif addl is False:
                errors.append(f"unexpected additional property '{key}'")
            elif isinstance(addl, dict):
                for err in _matches_schema(val, addl, root):
                    errors.append(f".{key}: {err}")

    if "allOf" in schema:
        for sub in schema["allOf"]:
            errors.extend(_matches_schema(instance, sub, root))

    if "anyOf" in schema:
        if not any(not _matches_schema(instance, sub, root) for sub in schema["anyOf"]):
            errors.append("value matched none of anyOf branches")

    if "oneOf" in schema:
        matches = sum(1 for sub in schema["oneOf"] if not _matches_schema(instance, sub, root))
        if matches != 1:
            errors.append(f"expected exactly 1 oneOf match, got {matches}")

    if "not" in schema:
        if not _matches_schema(instance, schema["not"], root):
            errors.append("value matched forbidden 'not' schema")

    if "if" in schema:
        if not _matches_schema(instance, schema["if"], root):
            if "then" in schema:
                errors.extend(_matches_schema(instance, schema["then"], root))
        elif "else" in schema:
            errors.extend(_matches_schema(instance, schema["else"], root))

    return errors


def _b64_json(value: Any) -> str:
    return base64.b64encode(json.dumps(value, separators=(",", ":")).encode("utf-8")).decode("ascii")


class PythonWire18BindingsTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        with open(SCHEMA_PATH, "r", encoding="utf-8") as fh:
            cls.schema = json.load(fh)

    def test_protocol_version_is_1_8_0_and_compatibility_rules_match_swift(self) -> None:
        self.assertEqual(PROTOCOL_VERSION, "1.8.0")
        host_1_8 = ProtocolVersion.parse("1.8.0")
        host_1_7 = ProtocolVersion.parse("1.7.0")

        for version in ("1.0.0", "1.5.0", "1.6.0", "1.7.0", "1.8.0", "1.8.9"):
            self.assertTrue(is_compatible_protocol_version(version, host_1_8))
        for version in ("1.9.0", "2.0.0", "0.9.0"):
            self.assertFalse(is_compatible_protocol_version(version, host_1_8))

        self.assertTrue(is_compatible_protocol_version("1.7.0", host_1_7))
        self.assertTrue(is_compatible_protocol_version("1.6.5", host_1_7))
        self.assertFalse(is_compatible_protocol_version("1.8.0", host_1_7))

        for malformed in ("01.0.0", "1.0", "1.8.0-beta.1", "+1.8.0", "1..0", "invalid", "1.8.0.0"):
            with self.assertRaises(ValueError):
                parse_protocol_version(malformed)

    def test_exact_swift_synthesized_codable_wire_shape_and_round_trip(self) -> None:
        expected_json = (
            '{"binding":{"spec":{"text":{"source":"musicTitle","style":"body",'
            '"weight":"regular","color":{"primary":{}},"lineLimit":1}}}}'
        )
        built = bound_text("musicTitle")
        self.assertEqual(built, json.loads(expected_json))
        self.assertEqual(
            validated_binding_requirements(built),
            BindingRequirements(domains=frozenset({"mediaRead"}), requires_media_control=False),
        )

        # Round-trip every closed selector across all 7 binding domains and 4 statuses.
        nodes: list[dict[str, Any]] = []
        nodes.extend(bound_text(src) for src in sorted(TEXT_SOURCES))
        nodes.extend(bound_image(src) for src in sorted(IMAGE_SOURCES))
        nodes.extend(bound_symbol(src) for src in sorted(SYMBOL_SOURCES))
        nodes.extend(bound_progress(src) for src in sorted(PROGRESS_SOURCES))
        nodes.extend(bound_list(src) for src in sorted(LIST_SOURCES))
        nodes.extend(bound_action(cmd, "Control") for cmd in sorted(NATIVE_ACTIONS))
        nodes.extend(bound_toggle(ctrl, "Toggle") for ctrl in sorted(NATIVE_TOGGLES))
        for simple in sorted(SIMPLE_CONDITIONS):
            nodes.append(bound_when(simple, divider()))
        for domain in sorted(BINDING_DOMAINS):
            for state in sorted(BINDING_STATUSES):
                nodes.append(bound_when(status_condition(domain, state), divider()))

        for node in nodes:
            wire = json.dumps(node, separators=(",", ":"))
            decoded = json.loads(wire)
            self.assertEqual(decoded, node)
            reqs = validated_binding_requirements(decoded)
            self.assertEqual(len(reqs.domains), 1)
            envelope = {
                "protocolVersion": "1.8.0",
                "requestID": "req-rt",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "surface.upsert",
                "payload": {
                    "pluginID": "dev.machoo.example.bindings",
                    "surfaceID": "panel",
                    "kind": "expandedPanel",
                    "title": "Bindings",
                    "cameraCutoutLayout": "belowCamera",
                    "acceptsFileDrops": False,
                    "acceptedFileTypes": [],
                    "node": decoded,
                    "metadata": {},
                },
            }
            self.assertEqual(_matches_schema(envelope, self.schema, self.schema), [])

    def test_cross_branch_requirements_and_atomic_keyed_patching(self) -> None:
        song = vstack(
            [
                bound_image("musicArtwork"),
                bound_text("musicTitle", style="headline"),
                bound_progress("playback"),
                bound_tint(
                    "favorite",
                    bound_enabled("playing", bound_action("playPause", "Play or pause")),
                    active="positive",
                ),
            ]
        )
        tree = bound_when(
            "charging",
            keyed("location", bound_text("weatherLocation")),
            alternate=keyed("transport", song),
        )
        reqs = validated_binding_requirements(tree)
        self.assertEqual(reqs.domains, frozenset({"systemEvents", "mediaRead", "weather"}))
        self.assertTrue(reqs.requires_media_control)

        replaced = apply_patches(
            tree,
            [
                ("location", bound_text("cpuPercentage")),
                ("transport", bound_image("activeAppIcon")),
            ],
        )
        updated = validated_binding_requirements(replaced)
        self.assertEqual(updated.domains, frozenset({"systemEvents", "systemStats", "activeApp"}))
        self.assertFalse(updated.requires_media_control)

        # Redundant outer keyed wrapper with matching ID is stripped cleanly.
        stripped = apply_patches(tree, [("location", keyed("location", bound_text("memoryPercentage")))])
        self.assertEqual(
            stripped["binding"]["content"]["keyed"]["child"],
            bound_text("memoryPercentage"),
        )

        # Duplicate keyed ID introduced across branches must be rejected.
        with self.assertRaises(ValueError):
            apply_patches(tree, [("transport", keyed("location", divider()))])

    def test_negative_binding_validation_matches_swift_limits(self) -> None:
        row = bound_list("devices", limit=16)
        # 7 * (1 + 16) + 1 vstack = 120 <= 128 passes.
        validate_node(vstack([row] * 7))

        invalid_trees: list[dict[str, Any]] = [
            {"binding": {"spec": {"when": {"condition": {"charging": {}}}}}},
            {
                "binding": {
                    "spec": {"enabled": {"condition": {"playing": {}}}},
                    "content": divider(),
                    "alternate": divider(),
                }
            },
            {"binding": {"spec": {"list": {"source": "calendar", "limit": 0}}}},
            {"binding": {"spec": {"list": {"source": "queue", "limit": 17}}}},
            {"binding": {"spec": {"list": {"source": "queue", "limit": True}}}},
            {"binding": {"spec": {"action": {"command": "playPause", "title": "   "}}}},
            {"binding": {"spec": {"action": {"command": "openURL", "title": "Open"}}}},
            {"binding": {"spec": {"toggle": {"control": "shuffle", "title": "é" * 65}}}},
            {"binding": {"spec": {"progress": {"source": "cpu", "color": {"accent": {}}}}, "content": divider()}},
            {"binding": {"spec": {"symbol": {"source": "weather", "size": math.nan, "color": {"primary": {}}}}}},
            {
                "binding": {
                    "spec": {
                        "symbol": {"source": "battery", "size": 16, "color": {"custom": {"hex": "yellow"}}}
                    }
                }
            },
            {"binding": {"spec": {"image": {"source": "activeAppIcon", "size": math.inf, "cornerRadius": 8}}}},
            {"binding": {"spec": {"image": {"source": "musicArtwork", "size": 48, "cornerRadius": -1}}}},
            {
                "binding": {
                    "spec": {
                        "text": {
                            "source": "musicTitle",
                            "style": "body",
                            "weight": "regular",
                            "color": {"primary": {}},
                            "lineLimit": 0,
                        }
                    }
                }
            },
            {
                "binding": {
                    "spec": {
                        "text": {
                            "source": "musicArtist",
                            "style": "body",
                            "weight": "regular",
                            "color": {"primary": {}},
                            "lineLimit": 21,
                        }
                    }
                }
            },
            {
                "binding": {
                    "spec": {
                        "tint": {
                            "condition": {"playing": {}},
                            "active": {"custom": {"hex": "red"}},
                            "inactive": {"secondary": {}},
                        }
                    },
                    "content": divider(),
                }
            },
            # 8 * (1 + 16) + 1 vstack = 137 > 128 exceeds shared budget.
            vstack([row] * 8),
            # Duplicate keyed IDs across branches must fail.
            {
                "binding": {
                    "spec": {"when": {"condition": {"favorite": {}}}},
                    "content": keyed("k", divider()),
                    "alternate": keyed("k", divider()),
                }
            },
            # Raw color string instead of Swift Codable object.
            {
                "binding": {
                    "spec": {"progress": {"source": "cpu", "color": "accent"}}
                }
            },
            # Unknown condition / expression smuggling.
            {
                "binding": {
                    "spec": {"when": {"condition": {"eval": {"expr": "1+1"}}}},
                    "content": divider(),
                }
            },
        ]

        for bad in invalid_trees:
            with self.assertRaises(ValueError, msg=f"Expected rejection for {bad!r}"):
                validate_node(bad)

        # Builder-level validation also rejects arbitrary/invalid inputs immediately.
        with self.assertRaises(ValueError):
            bound_action("openURL", "Open")
        with self.assertRaises(ValueError):
            bound_toggle("shuffle", "é" * 65)
        with self.assertRaises(ValueError):
            custom_color("#123")
        with self.assertRaises(ValueError):
            color_token("notAColor")
        with self.assertRaises(ValueError):
            condition("notACondition")
        with self.assertRaises(ValueError):
            status_condition("unknownDomain", "available")

    def test_legacy_version_gating_for_binding_and_presentation(self) -> None:
        bound_node = bound_text("musicTitle")
        validate_node(bound_node, protocol_version="1.8.0")
        with self.assertRaises(ValueError):
            validate_node(bound_node, protocol_version="1.7.0")
        with self.assertRaises(ValueError):
            validate_node(bound_node, protocol_version="1.6.0")

        pres_node = presentation(timed_lyrics([], 50, 4), {"lyricLines": 2})
        validate_node(pres_node, protocol_version="1.7.0")
        validate_node(pres_node, protocol_version="1.8.0")
        with self.assertRaises(ValueError):
            validate_node(pres_node, protocol_version="1.6.0")

    def test_battery_event_preserves_optional_power_fields(self) -> None:
        legacy = {"percentage": 80, "isCharging": False, "isLowPowerMode": False}
        for value in (
            legacy,
            {**legacy, "isPlugged": True, "chargeFraction": 0.803},
            {**legacy, "isPlugged": False, "timeRemainingSeconds": 1800},
        ):
            data = base64.b64encode(json.dumps(value).encode()).decode()
            self.assertEqual(decode_host_event_data({"kind": "batteryChanged", "data": data}), value)

    def test_permission_report_optional_semantics_and_weather_alias(self) -> None:
        report = PermissionReport(["ipc", "systemEvents", "mediaControl", "surfaceOverride"])
        # Nil grants mean unknown, never denied.
        self.assertIsNone(report.granted)
        self.assertEqual(report.status("systemEvents"), "unknown")
        self.assertEqual(report.status("mediaRead"), "unknown")
        self.assertEqual(report.status("weather"), "undeclared")
        self.assertFalse(report.permits_player_handoff)
        self.assertTrue(is_host_event_allowed("batteryChanged", None))
        self.assertEqual(normalize_host_event_kind("weatherChanged"), "weather")
        self.assertEqual(normalize_wire_error_code("futureHostError"), "unknown")

        # Unknown future grants from a newer host are ignored without breaking the report.
        # Narrow "floatingMediaPlayer" enables player handoff without granting full surfaceOverride.
        effective = report.apply_wire_update(
            {"granted": ["ipc", "mediaRead", "floatingMediaPlayer", "futurePermissionV3"]}
        )
        self.assertEqual(effective, frozenset({"ipc", "mediaRead"}))
        self.assertEqual(report.status("mediaRead"), "granted")
        self.assertEqual(report.status("systemEvents"), "denied")
        self.assertEqual(report.status("surfaceOverride"), "denied")
        self.assertTrue(report.permits_player_handoff)
        self.assertFalse(is_host_event_allowed("batteryChanged", report.granted))
        self.assertTrue(is_host_event_allowed("mediaPlayback", report.granted))

        # Malformed or oversized updates fail closed to empty set (distinct from None/unknown).
        report.apply_wire_update({"granted": ["ipc"] * 129})
        self.assertEqual(report.granted, frozenset())
        self.assertEqual(report.status("ipc"), "denied")
        self.assertFalse(report.permits_player_handoff)

        # Reset returns to unknown (None).
        report.reset()
        self.assertIsNone(report.granted)
        self.assertEqual(report.status("ipc"), "unknown")

        self.assertEqual(
            default_additional_events(["ipc", "systemEvents", "vpn"]),
            ["permissionsChanged", "capsLockChanged", "vpnChanged"],
        )

    def test_handshake_validation_and_schema_compliance(self) -> None:
        # Validate every regex pattern and $ref in schemas/wire-protocol-v2.schema.json.
        def check_schema_node(node: Any) -> None:
            if isinstance(node, dict):
                if "$ref" in node:
                    _resolve_ref(self.schema, node["$ref"])
                if "pattern" in node:
                    re.compile(node["pattern"])
                for val in node.values():
                    check_schema_node(val)
            elif isinstance(node, list):
                for item in node:
                    check_schema_node(item)

        check_schema_node(self.schema)

        # Positive envelopes across 1.5, 1.6, 1.7, and 1.8.
        positive_envelopes = [
            {
                "protocolVersion": "1.5.0",
                "requestID": "hs-legacy",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "handshake",
                "payload": {
                    "pluginID": "dev.machoo.example.legacy",
                    "clientName": "Legacy",
                    "clientVersion": "1.0.0",
                    "requestedPermissions": ["ipc"],
                },
            },
            {
                "protocolVersion": "1.8.0",
                "requestID": "hs-modern",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "handshake",
                "payload": {
                    "pluginID": "dev.machoo.example.modern",
                    "clientName": "Modern",
                    "clientVersion": "2.2.0-beta.1",
                    "requestedPermissions": ["ipc", "mediaRead", "systemEvents"],
                    "additionalEvents": ["permissionsChanged", "capsLockChanged"],
                    "reloadGeneration": 2,
                    "predecessorGeneration": 1,
                    "developmentSession": "11111111-2222-3333-4444-555555555555",
                },
            },
            {
                "protocolVersion": "1.6.0",
                "requestID": "cap-resp-1",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "capability.response",
                "payload": {
                    "inReplyTo": "req-1",
                    "pluginID": "dev.machoo.example.modern",
                    "accepted": True,
                    "payloadJSON": '{"value":"ok"}',
                },
            },
            {
                "protocolVersion": "1.8.0",
                "requestID": "evt-perm",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "host.event",
                "payload": {
                    "kind": "permissionsChanged",
                    "targetPluginID": "dev.machoo.example.modern",
                    "data": _b64_json({"granted": ["ipc", "mediaRead"]}),
                },
            },
            {
                "protocolVersion": "1.7.0",
                "requestID": "evt-weather-alias",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "host.event",
                "payload": {
                    "kind": "weatherChanged",
                    "data": _b64_json(None),
                },
            },
        ]
        for env in positive_envelopes:
            self.assertEqual(_matches_schema(env, self.schema, self.schema), [], msg=f"Failed schema: {env}")

        validate_handshake_payload(positive_envelopes[1]["payload"])

        # Negative envelopes that MUST be rejected by schema.
        negative_envelopes = [
            # Leading zero protocolVersion.
            {
                "protocolVersion": "01.8.0",
                "requestID": "bad-ver",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "ack",
                "payload": {"inReplyTo": "x", "accepted": True},
            },
            # predecessorGeneration without reloadGeneration.
            {
                "protocolVersion": "1.8.0",
                "requestID": "bad-hs",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "handshake",
                "payload": {
                    "pluginID": "dev.machoo.example.modern",
                    "clientName": "Bad",
                    "clientVersion": "1.0.0",
                    "requestedPermissions": ["ipc"],
                    "predecessorGeneration": 1,
                },
            },
            # Arbitrary action command inside .binding.
            {
                "protocolVersion": "1.8.0",
                "requestID": "bad-binding-cmd",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "surface.upsert",
                "payload": {
                    "pluginID": "dev.machoo.example.modern",
                    "surfaceID": "p",
                    "kind": "expandedPanel",
                    "title": "Bad",
                    "cameraCutoutLayout": "belowCamera",
                    "acceptsFileDrops": False,
                    "acceptedFileTypes": [],
                    "node": {"binding": {"spec": {"action": {"command": "openURL", "title": "Open"}}}},
                    "metadata": {},
                },
            },
            # .when without content.
            {
                "protocolVersion": "1.8.0",
                "requestID": "bad-binding-when",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "surface.upsert",
                "payload": {
                    "pluginID": "dev.machoo.example.modern",
                    "surfaceID": "p",
                    "kind": "expandedPanel",
                    "title": "Bad",
                    "cameraCutoutLayout": "belowCamera",
                    "acceptsFileDrops": False,
                    "acceptedFileTypes": [],
                    "node": {"binding": {"spec": {"when": {"condition": {"charging": {}}}}}},
                    "metadata": {},
                },
            },
            # .enabled with alternate.
            {
                "protocolVersion": "1.8.0",
                "requestID": "bad-binding-enabled",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "surface.upsert",
                "payload": {
                    "pluginID": "dev.machoo.example.modern",
                    "surfaceID": "p",
                    "kind": "expandedPanel",
                    "title": "Bad",
                    "cameraCutoutLayout": "belowCamera",
                    "acceptsFileDrops": False,
                    "acceptedFileTypes": [],
                    "node": {
                        "binding": {
                            "spec": {"enabled": {"condition": {"playing": {}}}},
                            "content": divider(),
                            "alternate": divider(),
                        }
                    },
                    "metadata": {},
                },
            },
            # Presentation dialog without detail.
            {
                "protocolVersion": "1.7.0",
                "requestID": "bad-pres",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "surface.upsert",
                "payload": {
                    "pluginID": "dev.machoo.example.modern",
                    "surfaceID": "p",
                    "kind": "expandedPanel",
                    "title": "Bad",
                    "cameraCutoutLayout": "belowCamera",
                    "acceptsFileDrops": False,
                    "acceptedFileTypes": [],
                    "node": {"presentation": {"style": {"dialog": "popover"}, "child": divider()}},
                    "metadata": {},
                },
            },
        ]
        for env in negative_envelopes:
            self.assertNotEqual(_matches_schema(env, self.schema, self.schema), [], msg=f"Should fail schema: {env}")

        with self.assertRaises(ValueError):
            validate_handshake_payload(negative_envelopes[1]["payload"])

    def test_focused_keys_wire_schema_positive_negative_and_unique_items(self) -> None:
        expected_keys = [
            "digit0", "digit1", "digit2", "digit3", "digit4",
            "digit5", "digit6", "digit7", "digit8", "digit9",
            "decimal", "add", "subtract", "multiply", "divide",
            "percent", "equals", "enter", "delete", "clear",
            "openParenthesis", "closeParenthesis", "power", "factorial",
            "exponent", "pi", "primaryMode", "secondaryMode",
        ]
        schema_keys = self.schema["$defs"]["MacHooFocusedKey"]["enum"]
        self.assertEqual(len(schema_keys), 28)
        self.assertEqual(schema_keys, expected_keys)

        # Structural uniqueItems distinguishes booleans from integers and ignores object key order.
        unique_schema = {"type": "array", "uniqueItems": True}
        self.assertEqual(_matches_schema([True, 1], unique_schema, self.schema), [])
        self.assertNotEqual(_matches_schema([1, 1.0], unique_schema, self.schema), [])
        self.assertNotEqual(
            _matches_schema(
                [{"key": "enter", "actionID": "apply"}, {"actionID": "apply", "key": "enter"}],
                unique_schema,
                self.schema,
            ),
            [],
        )

        def make_surface_envelope(
            *,
            kind: str = "expandedPanel",
            focused_keys: Any = ...,
            extra_payload: dict[str, Any] | None = None,
        ) -> dict[str, Any]:
            payload: dict[str, Any] = {
                "pluginID": "dev.example.focused",
                "surfaceID": "pad",
                "kind": kind,
                "title": "Pad",
                "cameraCutoutLayout": "belowCamera",
                "acceptsFileDrops": False,
                "acceptedFileTypes": [],
                "node": {
                    "button": {
                        "id": "apply",
                        "title": "Apply",
                        "role": "standard",
                        "parameters": {},
                    }
                },
                "metadata": {},
            }
            if focused_keys is not ...:
                payload["focusedKeys"] = focused_keys
            if extra_payload:
                payload.update(extra_payload)
            return {
                "protocolVersion": "1.8.0",
                "requestID": "req-fk",
                "sentAt": "2026-01-01T00:00:00Z",
                "type": "surface.upsert",
                "payload": payload,
            }

        # Positive: omitted focusedKeys on expandedPanel and non-panel kinds.
        for kind in ("expandedPanel", "settingsForm"):
            self.assertEqual(_matches_schema(make_surface_envelope(kind=kind), self.schema, self.schema), [])

        # Positive: single shortcut and full 1..28 map with shared target, 1-char ID, and 128-char ID.
        self.assertEqual(
            _matches_schema(
                make_surface_envelope(focused_keys=[{"key": "enter", "actionID": "apply"}]),
                self.schema,
                self.schema,
            ),
            [],
        )
        max_id = "aZ0._:-" + ("x" * 121)
        self.assertEqual(len(max_id), 128)
        full_keypad = [
            {
                "key": key,
                "actionID": max_id if key in ("enter", "equals") else ("-" if key == "clear" else f"act.{key}_1:a-b"),
            }
            for key in expected_keys
        ]
        self.assertEqual(len(full_keypad), 28)
        self.assertEqual(
            _matches_schema(make_surface_envelope(focused_keys=full_keypad), self.schema, self.schema),
            [],
        )

        # Negative: every non-expandedPanel kind must reject focusedKeys.
        all_kinds = self.schema["$defs"]["MacHooSurfaceKind"]["enum"]
        non_panel_kinds = [kind for kind in all_kinds if kind != "expandedPanel"]
        self.assertEqual(len(non_panel_kinds), 9)
        for kind in non_panel_kinds:
            env = make_surface_envelope(kind=kind, focused_keys=[{"key": "enter", "actionID": "apply"}])
            self.assertNotEqual(
                _matches_schema(env, self.schema, self.schema),
                [],
                msg=f"Expected schema rejection for non-panel kind {kind}",
            )

        # Negative: 0 items, 29 distinct items, duplicate pairs (same & reordered keys), closed shape, bad keys/IDs.
        twenty_nine_distinct = [
            {"key": key, "actionID": f"act_{key}"} for key in expected_keys
        ] + [{"key": "enter", "actionID": "act_extra"}]
        negative_focused_cases: list[tuple[str, Any]] = [
            ("empty array", []),
            ("29 distinct items", twenty_nine_distinct),
            (
                "duplicate pair same key order",
                [{"key": "enter", "actionID": "apply"}, {"key": "enter", "actionID": "apply"}],
            ),
            (
                "duplicate pair different key order",
                [{"key": "enter", "actionID": "apply"}, {"actionID": "apply", "key": "enter"}],
            ),
            ("wildcard key", [{"key": "*", "actionID": "apply"}]),
            ("raw letter key", [{"key": "a", "actionID": "apply"}]),
            ("modifier combo key", [{"key": "command+v", "actionID": "apply"}]),
            ("escape key", [{"key": "escape", "actionID": "apply"}]),
            ("empty key", [{"key": "", "actionID": "apply"}]),
            ("empty actionID", [{"key": "enter", "actionID": ""}]),
            ("blank actionID", [{"key": "enter", "actionID": "   "}]),
            ("129-char actionID", [{"key": "enter", "actionID": "a" * 129}]),
            ("wildcard actionID", [{"key": "enter", "actionID": "*"}]),
            ("trailing newline actionID", [{"key": "enter", "actionID": "apply\n"}]),
            ("embedded newline actionID", [{"key": "enter", "actionID": "ap\nply"}]),
            ("space actionID", [{"key": "enter", "actionID": "apply now"}]),
            ("slash actionID", [{"key": "enter", "actionID": "a/b"}]),
            ("NUL actionID", [{"key": "enter", "actionID": "apply\x00"}]),
            ("Kelvin sign U+212A actionID", [{"key": "enter", "actionID": "\u212A"}]),
            ("non-ASCII actionID", [{"key": "enter", "actionID": "applé"}]),
            ("missing actionID", [{"key": "enter"}]),
            ("missing key", [{"actionID": "apply"}]),
            ("extra modifiers field", [{"key": "enter", "actionID": "apply", "modifiers": "command"}]),
            ("extra parameters field", [{"key": "enter", "actionID": "apply", "parameters": {"v": "1"}}]),
            ("extra command field", [{"key": "enter", "actionID": "apply", "command": "open"}]),
            ("object instead of array", {"enter": "apply"}),
            ("null instead of omitted", None),
            ("string instead of array", "enter"),
        ]
        for label, bad_focused in negative_focused_cases:
            env = make_surface_envelope(focused_keys=bad_focused)
            self.assertNotEqual(
                _matches_schema(env, self.schema, self.schema),
                [],
                msg=f"Expected schema rejection for {label}",
            )

        # Negative: SurfaceUpsertPayload stays closed to unknown properties.
        extra_surface = make_surface_envelope(
            focused_keys=[{"key": "enter", "actionID": "apply"}],
            extra_payload={"unexpectedField": True},
        )
        self.assertNotEqual(_matches_schema(extra_surface, self.schema, self.schema), [])

        # Documented structural boundary: duplicate key with different actionIDs has distinct JSON objects,
        # so JSON Schema uniqueItems accepts it structurally while Swift runtime validation rejects per-key reuse.
        dup_key_diff_id = make_surface_envelope(
            focused_keys=[
                {"key": "enter", "actionID": "apply"},
                {"key": "enter", "actionID": "other"},
            ]
        )
        self.assertEqual(_matches_schema(dup_key_diff_id, self.schema, self.schema), [])

    def test_live_socket_modern_permissions_events_and_legacy_host_compatibility(self) -> None:
        # 1) Modern 1.8.0 host sends interleaved permissionsChanged + weatherChanged before handshake ack.
        with tempfile.TemporaryDirectory(prefix="mh-py-18-") as tmpdir:
            sock_path = os.path.join(tmpdir, "host.sock")
            received: list[dict[str, Any]] = []
            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind(sock_path)
            os.chmod(sock_path, 0o600)
            server.listen(1)

            def serve_modern() -> None:
                conn, _ = server.accept()
                with conn:
                    buf = b""
                    while len(received) < 3:
                        chunk = conn.recv(4096)
                        if not chunk:
                            break
                        buf += chunk
                        while b"\n" in buf:
                            line, buf = buf.split(b"\n", 1)
                            frame = json.loads(line.decode("utf-8"))
                            received.append(frame)
                            if frame["type"] == "handshake":
                                perm_event = {
                                    "protocolVersion": "1.8.0",
                                    "requestID": "evt-1",
                                    "sentAt": "2026-01-01T00:00:00Z",
                                    "type": "host.event",
                                    "payload": {
                                        "kind": "permissionsChanged",
                                        "targetPluginID": frame["payload"]["pluginID"],
                                        "data": _b64_json({"granted": ["ipc", "mediaRead", "weather", "futureGrant"]}),
                                    },
                                }
                                weather_event = {
                                    "protocolVersion": "1.8.0",
                                    "requestID": "evt-2",
                                    "sentAt": "2026-01-01T00:00:00Z",
                                    "type": "host.event",
                                    "payload": {
                                        "kind": "weatherChanged",
                                        "data": _b64_json({"locationName": "Sample", "temperatureCelsius": 21}),
                                    },
                                }
                                denied_battery = {
                                    "protocolVersion": "1.8.0",
                                    "requestID": "evt-3",
                                    "sentAt": "2026-01-01T00:00:00Z",
                                    "type": "host.event",
                                    "payload": {
                                        "kind": "batteryChanged",
                                        "data": _b64_json({"percentage": 50, "isCharging": False}),
                                    },
                                }
                                ack = {
                                    "protocolVersion": "1.8.0",
                                    "requestID": "ack-hs",
                                    "sentAt": "2026-01-01T00:00:00Z",
                                    "type": "ack",
                                    "payload": {"inReplyTo": frame["requestID"], "accepted": True, "message": "connected"},
                                }
                                for out in (perm_event, weather_event, denied_battery, ack):
                                    conn.sendall((json.dumps(out) + "\n").encode("utf-8"))
                            elif frame["type"] == "capability.request":
                                resp = {
                                    "protocolVersion": "1.8.0",
                                    "requestID": "resp-1",
                                    "sentAt": "2026-01-01T00:00:00Z",
                                    "type": "capability.response",
                                    "payload": {
                                        "inReplyTo": frame["requestID"],
                                        "pluginID": frame["payload"]["pluginID"],
                                        "accepted": True,
                                        "payloadJSON": '{"ok":true}',
                                    },
                                }
                                conn.sendall((json.dumps(resp) + "\n").encode("utf-8"))
                            else:
                                ack = {
                                    "protocolVersion": "1.8.0",
                                    "requestID": "ack-op",
                                    "sentAt": "2026-01-01T00:00:00Z",
                                    "type": "ack",
                                    "payload": {"inReplyTo": frame["requestID"], "accepted": True},
                                }
                                conn.sendall((json.dumps(ack) + "\n").encode("utf-8"))

            t = threading.Thread(target=serve_modern, daemon=True)
            t.start()

            seen_events: list[dict[str, Any]] = []
            client = MacHooClient(
                "dev.machoo.example.modern",
                "ModernClient",
                permissions=["ipc", "mediaRead", "weather", "systemEvents"],
                socket_path=sock_path,
                report_permissions=True,
                on_event=seen_events.append,
            )
            with client:
                self.assertEqual(client.granted_permissions, frozenset({"ipc", "mediaRead", "weather"}))
                self.assertEqual(client.permission_status("weather"), "granted")
                self.assertEqual(client.permission_status("systemEvents"), "denied")
                # Denied batteryChanged was filtered out; permissionsChanged + normalized weather arrived.
                self.assertEqual([e["payload"]["kind"] for e in seen_events], ["permissionsChanged", "weather"])
                self.assertEqual(decode_host_event_data(seen_events[1]["payload"])["temperatureCelsius"], 21)

                up = client.upsert_surface(
                    "now",
                    "expandedPanel",
                    "Now Playing",
                    bound_when("playing", bound_text("musicTitle"), alternate=text("Idle")),
                )
                self.assertEqual(up["type"], "ack")
                cap = client.capability_request("window.active")
                self.assertEqual(cap["type"], "capability.response")

            # After close, permission grants reset to None (unknown) and status becomes inactive.
            self.assertIsNone(client.granted_permissions)
            self.assertEqual(client.permission_status("weather"), "inactive")
            t.join(timeout=2.0)
            server.close()

            self.assertEqual(received[0]["protocolVersion"], "1.8.0")
            self.assertEqual(
                received[0]["payload"]["additionalEvents"],
                ["permissionsChanged", "capsLockChanged"],
            )

        # 2) Legacy 1.7.0 host omits permission reporting (nil grants remain unknown).
        with tempfile.TemporaryDirectory(prefix="mh-py-17-") as tmpdir:
            sock_path = os.path.join(tmpdir, "legacy.sock")
            received_legacy: list[dict[str, Any]] = []
            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind(sock_path)
            os.chmod(sock_path, 0o600)
            server.listen(1)

            def serve_legacy() -> None:
                conn, _ = server.accept()
                with conn:
                    buf = b""
                    while len(received_legacy) < 2:
                        chunk = conn.recv(4096)
                        if not chunk:
                            break
                        buf += chunk
                        while b"\n" in buf:
                            line, buf = buf.split(b"\n", 1)
                            frame = json.loads(line.decode("utf-8"))
                            received_legacy.append(frame)
                            ack = {
                                "protocolVersion": "1.7.0",
                                "requestID": "ack-17",
                                "sentAt": "2026-01-01T00:00:00Z",
                                "type": "ack",
                                "payload": {"inReplyTo": frame["requestID"], "accepted": True},
                            }
                            conn.sendall((json.dumps(ack) + "\n").encode("utf-8"))

            t = threading.Thread(target=serve_legacy, daemon=True)
            t.start()

            legacy_client = MacHooClient(
                "dev.machoo.example.legacy",
                "LegacyClient",
                permissions=["ipc", "expandedPanel"],
                socket_path=sock_path,
                protocol_version="1.7.0",
            )
            with legacy_client:
                self.assertIsNone(legacy_client.granted_permissions)
                self.assertEqual(legacy_client.permission_status("expandedPanel"), "unknown")
                # Wire 1.7.0 client rejects 1.8.0 .binding nodes before sending.
                with self.assertRaises(ValueError):
                    legacy_client.upsert_surface("p", "expandedPanel", "Bad", bound_text("musicTitle"))
                # Wire 1.7.0 presentation node succeeds.
                ok = legacy_client.upsert_surface(
                    "p",
                    "expandedPanel",
                    "Legacy",
                    presentation(timed_lyrics([], 50, 4), {"lyricLines": 2}),
                )
                self.assertEqual(ok["type"], "ack")

            t.join(timeout=2.0)
            server.close()

            self.assertEqual(received_legacy[0]["protocolVersion"], "1.7.0")
            self.assertNotIn("additionalEvents", received_legacy[0]["payload"])

    def test_rejects_future_incompatible_host_version(self) -> None:
        with tempfile.TemporaryDirectory(prefix="mh-py-future-") as tmpdir:
            sock_path = os.path.join(tmpdir, "future.sock")
            server = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            server.bind(sock_path)
            os.chmod(sock_path, 0o600)
            server.listen(1)

            def serve_future() -> None:
                conn, _ = server.accept()
                with conn:
                    chunk = conn.recv(4096)
                    if chunk:
                        frame = json.loads(chunk.decode("utf-8").strip())
                        ack = {
                            "protocolVersion": "2.0.0",
                            "requestID": "ack-future",
                            "sentAt": "2026-01-01T00:00:00Z",
                            "type": "ack",
                            "payload": {"inReplyTo": frame["requestID"], "accepted": True},
                        }
                        conn.sendall((json.dumps(ack) + "\n").encode("utf-8"))

            t = threading.Thread(target=serve_future, daemon=True)
            t.start()

            client = MacHooClient("dev.machoo.example.future", "FutureCheck", socket_path=sock_path)
            with self.assertRaises(MacHooWireError):
                client.connect()

            t.join(timeout=2.0)
            server.close()


if __name__ == "__main__":
    unittest.main()
