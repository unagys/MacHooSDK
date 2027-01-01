# Standalone Extension Projects (`machoo` / `machoo-dev`)

`MacHooSDK` includes a standalone project workflow so extension authors can create, build, test, preview, inspect, simulate, hot-reload, package, and validate out-of-process macOS extensions without private host source code.

Both `machoo` and `machoo-dev` invoke the same CLI executable with identical capabilities, while preserving backward compatibility with existing `machoo-dev` commands (`init`, `pack --binary`, `validate <bundle>`, `test`, `dev --package ... --product ...`, `keygen`, `sign`, `verify-signature`, `crl`, `doctor`, `install`, `uninstall`, `logs`, `status`).

## Quickstart

```bash
# 1. Create a standalone extension project
machoo create focus-timer --template notch
cd focus-timer

# 2. Build and run unit/harness tests
machoo build
machoo test

# 3. Preview or inspect live against an isolated machoo-sim socket
machoo preview
machoo inspect
machoo simulate

# 4. Hot-reload against a running host socket
machoo dev

# 5. Package and validate the .machooext bundle
machoo pack
machoo validate
```

## Project Layout

Running `machoo create <slug>` scaffolds a self-contained Swift 6.0 / macOS 14 SwiftPM package and refuses to overwrite existing files or non-empty directories:

```text
focus-timer/
├── .gitignore
├── LICENSE.txt
├── Package.swift
├── README.md
├── machoo.project.json
├── Sources/
│   ├── FocusTimerPlugin/
│   │   └── focus-timer.plugin.swift
│   └── FocusTimerRunner/
│       ├── runner.runtime.swift
│       └── runner.entry.swift
└── Tests/
    └── FocusTimerPluginTests/
        └── focus-timer.tests.swift
```

### Local SDK Override (`MACHOO_LOCAL_SDK`) vs Remote Builds

Generated `Package.swift` manifests never hardcode local or private filesystem paths:

