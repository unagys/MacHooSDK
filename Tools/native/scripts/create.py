#!/usr/bin/env python3
"""Generic standalone SwiftPM project generator for native MacHooSDK extensions.

Generates a clean, independent SwiftPM package targeting macOS 14+ and MacHooSDK v2.1.0
(compatible with `MACHOO_LOCAL_SDK`), a `playground.json` descriptor, native SwiftUI views
with explicit Core Animation and native Settings backed by `PluginStorage`, a standalone
runnable `<Name>Harness`, and targeted Swift tests.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import sys

SCHEMA_VERSION = 1
DEFAULT_VERSION = "1.0.0"

NAME_RE = re.compile(r"^[A-Z][A-Za-z0-9]{1,47}$")
VERSION_RE = re.compile(r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$")
ID_SEGMENT_RE = re.compile(r"^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$")
PLACEHOLDER_RE = re.compile(r"\{\{[A-Z0-9_]+\}\}")

RESERVED_NAMES = frozenset(
    {
        "Actor",
        "Any",
        "AnyObject",
        "AppKit",
        "Bool",
        "Class",
        "Data",
        "Double",
        "Enum",
        "Extension",
        "Float",
        "Foundation",
        "Func",
        "Harness",
        "Import",
        "Int",
        "MacHooSDK",
        "MacHooSDKTesting",
        "MacHooUI",
        "Main",
        "Never",
        "Observation",
        "Package",
        "Plugin",
        "Protocol",
        "QuartzCore",
        "Result",
        "Self",
        "String",
        "Struct",
        "Swift",
        "SwiftUI",
        "Testing",
        "Tests",
        "Type",
        "Void",
    }
)


class ScaffoldError(ValueError):
    """Raised when arguments, templates or target paths are invalid."""


def validate_name(name: str) -> str:
    if not isinstance(name, str) or not NAME_RE.fullmatch(name):
        raise ScaffoldError(
            f"Invalid --name {name!r}: must be 2..48 ASCII alphanumeric characters starting with an uppercase letter (e.g. 'Counter')."
        )
    if name in RESERVED_NAMES:
        raise ScaffoldError(f"Invalid --name {name!r}: collides with a reserved Swift or SDK identifier.")
    return name


def validate_plugin_id(plugin_id: str) -> str:
    """Use the lowercase reverse-DNS subset supported by the generated project."""
    if not isinstance(plugin_id, str) or not (1 <= len(plugin_id) <= 128):
        raise ScaffoldError("Invalid --id: must be between 1 and 128 characters.")
    segments = plugin_id.split(".")
    if len(segments) < 2 or not re.match(r"[a-z]", plugin_id):
        raise ScaffoldError(
            f"Invalid --id {plugin_id!r}: must use reverse-DNS format with at least two segments (e.g. 'dev.example.counter')."
        )
    for segment in segments:
        if not segment or not ID_SEGMENT_RE.fullmatch(segment):
            raise ScaffoldError(
                f"Invalid --id {plugin_id!r}: each dot-separated segment must use lowercase ASCII letters, digits, or internal hyphens."
            )
    return plugin_id


def validate_version(version: str) -> str:
    if not isinstance(version, str) or not VERSION_RE.fullmatch(version):
        raise ScaffoldError(f"Invalid --version {version!r}: must be MAJOR.MINOR.PATCH (e.g. '1.0.0').")
    return version


def to_snake_case(name: str) -> str:
    s1 = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", name)
    s2 = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", s1)
    return s2.lower()


def validate_output_dir(raw_output: str) -> Path:
    if not isinstance(raw_output, str) or not raw_output.strip():
        raise ScaffoldError("Invalid --output: path must not be empty.")
    if "\x00" in raw_output:
        raise ScaffoldError("Invalid --output: path contains NUL byte.")
    candidate = Path(raw_output)
    if not candidate.is_absolute():
        raise ScaffoldError(f"Invalid --output {raw_output!r}: must be an absolute path to a new directory.")
    if ".." in candidate.parts:
        raise ScaffoldError(f"Invalid --output {raw_output!r}: '..' path segments are not allowed.")

    # Fail closed on existing files, directories, OR symlinks (including dangling symlinks).
    if os.path.lexists(str(candidate)):
        raise ScaffoldError(
            f"Refusing to overwrite existing path at --output: '{candidate}'."
        )

    for parent in candidate.parents:
        if parent.is_symlink() and parent not in (Path("/tmp"), Path("/var")):
            raise ScaffoldError(f"Refusing symlinked parent '{parent}'. Use the resolved path.")
        if os.path.lexists(parent) and not parent.is_dir():
            raise ScaffoldError(f"Expected a parent directory at '{parent}'.")
    return candidate


def render_template(template_path: Path, tokens: dict[str, str]) -> str:
    if not template_path.is_file():
        raise ScaffoldError(f"Missing scaffold template: '{template_path}'.")
    content = template_path.read_text(encoding="utf-8")
    for key, value in tokens.items():
        content = content.replace(f"{{{{{key}}}}}", value)
    leftover = PLACEHOLDER_RE.findall(content)
    if leftover:
        raise ScaffoldError(
            f"Template '{template_path.name}' contains unsubstituted placeholders: {sorted(set(leftover))}."
        )
    return content


def generate_extension_project(
    *,
    name: str,
    plugin_id: str,
    output_dir: str,
    version: str = DEFAULT_VERSION,
    templates_dir: Path | None = None,
) -> dict[str, object]:
    valid_name = validate_name(name)
    valid_id = validate_plugin_id(plugin_id)
    valid_version = validate_version(version)
    target_dir = validate_output_dir(output_dir)

    script_dir = Path(__file__).resolve().parent
    tpl_root = templates_dir or (script_dir.parent / "Templates" / "Native")

    snake_name = to_snake_case(valid_name)
    target_name = f"{valid_name}Extension"
    plugin_type = f"{valid_name}Plugin"
    harness_name = f"{valid_name}Harness"
    tests_name = f"{valid_name}Tests"

    tokens = {
        "NAME": valid_name,
        "SNAKE_NAME": snake_name,
        "ID": valid_id,
        "VERSION": valid_version,
        "TARGET": target_name,
        "PLUGIN_TYPE": plugin_type,
        "HARNESS": harness_name,
        "TESTS": tests_name,
    }

    rendered_files: dict[Path, str] = {
        Path(".gitignore"): ".build/\n.swiftpm/\n.machoo-dev/\n.DS_Store\n",
        Path("README.md"): render_template(tpl_root / "README.md.in", tokens),
        Path("scripts/dev.py"): (script_dir / "dev.py").read_text(encoding="utf-8"),
        Path("scripts/watch.py"): (script_dir / "watch.py").read_text(encoding="utf-8"),
        Path("Package.swift"): render_template(tpl_root / "Package.swift.in", tokens),
        Path(f"Sources/{harness_name}/main.swift"): render_template(
            tpl_root / "harness.swift.in", tokens
        ),
        Path(f"Tests/{tests_name}/{snake_name}.tests.swift"): render_template(
            tpl_root / "tests.swift.in", tokens
        ),
    }
    for role in ("plugin", "state", "settings", "motion", "views"):
        path = Path("Sources") / target_name / f"{snake_name}.{role}.swift"
        rendered_files[path] = render_template(tpl_root / f"{role}.swift.in", tokens)
    strings = Path("Sources") / target_name / "Resources/en.lproj/Localizable.strings"
    rendered_files[strings] = '"reset" = "Reset";\n'

    playground_descriptor = {
        "schemaVersion": SCHEMA_VERSION,
        "target": target_name,
        "pluginType": plugin_type,
        "name": valid_name,
        "id": valid_id,
        "version": valid_version,
    }
    rendered_files[Path("playground.json")] = json.dumps(playground_descriptor, indent=2) + "\n"

    # Create parent directories as needed, then create leaf directory strictly with `exist_ok=False`.
    target_dir.parent.mkdir(parents=True, exist_ok=True)
    try:
        os.mkdir(target_dir)
    except FileExistsError as exc:
        raise ScaffoldError(
            f"Refusing to overwrite existing path at --output: '{target_dir}'."
        ) from exc

    written_paths: list[str] = []
    for rel_path, body in sorted(rendered_files.items()):
        dest = target_dir / rel_path
        dest.parent.mkdir(parents=True, exist_ok=True)
        with open(dest, "x", encoding="utf-8") as handle:
            handle.write(body)
        written_paths.append(str(dest))

    return {
        "ok": True,
        "output": str(target_dir),
        "playgroundJson": str(target_dir / "playground.json"),
        "descriptor": playground_descriptor,
        "files": written_paths,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Scaffold a standalone native MacHooSDK v2.1.0 SwiftPM extension package."
    )
    parser.add_argument("--name", required=True, help="PascalCase Swift module/type name (e.g. Counter).")
    parser.add_argument("--id", required=True, dest="plugin_id", help="Reverse-DNS plugin ID (e.g. dev.example.counter).")
    parser.add_argument("--output", required=True, help="Absolute path for the new project directory (must not exist).")
    parser.add_argument("--version", default=DEFAULT_VERSION, help="Initial SemVer version (default: 1.0.0).")
    args = parser.parse_args(argv)

    try:
        result = generate_extension_project(
            name=args.name,
            plugin_id=args.plugin_id,
            output_dir=args.output,
            version=args.version,
        )
    except (ScaffoldError, OSError) as exc:
        sys.stderr.write(f"create.py error: {exc}\n")
        return 1

    print(json.dumps(result, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
