#!/usr/bin/env python3
"""Repeatable native runtime linkage check for MacHooSDKRuntime and generated SwiftUI extensions."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile

NAME, PLUGIN_ID, VERSION = "HarborTile", "dev.example.harbor-tile", "1.2.3"
TARGET = f"{NAME}Extension"
RESET_MARKER_A = "RESET_MARKER_9F2A"
RESET_MARKER_B = "RESET_MARKER_ALT_77777777"
UPDATE_VERSION = "1.2.4"
UPDATE_MARKER = "UPDATED_RESOURCE"
FAILED_VERSION = "1.2.5"
FAILED_MARKER = "BROKEN_RESOURCE"

HOST_SWIFT = r'''
import AppKit
import CryptoKit
import Darwin
import Foundation
import MachO
import MacHooSDK
import SwiftUI

private struct RuntimeCheckReport: Encodable {
    let ok: Bool
    let pluginID: String
    let pluginName: String
    let pluginVersion: String
    let runtimeImages: [String]
    let splitSDKImages: [String]
    let sdkTypeImage: String
    let pluginTypeImage: String
    let hasSettingsPage: Bool
    let settingsTitle: String
    let settingsRenderedNonEmpty: Bool
    let settingsRenderSHA256: String
    let hasAllSlots: Bool
    let expandedRenderedNonEmpty: Bool
    let expandedRenderSHA256: String
    let resetCommandTitle: String
    let countInitial: Int
    let countAfterIncrement: Int
    let countAfterReenable: Int
    let replacementVersion: String
    let replacementResetTitle: String
    let countAfterReload: Int
    let reloadGeneration: UInt64
    let recoveredVersion: String
    let countAfterReset: Int
    let disabledAfterTeardown: Bool
    let activitiesEmptyAfterDisable: Bool
    let unregisteredAfterTeardown: Bool
    let activitiesEmptyAfterUnregister: Bool
}

private func optionValue(_ args: [String], _ flag: String) -> String? {
    guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
    return args[idx + 1]
}

private func canonicalPath(_ raw: String) -> String {
    if let resolved = Darwin.realpath(raw, nil) {
        defer { free(resolved) }
        return String(cString: resolved)
    }
    return URL(fileURLWithPath: raw).resolvingSymlinksInPath().standardizedFileURL.path
}

private func imagePath(for pointer: UnsafeRawPointer) -> String {
    var info = Dl_info()
    guard dladdr(pointer, &info) != 0, let name = info.dli_fname else { return "" }
    return canonicalPath(String(cString: name))
}

@MainActor
private func renderOffscreen<V: View>(_ content: V, size: CGSize) -> (nonEmpty: Bool, sha256: String, neverVisible: Bool) {
    let rect = NSRect(origin: .zero, size: size)
    let hosting = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
    hosting.frame = rect

    // Offscreen borderless NSWindow (never ordered front) so SwiftUI evaluates full view body without GUI.
    let window = NSWindow(
        contentRect: rect,
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    hosting.layoutSubtreeIfNeeded()

    var nonEmpty = false
    var digestHex = ""
    if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
        rep.size = hosting.bounds.size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        if rep.pixelsWide > 0, rep.pixelsHigh > 0, let data = rep.bitmapData {
            let totalBytes = rep.bytesPerRow * rep.pixelsHigh
            let buffer = UnsafeRawBufferPointer(start: data, count: totalBytes)
            for byte in buffer where byte != 0 {
                nonEmpty = true
                break
            }
            digestHex = SHA256.hash(data: Data(buffer)).map { String(format: "%02x", $0) }.joined()
        }
    }

    let neverVisible = !window.isVisible
    window.contentView = nil
    window.close()
    return (nonEmpty, digestHex, neverVisible)
}

@main
@MainActor
struct RuntimeHostMain {
    static func main() async {
        // Headless offscreen AppKit init only: never activate, show Dock icon, or order any window front.
        NSApplication.shared.setActivationPolicy(.prohibited)

        let args = Array(CommandLine.arguments.dropFirst())
        guard let dylibPath = optionValue(args, "--dylib"),
              let expectID = optionValue(args, "--expect-id"),
              let expectName = optionValue(args, "--expect-name"),
              let expectVersion = optionValue(args, "--expect-version"),
              let expectSDK = optionValue(args, "--expect-sdk"),
              let expectResetMarker = optionValue(args, "--expect-reset-marker")
        else {
            fputs(
                "Usage: RuntimeHost --dylib <path> --expect-id <id> --expect-name <name> "
                + "--expect-version <ver> --expect-sdk <dylib> --expect-reset-marker <str>\n",
                stderr
            )
            exit(2)
        }

        do {
            let dylibURL = URL(fileURLWithPath: dylibPath)
            let plugin = try MacHooDynamicBundleLoader.loadPlugin(from: dylibURL)

            guard plugin.manifest.id == expectID else {
                throw MacHooError.ipcTransportFailed(
                    reason: "manifest id mismatch: expected '\(expectID)', got '\(plugin.manifest.id)'"
                )
            }
            guard plugin.manifest.name == expectName else {
                throw MacHooError.ipcTransportFailed(
                    reason: "manifest name mismatch: expected '\(expectName)', got '\(plugin.manifest.name)'"
                )
            }
            guard plugin.manifest.version == expectVersion else {
                throw MacHooError.ipcTransportFailed(
                    reason: "manifest version mismatch: expected '\(expectVersion)', got '\(plugin.manifest.version)'"
                )
            }

            var runtimeImages: [String] = []
            var splitSDKImages: [String] = []
            for idx in 0..<_dyld_image_count() {
                guard let rawName = _dyld_get_image_name(idx) else { continue }
                let img = canonicalPath(String(cString: rawName))
                let base = URL(fileURLWithPath: img).lastPathComponent
                if base == "libMacHooSDKRuntime.dylib" {
                    runtimeImages.append(img)
                } else if base == "libMacHooSDK.dylib" || base == "libMacHooUI.dylib" {
                    splitSDKImages.append(img)
                }
            }

            let expectedSDKCanon = canonicalPath(expectSDK)
            let sdkTypeImg = imagePath(for: unsafeBitCast(MacHooDynamicPluginBox.self as AnyClass, to: UnsafeRawPointer.self))
            let pluginClass: AnyClass = type(of: plugin as AnyObject)
            let pluginTypeImg = imagePath(for: unsafeBitCast(pluginClass, to: UnsafeRawPointer.self))
            let expectedDylibCanon = canonicalPath(dylibPath)

            guard runtimeImages == [expectedSDKCanon], splitSDKImages.isEmpty else {
                throw MacHooError.ipcTransportFailed(
                    reason: "Expected single runtime image '\(expectedSDKCanon)'; runtimeImages=\(runtimeImages), splitSDKImages=\(splitSDKImages)"
                )
            }
            guard sdkTypeImg == expectedSDKCanon else {
                throw MacHooError.ipcTransportFailed(
                    reason: "MacHooDynamicPluginBox resolved to '\(sdkTypeImg)', expected '\(expectedSDKCanon)'"
                )
            }
            guard pluginTypeImg == expectedDylibCanon else {
                throw MacHooError.ipcTransportFailed(
                    reason: "Loaded plugin class resolved to '\(pluginTypeImg)', expected '\(expectedDylibCanon)'"
                )
            }

            // Deterministic native check of localized "reset" string resolved from the relocated extension bundle.
            let expectedResetTitle = "\(expectResetMarker) \(expectName)"
            let resetCommandTitle = plugin.commands.first(where: { $0.id == "reset" })?.title ?? ""
            guard resetCommandTitle == expectedResetTitle else {
                throw MacHooError.ipcTransportFailed(
                    reason: "Localized reset resource mismatch: expected '\(expectedResetTitle)', got '\(resetCommandTitle)'"
                )
            }

            guard let settingsPage = plugin.settingsPage,
                  settingsPage.id == expectID,
                  settingsPage.title == expectName
            else {
                throw MacHooError.ipcTransportFailed(reason: "Missing or mismatched native SettingsPage.")
            }

            let storage = InMemoryPluginStorage(pluginID: plugin.manifest.id)
            let registry = MacHooRegistry(
                capabilities: DefaultHostCapabilities(),
                storageFactory: { _ in storage }
            )
            try registry.register(plugin)
            try await registry.enable(pluginID: plugin.manifest.id)
            guard registry.isEnabled(pluginID: plugin.manifest.id) else {
                throw MacHooError.ipcTransportFailed(reason: "Plugin was not enabled after registry.enable.")
            }

            guard let initialActivity = registry.activities(for: plugin.manifest.id).first else {
                throw MacHooError.ipcTransportFailed(reason: "Plugin did not publish an initial NotchActivity.")
            }
            let hasAllSlots = initialActivity.compactLeading != nil
                && initialActivity.compactTrailing != nil
                && initialActivity.banner != nil
                && initialActivity.expanded != nil
            guard hasAllSlots, let expandedSlot = initialActivity.expanded else {
                throw MacHooError.ipcTransportFailed(reason: "Missing required NotchActivity view slots.")
            }

            // Evaluate actual SwiftUI ExpandedView + SettingsPage bodies offscreen (zero GUI).
            let hostEnv = HostEnvironmentInfo(
                surfaceKind: .dynamicIsland,
                cameraCutout: .standardPill,
                prefersReducedMotion: true,
                appearance: .dark,
                isLowPowerMode: false
            )
            let expandedRender = renderOffscreen(
                expandedSlot.makeView()
                    .environment(\.macHooEnvironment, hostEnv)
                    .environment(\.colorScheme, .dark)
                    .frame(width: 420, height: 170)
                    .overlay(alignment: .top) {
                        let camera = hostEnv.cameraCutout
                        Capsule().fill(.black)
                            .frame(width: camera.width, height: camera.height)
                            .padding(.horizontal, camera.horizontalClearance)
                            .padding(.top, camera.topInset)
                    },
                size: CGSize(width: 420, height: 170)
            )
            let settingsRender = renderOffscreen(
                settingsPage.makeView()
                    .environment(\.macHooEnvironment, hostEnv)
                    .environment(\.colorScheme, .dark),
                size: CGSize(width: 460, height: 220)
            )
            guard expandedRender.nonEmpty, settingsRender.nonEmpty,
                  expandedRender.neverVisible, settingsRender.neverVisible,
                  !expandedRender.sha256.isEmpty, !settingsRender.sha256.isEmpty
            else {
                throw MacHooError.ipcTransportFailed(
                    reason: "Offscreen body evaluation failed: expandedNonEmpty=\(expandedRender.nonEmpty), settingsNonEmpty=\(settingsRender.nonEmpty)"
                )
            }

            let countInitial = Int(initialActivity.content?.badgeText ?? "") ?? -1

            try await registry.sendAction(PluginAction(pluginID: plugin.manifest.id, actionID: "increment"))
            let countAfterInc = (try? storage.value(forKey: "count", as: Int.self)) ?? -1
            let incBadge = Int(registry.activities(for: plugin.manifest.id).first?.content?.badgeText ?? "") ?? -1
            guard countAfterInc == 1, incBadge == 1 else {
                throw MacHooError.ipcTransportFailed(reason: "Expected count=1 after increment; storage=\(countAfterInc), badge=\(incBadge)")
            }

            // Re-enable on the same storage to verify persisted state survives teardown/reactivation.
            try await registry.disable(pluginID: plugin.manifest.id)
            try await registry.enable(pluginID: plugin.manifest.id)
            let countAfterReenable = Int(registry.activities(for: plugin.manifest.id).first?.content?.badgeText ?? "") ?? -1

            // A persisted value different from the live count prevents a storage-only restart passing as restoration.
            guard let updatePath = optionValue(args, "--update"),
                  let updateVersion = optionValue(args, "--update-version"),
                  let updateMarker = optionValue(args, "--update-marker")
            else { throw MacHooError.ipcTransportFailed(reason: "Missing replacement fixture.") }
            try storage.set(9, forKey: "count")
            let swap = try await MacHooDynamicBundleLoader.hotSwap(
                pluginID: expectID, bundleURL: URL(fileURLWithPath: updatePath), in: registry
            )
            let restoredCount = try storage.value(forKey: "count", as: Int.self)
            let restoredBadge = registry.activities(for: expectID).first?.content?.badgeText
            guard let current = registry.plugin(id: expectID), (current as AnyObject) !== (plugin as AnyObject),
                  swap.generation == 1, swap.restoredState, swap.activeActivityCount == 1,
                  restoredCount == 1, restoredBadge == "1", current.manifest.version == updateVersion,
                  let resetTitle = current.commands.first(where: { $0.id == "reset" })?.title,
                  resetTitle == "\(updateMarker) \(expectName)"
            else { throw MacHooError.ipcTransportFailed(reason: "Replacement lost state, version or resources.") }
            let updatedClass: AnyClass = type(of: current as AnyObject)
            let updatedImage = imagePath(for: unsafeBitCast(updatedClass, to: UnsafeRawPointer.self))
            guard updatedImage == canonicalPath(updatePath), updatedImage != pluginTypeImg else {
                throw MacHooError.ipcTransportFailed(reason: "Replacement reused the previous plugin image.")
            }

            // A third image publishes a partial activity and then throws. A loader failure before
            // activation must not count as evidence of rollback.
            guard let failedPath = optionValue(args, "--failed-update") else {
                throw MacHooError.ipcTransportFailed(reason: "Missing failed update fixture.")
            }
            try storage.set(7, forKey: "count")
            do {
                try await MacHooDynamicBundleLoader.hotSwap(
                    pluginID: expectID, bundleURL: URL(fileURLWithPath: failedPath), in: registry
                )
                throw MacHooError.ipcTransportFailed(reason: "Unexpected success of broken update.")
            } catch MacHooError.reloadStateInvalid(let reason) where reason == "fixture-after-publish" {}
            guard let recovered = registry.plugin(id: expectID), (recovered as AnyObject) === (current as AnyObject),
                  registry.isEnabled(pluginID: expectID), registry.reloadGeneration == 1,
                  registry.activities(for: expectID).count == 1,
                  registry.activities(for: expectID).first?.content?.badgeText == "1",
                  try storage.value(forKey: "count", as: Int.self) == 1
            else { throw MacHooError.ipcTransportFailed(reason: "Failed update lost the active revision.") }

            try await registry.sendAction(PluginAction(pluginID: plugin.manifest.id, actionID: "reset"))
            let countAfterReset = (try? storage.value(forKey: "count", as: Int.self)) ?? -1

            // Verify actual teardown empties published activities on disable and clears registration on unregister.
            try await registry.disable(pluginID: plugin.manifest.id)
            let disabledAfter = !registry.isEnabled(pluginID: plugin.manifest.id)
            let activitiesEmptyAfterDisable = registry.activities(for: plugin.manifest.id).isEmpty

            try await registry.unregister(pluginID: plugin.manifest.id)
            let unregisteredAfterTeardown = registry.plugin(id: plugin.manifest.id) == nil
            let activitiesEmptyAfterUnregister = registry.activities(for: plugin.manifest.id).isEmpty

            let ok = hasAllSlots
                && expandedRender.nonEmpty
                && settingsRender.nonEmpty
                && countInitial == 0
                && countAfterInc == 1
                && countAfterReenable == 1
                && countAfterReset == 0
                && disabledAfter
                && activitiesEmptyAfterDisable
                && unregisteredAfterTeardown
                && activitiesEmptyAfterUnregister

            let report = RuntimeCheckReport(
                ok: ok,
                pluginID: plugin.manifest.id,
                pluginName: plugin.manifest.name,
                pluginVersion: plugin.manifest.version,
                runtimeImages: runtimeImages,
                splitSDKImages: splitSDKImages,
                sdkTypeImage: sdkTypeImg,
                pluginTypeImage: pluginTypeImg,
                hasSettingsPage: true,
                settingsTitle: settingsPage.title,
                settingsRenderedNonEmpty: settingsRender.nonEmpty,
                settingsRenderSHA256: settingsRender.sha256,
                hasAllSlots: hasAllSlots,
                expandedRenderedNonEmpty: expandedRender.nonEmpty,
                expandedRenderSHA256: expandedRender.sha256,
                resetCommandTitle: resetCommandTitle,
                countInitial: countInitial,
                countAfterIncrement: countAfterInc,
                countAfterReenable: countAfterReenable,
                replacementVersion: current.manifest.version,
                replacementResetTitle: resetTitle,
                countAfterReload: restoredCount ?? -1,
                reloadGeneration: swap.generation,
                recoveredVersion: recovered.manifest.version,
                countAfterReset: countAfterReset,
                disabledAfterTeardown: disabledAfter,
                activitiesEmptyAfterDisable: activitiesEmptyAfterDisable,
                unregisteredAfterTeardown: unregisteredAfterTeardown,
                activitiesEmptyAfterUnregister: activitiesEmptyAfterUnregister
            )
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            let data = try enc.encode(report)
            if let text = String(data: data, encoding: .utf8) {
                print(text)
            }
            exit(ok ? 0 : 1)
        } catch {
            fputs("RuntimeHost error: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
'''


def require(cond: bool, msg: str) -> None:
    if not cond:
        raise RuntimeError(msg)


def run_step(
    label: str,
    argv: list[str],
    *,
    cwd: Path,
    env: dict[str, str],
    expected_exit: int = 0,
) -> subprocess.CompletedProcess:
    proc = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True, timeout=300)
    if proc.returncode != expected_exit:
        raise RuntimeError(
            f"{label}: expected exit {expected_exit}, got {proc.returncode}\n"
            f"cmd: {' '.join(argv)}\nstdout:\n{proc.stdout.strip()}\nstderr:\n{proc.stderr.strip()}"
        )
    return proc


def resolve_sdk_path(local_sdk: str | None) -> Path:
    if local_sdk:
        sdk = Path(local_sdk).resolve()
    elif os.environ.get("MACHOO_LOCAL_SDK", "").strip():
        sdk = Path(os.environ["MACHOO_LOCAL_SDK"].strip()).resolve()
    else:
        sdk = Path(__file__).resolve().parents[3]
    require((sdk / "Package.swift").is_file(), f"Missing MacHooSDK Package.swift at {sdk}")
    return sdk


def clean_env() -> dict[str, str]:
    drop = ("MACHOO_LOCAL_SDK", "MACHOO_NATIVE_RUNTIME", "MACHOO_NATIVE_REVISION",
            "MACHOO_DEV_STATE_DIR", "MACHOO_DEV_WATCH_DIR")
    return {k: v for k, v in os.environ.items() if k not in drop}


def find_staged_strings_file(bundle_dir: Path) -> Path:
    matches = sorted(bundle_dir.rglob("Localizable.strings"))
    require(len(matches) == 1, f"Expected one Localizable.strings inside {bundle_dir}, found: {matches}")
    return matches[0]


def verify(local_sdk: str | None = None, sdk_scratch: str | None = None) -> dict[str, object]:
    script_dir = Path(__file__).resolve().parent
    create_py = script_dir / "create.py"
    require(create_py.is_file(), f"Missing generator script: {create_py}")
    sdk = resolve_sdk_path(local_sdk)
    base_env = clean_env()

    with tempfile.TemporaryDirectory(prefix="machoo runtime ") as tmp_raw:
        root = Path(tmp_raw).resolve()
        sdk_build = Path(sdk_scratch).resolve() if sdk_scratch else (root / "sdk-build")

        # 1. Build shared MacHooSDKRuntime umbrella dylib once and reuse it.
        run_step(
            "build MacHooSDKRuntime",
            ["swift", "build", "--package-path", str(sdk), "--scratch-path", str(sdk_build),
             "--product", "MacHooSDKRuntime"],
            cwd=sdk, env=base_env,
        )
        sdk_bin = Path(
            run_step(
                "sdk show-bin-path",
                ["swift", "build", "--package-path", str(sdk), "--scratch-path", str(sdk_build),
                 "--show-bin-path"],
                cwd=sdk, env=base_env,
            ).stdout.strip()
        ).resolve()
        sdk_dylib = sdk_bin / "libMacHooSDKRuntime.dylib"
        require(sdk_dylib.is_file(), f"Missing built shared runtime dylib: {sdk_dylib}")

        # 2. Generate arbitrary SwiftUI project from the same public template and set a unique
        #    localized Reset marker so runtime proof cannot pass on the raw fallback key "reset".
        proj = root / "Space Project" / NAME
        created = json.loads(
            run_step(
                "create project",
                [sys.executable, str(create_py), "--name", NAME, "--id", PLUGIN_ID,
                 "--version", VERSION, "--output", str(proj)],
                cwd=root, env=base_env,
            ).stdout
        )
        require(created.get("ok") is True, f"create.py failed: {created}")

        strings_file = proj / "Sources" / TARGET / "Resources" / "en.lproj" / "Localizable.strings"
        require(strings_file.is_file(), f"Missing generated Localizable.strings at {strings_file}")
        strings_file.write_text(f'"reset" = "{RESET_MARKER_A}";\n', encoding="utf-8")

        # Verify default 2.1.0 manifest stays intact and bad runtime opt-in exits exactly 1 with diagnostic.
        default_pkg = json.loads(
            run_step("dump default package", ["swift", "package", "dump-package"], cwd=proj, env=base_env).stdout
        )
        deps = default_pkg.get("dependencies", [])
        require("2.1.0" in json.dumps(deps), f"Default generated Package.swift lost 2.1.0 pin: {deps}")
        ext_target = next(t for t in default_pkg["targets"] if t["name"] == TARGET)
        require("MacHooSDKTesting" not in json.dumps(ext_target), f"Extension target has test dep: {ext_target}")

        bad_opt = run_step(
            "bad runtime opt-in without MACHOO_LOCAL_SDK",
            ["swift", "package", "dump-package"],
            cwd=proj, env=dict(base_env, MACHOO_NATIVE_RUNTIME="1"),
            expected_exit=1,
        )
        require(
            "MACHOO_NATIVE_RUNTIME=1 requires MACHOO_LOCAL_SDK" in f"{bad_opt.stdout}\n{bad_opt.stderr}",
            f"Bad runtime opt-in missed required diagnostic:\n{bad_opt.stderr.strip()}",
        )

        # 3. Independently build consumer extension .dylib with MACHOO_LOCAL_SDK + MACHOO_NATIVE_RUNTIME=1.
        runtime_env = dict(base_env, MACHOO_LOCAL_SDK=str(sdk), MACHOO_NATIVE_RUNTIME="1")
        for value in (None, "0", "../2"):
            invalid = run_step(
                "missing or invalid revision", ["swift", "package", "dump-package"], cwd=proj,
                env=runtime_env if value is None else dict(runtime_env, MACHOO_NATIVE_REVISION=value),
                expected_exit=1,
            )
            require("Set MACHOO_NATIVE_REVISION" in invalid.stderr, f"Missing revision diagnostic: {invalid.stderr}")
        runtime_env["MACHOO_NATIVE_REVISION"] = "1"
        runtime_pkg = json.loads(
            run_step("dump runtime package", ["swift", "package", "dump-package"], cwd=proj, env=runtime_env).stdout
        )
        require([t["name"] for t in runtime_pkg["targets"]] == [f"{TARGET}_r1"]
                and [d["product"][0] for d in runtime_pkg["targets"][0]["dependencies"]] == ["MacHooSDKRuntime"],
                "Runtime extension must depend only on the shared runtime product")
        consumer_build = root / "consumer-build"
        run_step(
            "build consumer dylib",
            ["swift", "build", "--package-path", str(proj), "--scratch-path", str(consumer_build),
             "--product", TARGET],
            cwd=proj, env=runtime_env,
        )
        consumer_bin = Path(
            run_step(
                "consumer show-bin-path",
                ["swift", "build", "--package-path", str(proj), "--scratch-path", str(consumer_build),
                 "--show-bin-path"],
                cwd=proj, env=runtime_env,
            ).stdout.strip()
        ).resolve()
        built_dylib = consumer_bin / f"lib{TARGET}.dylib"
        require(built_dylib.is_file(), f"Missing consumer dynamic library: {built_dylib}")

        otool_out = run_step("otool consumer dylib", ["/usr/bin/otool", "-L", str(built_dylib)], cwd=root, env=base_env).stdout
        require("@rpath/libMacHooSDKRuntime.dylib" in otool_out, f"Consumer dylib did not link MacHooSDKRuntime:\n{otool_out}")
        require("MacHooSDKTesting" not in otool_out, f"Consumer dylib unexpectedly linked MacHooSDKTesting:\n{otool_out}")

        nm_out = run_step("nm consumer dylib", ["/usr/bin/nm", "-gU", str(built_dylib)], cwd=root, env=base_env).stdout
        require("_machoo_create_plugin" in nm_out, f"Consumer dylib missing exported _machoo_create_plugin:\n{nm_out}")

        # Stage ONLY the extension dylib + sibling resource bundle and delete consumer_build so neither
        # a duplicate libMacHooSDKRuntime.dylib nor hardcoded build-dir resource paths remain on disk.
        staged_dir = root / "staged"
        staged_dir.mkdir()
        staged_dylib = staged_dir / built_dylib.name
        shutil.copy2(built_dylib, staged_dylib)
        def bundle_name(revision: int) -> str:
            return f"{NAME}_{TARGET}_r{revision}.bundle"

        expected_bundle_name = bundle_name(1)
        staged_bundle = staged_dir / expected_bundle_name
        shutil.copytree(consumer_bin / expected_bundle_name, staged_bundle)
        require(staged_bundle.is_dir(), f"Missing staged resource bundle {expected_bundle_name}")
        require(not (root / expected_bundle_name).exists(), "Host directory must not hold extension resource bundle")

        # Rebuild the same target with a real source edit. Keep the two artifacts in distinct immutable directories.
        plugin_files = list((proj / "Sources" / TARGET).glob("*.plugin.swift"))
        require(len(plugin_files) == 1, "Expected one generated plugin source")
        source = plugin_files[0].read_text(encoding="utf-8")
        original = f'version: "{VERSION}"'
        require(source.count(original) == 1, "Generated manifest version not found")

        def build_revision(revision: int, version: str, marker: str, code: str) -> Path:
            plugin_files[0].write_text(code.replace(original, f'version: "{version}"'), encoding="utf-8")
            strings_file.write_text(f'"reset" = "{marker}";\n', encoding="utf-8")
            run_step(
                f"rebuild extension {version}",
                ["swift", "build", "--package-path", str(proj), "--scratch-path", str(consumer_build),
                 "--product", TARGET],
                cwd=proj, env=dict(runtime_env, MACHOO_NATIVE_REVISION=str(revision)),
            )
            directory = root / version
            directory.mkdir()
            artifact = directory / built_dylib.name
            shutil.copy2(built_dylib, artifact)
            shutil.copytree(consumer_bin / bundle_name(revision), directory / bundle_name(revision))
            return artifact

        update_dylib = build_revision(2, UPDATE_VERSION, UPDATE_MARKER, source)
        activation = "try publishActivity(in: context)"
        require(activation in source.split("public func deactivate()", 1)[0], "Missing activation publish")
        failure = f'''
            let reset = commands.first(where: {{ $0.id == "reset" }})?.title
            guard manifest.version == "{FAILED_VERSION}", reset == "{FAILED_MARKER} {NAME}" else {{
                throw MacHooError.reloadStateInvalid(reason: "fixture-stale-revision")
            }}
            throw MacHooError.reloadStateInvalid(reason: "fixture-after-publish")
        '''
        broken_source = source.replace(activation, activation + failure, 1)
        failed_dylib = build_revision(3, FAILED_VERSION, FAILED_MARKER, broken_source)
        shutil.rmtree(consumer_build)
        require(not consumer_build.exists(), "Temporary consumer build tree must be removed before host launch")

        # 4. Compile tiny isolated host linked directly to the single shared libMacHooSDKRuntime.dylib.
        arch = platform.machine()
        target_triple = f"{arch}-apple-macos14.0"
        host_src = root / "RuntimeHost.swift"
        host_bin = root / "RuntimeHost"
        host_src.write_text(HOST_SWIFT, encoding="utf-8")
        include_flags: list[str] = ["-I", str(sdk_bin)]
        if (sdk_bin / "Modules").is_dir():
            include_flags = ["-I", str(sdk_bin / "Modules"), *include_flags]
        run_step(
            "compile isolated host",
            [
                "swiftc", "-parse-as-library", "-target", target_triple,
                *include_flags, "-L", str(sdk_bin), "-lMacHooSDKRuntime",
                "-Xlinker", "-rpath", "-Xlinker", str(sdk_bin),
                str(host_src), "-o", str(host_bin),
            ],
            cwd=root, env=base_env,
        )
        host_otool = run_step("otool host", ["/usr/bin/otool", "-L", str(host_bin)], cwd=root, env=base_env).stdout
        require("@rpath/libMacHooSDKRuntime.dylib" in host_otool and TARGET not in host_otool,
                f"Unexpected host linkage:\n{host_otool}")

        # 5. Positive runtime load + dyld single-image + relocated resource evaluation + lifecycle + teardown.
        def host_args(marker: str, failed_update: Path) -> list[str]:
            return [
                str(host_bin), "--dylib", str(staged_dylib),
                "--expect-id", PLUGIN_ID, "--expect-name", NAME, "--expect-version", VERSION,
                "--expect-sdk", str(sdk_dylib), "--expect-reset-marker", marker,
                "--update", str(update_dylib), "--update-version", UPDATE_VERSION, "--update-marker", UPDATE_MARKER,
                "--failed-update", str(failed_update),
            ]

        def run_positive(marker: str) -> dict:
            proc = run_step(
                f"host positive load ({marker})",
                host_args(marker, failed_dylib),
                cwd=root, env=base_env,
            )
            require("is implemented in both" not in proc.stderr, f"Duplicate runtime class: {proc.stderr}")
            rep = json.loads(proc.stdout.strip().splitlines()[-1])
            require(
                rep.get("ok") is True
                and rep.get("pluginID") == PLUGIN_ID
                and rep.get("pluginVersion") == VERSION
                and rep.get("hasSettingsPage") is True
                and rep.get("settingsRenderedNonEmpty") is True
                and bool(rep.get("settingsRenderSHA256"))
                and rep.get("hasAllSlots") is True
                and rep.get("expandedRenderedNonEmpty") is True
                and bool(rep.get("expandedRenderSHA256"))
                and rep.get("resetCommandTitle") == f"{marker} {NAME}"
                and rep.get("countInitial") == 0
                and rep.get("countAfterIncrement") == 1
                and rep.get("countAfterReenable") == 1
                and rep.get("replacementVersion") == UPDATE_VERSION
                and rep.get("replacementResetTitle") == f"{UPDATE_MARKER} {NAME}"
                and rep.get("countAfterReload") == 1
                and rep.get("reloadGeneration") == 1
                and rep.get("recoveredVersion") == UPDATE_VERSION
                and rep.get("countAfterReset") == 0
                and rep.get("disabledAfterTeardown") is True
                and rep.get("activitiesEmptyAfterDisable") is True
                and rep.get("unregisteredAfterTeardown") is True
                and rep.get("activitiesEmptyAfterUnregister") is True
                and [Path(p).resolve() for p in rep.get("runtimeImages", [])] == [sdk_dylib.resolve()]
                and rep.get("splitSDKImages") == []
                and Path(str(rep.get("sdkTypeImage", ""))).resolve() == sdk_dylib.resolve()
                and Path(str(rep.get("pluginTypeImage", ""))).resolve() == staged_dylib.resolve(),
                f"Unexpected RuntimeHost report: {rep}",
            )
            return rep

        report_a = run_positive(RESET_MARKER_A)
        # Do not accept the intentional activation error if the failing revision has stale resources.
        stale = root / "stale"
        stale.mkdir()
        shutil.copy2(failed_dylib, stale / failed_dylib.name)
        shutil.copytree(update_dylib.parent / bundle_name(2), stale / bundle_name(3))
        mismatched = run_step(
            "failed revision with previous resources", host_args(RESET_MARKER_A, stale / failed_dylib.name),
            cwd=root, env=base_env, expected_exit=1,
        )
        require("fixture-stale-revision" in mismatched.stderr,
                f"Wrong diagnostic for mismatched revision:\n{mismatched.stderr}")
        repeat_a = run_positive(RESET_MARKER_A)
        require(report_a["expandedRenderSHA256"] == repeat_a["expandedRenderSHA256"],
                "Identical expanded views rendered different pixels before the localized resource change")

        # Mutate ONLY the relocated staged bundle's Localizable.strings (no dylib rebuild) and re-run:
        # proves ExpandedView.body actually evaluated Text("reset", bundle: ...) into rendered pixels.
        staged_strings = find_staged_strings_file(staged_bundle)
        staged_strings.write_text(f'"reset" = "{RESET_MARKER_B}";\n', encoding="utf-8")
        report_b = run_positive(RESET_MARKER_B)
        require(
            report_a["expandedRenderSHA256"] != report_b["expandedRenderSHA256"],
            "ExpandedView offscreen render pixels did not change when relocated Localizable.strings changed",
        )

        # 6. Negative controls: missing factory symbol, wrong box type, mismatched identity, symlink, missing bundle.
        missing_src = root / "MissingSymbol.swift"
        missing_dylib = root / "libMissingSymbol.dylib"
        missing_src.write_text("public func unrelated_symbol() -> Int { 1 }\n", encoding="utf-8")
        run_step(
            "compile missing-symbol dylib",
            ["swiftc", "-emit-library", "-target", target_triple, str(missing_src), "-o", str(missing_dylib)],
            cwd=root, env=base_env,
        )
        neg_missing = run_step(
            "negative missing symbol",
            [str(host_bin), "--dylib", str(missing_dylib), "--expect-id", PLUGIN_ID,
             "--expect-name", NAME, "--expect-version", VERSION, "--expect-sdk", str(sdk_dylib),
             "--expect-reset-marker", RESET_MARKER_B],
            cwd=root, env=base_env, expected_exit=1,
        )
        require("dlsym(machoo_create_plugin) failed" in neg_missing.stderr,
                f"Missing-symbol control wrong error:\n{neg_missing.stderr}")

        wrong_box_src = root / "WrongBox.swift"
        wrong_box_dylib = root / "libWrongBox.dylib"
        wrong_box_src.write_text(
            'import Foundation\n'
            '@_cdecl("machoo_create_plugin")\n'
            'public func machoo_create_plugin() -> UnsafeMutableRawPointer? {\n'
            '    Unmanaged.passRetained(NSObject()).toOpaque()\n'
            '}\n',
            encoding="utf-8",
        )
        run_step(
            "compile wrong-box dylib",
            ["swiftc", "-emit-library", "-target", target_triple, str(wrong_box_src), "-o", str(wrong_box_dylib)],
            cwd=root, env=base_env,
        )
        neg_box = run_step(
            "negative wrong box",
            [str(host_bin), "--dylib", str(wrong_box_dylib), "--expect-id", PLUGIN_ID,
             "--expect-name", NAME, "--expect-version", VERSION, "--expect-sdk", str(sdk_dylib),
             "--expect-reset-marker", RESET_MARKER_B],
            cwd=root, env=base_env, expected_exit=1,
        )
        require("did not return MacHooDynamicPluginBox" in neg_box.stderr,
                f"Wrong-box control wrong error:\n{neg_box.stderr}")

        neg_id = run_step(
            "negative mismatched identity",
            [str(host_bin), "--dylib", str(staged_dylib), "--expect-id", "dev.example.wrong-id",
             "--expect-name", NAME, "--expect-version", VERSION, "--expect-sdk", str(sdk_dylib),
             "--expect-reset-marker", RESET_MARKER_B],
            cwd=root, env=base_env, expected_exit=1,
        )
        require("manifest id mismatch" in neg_id.stderr, f"Identity-mismatch control wrong error:\n{neg_id.stderr}")

        sym_dylib = staged_dir / "symlink_plugin.dylib"
        os.symlink(staged_dylib, sym_dylib)
        neg_sym = run_step(
            "negative symlink dylib",
            [str(host_bin), "--dylib", str(sym_dylib), "--expect-id", PLUGIN_ID,
             "--expect-name", NAME, "--expect-version", VERSION, "--expect-sdk", str(sdk_dylib),
             "--expect-reset-marker", RESET_MARKER_B],
            cwd=root, env=base_env, expected_exit=1,
        )
        require("Refusing missing, symlinked" in neg_sym.stderr, f"Symlink control wrong error:\n{neg_sym.stderr}")

        # Missing adjacent resource bundle must return nil from factory and exit 1 cleanly (no trap/crash).
        missing_bundle_dir = root / "missing_bundle_stage"
        missing_bundle_dir.mkdir()
        missing_bundle_dylib = missing_bundle_dir / staged_dylib.name
        shutil.copy2(staged_dylib, missing_bundle_dylib)
        neg_missing_bundle = run_step(
            "negative missing adjacent bundle",
            [str(host_bin), "--dylib", str(missing_bundle_dylib), "--expect-id", PLUGIN_ID,
             "--expect-name", NAME, "--expect-version", VERSION, "--expect-sdk", str(sdk_dylib),
             "--expect-reset-marker", RESET_MARKER_B],
            cwd=root, env=base_env, expected_exit=1,
        )
        require("machoo_create_plugin returned nil" in neg_missing_bundle.stderr,
                f"Missing-bundle control wrong error:\n{neg_missing_bundle.stderr}")

        # Symlinked adjacent resource bundle must also be rejected cleanly with exit 1.
        sym_bundle_dir = root / "symlink_bundle_stage"
        sym_bundle_dir.mkdir()
        sym_bundle_dylib = sym_bundle_dir / staged_dylib.name
        shutil.copy2(staged_dylib, sym_bundle_dylib)
        os.symlink(staged_bundle, sym_bundle_dir / expected_bundle_name)
        neg_sym_bundle = run_step(
            "negative symlinked adjacent bundle",
            [str(host_bin), "--dylib", str(sym_bundle_dylib), "--expect-id", PLUGIN_ID,
             "--expect-name", NAME, "--expect-version", VERSION, "--expect-sdk", str(sdk_dylib),
             "--expect-reset-marker", RESET_MARKER_B],
            cwd=root, env=base_env, expected_exit=1,
        )
        require("machoo_create_plugin returned nil" in neg_sym_bundle.stderr,
                f"Symlink-bundle control wrong error:\n{neg_sym_bundle.stderr}")

    return {
        "ok": True,
        "sdk": str(sdk),
        "project": NAME,
        "pluginID": PLUGIN_ID,
        "runtimeReport": report_a,
        "relocatedResourcePixelDiffVerified": True,
        "expandedRenderSHA256MarkerA": report_a["expandedRenderSHA256"],
        "expandedRenderSHA256MarkerB": report_b["expandedRenderSHA256"],
        "negativeControls": [
            "missing_and_invalid_module_revisions",
            "failed_revision_with_stale_resources",
            "failed_activation_after_publish",
            "runtime_opt_in_without_local_sdk",
            "missing_symbol",
            "wrong_box_type",
            "mismatched_identity",
            "symlink_dylib",
            "missing_adjacent_bundle",
            "symlink_adjacent_bundle",
        ],
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local-sdk", default=None, help="Path to MacHooSDK checkout (defaults to this checkout).")
    parser.add_argument("--sdk-scratch", default=None, help="Optional reusable SwiftPM scratch directory for MacHooSDKRuntime.")
    args = parser.parse_args(argv)
    try:
        print(json.dumps(verify(args.local_sdk, args.sdk_scratch), indent=2, sort_keys=True))
    except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as exc:
        sys.stderr.write(f"verify_runtime.py failed: {exc}\n")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