- **Local development / offline CI:** export `MACHOO_LOCAL_SDK=/path/to/MacHooSDK` to resolve `.package(path: ...)` dynamically (matching the checkout's directory basename as the SwiftPM package identity).
- **Remote / standalone builds:** when `MACHOO_LOCAL_SDK` is unset, `Package.swift` resolves `https://github.com/unagys/MacHooSDK.git` pinned to the public 2.2 (wire 1.8) revision `537225e312f098e4c3d6a7f87eea581c60f81b13`.

Use the same SwiftPM settings for build, test, preview and pack. Explicit SwiftPM arguments after
`--` override `MACHOO_BUILD_SYSTEM` and `MACHOO_BUILD_DIR`. For example, if the project was compiled
with `--build-system native`, export `MACHOO_BUILD_SYSTEM=native` before `machoo preview --no-build`
or `machoo pack --no-build`. A missing binary is an error. The CLI never selects a stale binary from
a different build configuration.

## Built-in Templates

List all templates with `machoo list --templates` (or `machoo create --list-templates`):

| Template | Aliases | Default Permissions | Activation Policy | Default Scenario |
| --- | --- | --- | --- | --- |
| `blank` | `empty`, `minimal` | `.ipc` | `.alwaysOn` | `blank` |
| `notch` | `activity`, `island` | `.ipc`, `.expandedPanel` | `.alwaysOn` | `notch-activity` |
| `floating` | `popover`, `card` | `.ipc`, `.floatingPopover` | `.alwaysOn` | `floating-card` |
| `desktop-widget` | `desktop_widget`, `widget` | `.ipc`, `.pinnedMiniWidget`, `.systemStats` | `.alwaysOn` | `desktop-widget` |
| `music` | `media`, `player` | `.ipc`, `.mediaRead`, `.mediaControl`, `.mediaLyrics`, `.audioDevice`, `.floatingPopover` | `.alwaysOn` | `media-playing` |
| `menu-bar` | `menubar`, `menu_bar` | `.ipc`, `.menuBarExtra` | `.alwaysOn` | `menu-bar` |
| `automation` | `launcher`, `mcp`, `ondemand` | `.ipc`, `.launcher`, `.mcpTools`, `.urlRoutes` | `.onDemand([.launcherQuery, .urlRoute], 60s)` | `automation` |
| `settings` | `preferences` | `.ipc`, `.settingsForm` | `.alwaysOn` | `settings` |

## Project Descriptor (`machoo.project.json`)

Commands run inside a project (or any subdirectory of it) automatically discover `machoo.project.json` by walking upward from the working directory, or accept `--project <path>`.

The descriptor stores exact metadata preserved across `build`, `dev`, `preview`, `inspect`, `simulate`, `pack`, and `validate`:

- `schemaVersion`: descriptor schema version (`1`).
- `slug` & `template`: normalized slug and scaffold template identifier.
- `package`: `packageName`, `libraryTarget`, `executableProduct`, `testTarget`, `watchDirectory`, and `launchArguments`.
- `manifest`: exact `PluginManifest` metadata (`id`, `name`, `version`, `summary`, `author`, `homepageURL`, `category`, `symbolName`, `minimumSDKVersion`, `requiredPermissions`, `keywords`, `activationPolicy`).
- `bundle`: `bundleName`, `outputDirectory`, `backupSchema`, `idleTimeoutSeconds`, `maxMemoryMB`, `licenseFile`, and `readmeFile`.

To preview an existing SwiftPM executable without generating a project descriptor, use
`machoo preview --package . --product WidgetRunner --watch Sources/Widget -- --mode compact`.
The simulator supplies the socket through `MACHOO_IPC_SOCKET`. Arguments after `--` go to the runner.
The runner must acknowledge activation using the SDK lifecycle. `--headless` runs without a window.
`--self-check` checks the simulator endpoint and build only, without starting the extension.
Preview refuses the standard host socket even if the host is offline. Set `MACHOO_BUILD_JOBS`
to a positive integer to limit SwiftPM parallelism for builds, tests and reloads.

If an edit fails to compile, the current process stays active. Save the corrected source to retry.
The first build after a compiler error asks SwiftPM to regenerate the build plan. This lets a
single-file executable restore its `@main` entry point without clearing the build directory.

Project packing validates a staged bundle before atomically publishing it. An existing destination
must be a valid build of the same extension with no extra files. Choose a new `--output` to preserve
an edited, signed, damaged or unrelated directory. A failed build leaves the existing bundle intact.
- `preview`: default `scenario` and `surfaceKind`.

## Isolated Preview, Inspector, and Scenarios

`preview`, `inspect`, and `simulate` reuse `machoo-sim` and `HotReloadOrchestrator` over a dedicated `0700` temporary Unix socket (`/tmp/mh-<pid>-<nonce>/sim.sock`):

- They **never** implicitly connect to the user's default host socket (`~/Library/Caches/dev.machoo/host.sock` or `MACHOO_IPC_SOCKET`).
- `machoo preview` launches `machoo-sim --socket <isolated> [--scenario <id>]` and hot-reloads the extension against it.
- `machoo inspect` prints project and bundle inspection metadata and launches `machoo-sim --socket <isolated> --inspect [--scenario <id>]` (pass `--static` or `--json` for non-interactive metadata output).
- `machoo simulate [<scenario>]` forwards `--scenario <id>` to `machoo-sim` (pass `--list` to inspect scenario identifiers).
- Closing the simulator window or pressing `Ctrl-C` (`SIGINT`/`SIGTERM`) terminates the managed `machoo-sim` child and removes the isolated temporary socket directory.
- Pass `--headless` to run the simulator and extension together without displaying a window. The CLI delivers the selected scenario after each runner confirms readiness. An explicit preview socket path must be unused.
- Pass `--self-check` for headless verification without opening a simulator window. Pass `--sim-bin <path>` or set `MACHOO_SIM_BIN` if `machoo-sim` is not next to `machoo` or on `PATH`.

## Hot-Reload Signal Contract

Every generated executable hosts its `MacHooPlugin` with `MacHooOutOfProcessRunner`:

The generated entry point calls `runner.runUntilStopped()` once. The SDK owns each transition.

1. `runner.start()` connects, completes the wire handshake, activates the plugin, restores any pending reload state, and sends `reload.notice(phase: .ready)`.
2. `SIGUSR1` invokes `runner.stop(preparingForReload: true)` so the runner saves `captureReloadState()` and sends `reload.notice(phase: .prepare)` before exiting `0`.
3. `SIGTERM`, `SIGINT`, or host socket disconnect invokes `runner.stop(preparingForReload: false)` for clean deactivation and exit `0`.

## Command Reference

```bash
machoo create <slug> [--template <name>] [--dir <path>] [--name <Title>] [--id <rev-dns>] [--author <Author>] [--activation alwaysOn|onDemand]
machoo build [--project <path>] [--product <exec>] [-- <swift-build-args...>]
machoo test [--project <path> | --package <dir>] [--filter <pattern>] [-- <swift-test-args...>]
machoo preview [--project <path>] [--scenario <id>] [--inspect] [--once] [--self-check] [--headless] [--socket <path>] [--sim-bin <path>]
machoo inspect [--project <path>] [--scenario <id>] [--static] [--json] [--once] [--self-check] [--headless] [--socket <path>] [--sim-bin <path>]
machoo simulate [<scenario>] [--project <path>] [--scenario <id>] [--inspect] [--list] [--once] [--self-check] [--headless] [--socket <path>] [--sim-bin <path>]
machoo dev [--project <path>] [--package <dir> --product <exec>] [--watch <dir>] [--socket <path>] [--once] [-- <args...>]
machoo pack [--project <path>] [--output <out.machooext>] [--no-build] [-- <swift-build-args...>]
machoo validate [<bundle.machooext>] [--project <path>] [--project-only]
machoo list [--dir <path>] [--templates] [--json]
```

## Running the Integration Tests

From the `MacHooSDK` repository root:

```bash
swift build --build-system native -j 4 --product machoo --product machoo-dev --product machoo-sim
swift test --build-system native -j 4 --filter MacHooProjectIntegrationTests
```
