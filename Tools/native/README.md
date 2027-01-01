# Develop a native extension

Create a standalone macOS package, edit your own SwiftUI views and run them locally. The package
includes an extension library, a development app (the Harness), focused tests and source watching.
The generated project is independent of this checkout.

## Start a project

Use macOS 14+, Swift 6+ and Python 3.9+. From the directory containing this README, choose an
unused destination, a PascalCase module name and your own reverse-DNS identifier.

```sh
python3 scripts/create.py --name DeskPanel --id dev.example.desk-panel --output "$HOME/DeskPanel"
cd "$HOME/DeskPanel"
python3 scripts/dev.py build
python3 scripts/dev.py test
python3 scripts/dev.py check
python3 scripts/dev.py watch
```

The first build resolves MacHooSDK 2.1.0 through SwiftPM. Keep the generated `Package.resolved`
with your project. For local SDK development, set `MACHOO_LOCAL_SDK` to an explicit SDK checkout.
Unset it when testing the public dependency again.

## Work on one feature

Open `Package.swift` in Xcode or edit the files in `Sources/DeskPanelExtension`. Change visible text
in `desk_panel.views.swift` and save. The development app relaunches when the build succeeds.
The generated README maps the plugin, model, Settings, motion and view files for your chosen name.

| Command after `python3 scripts/dev.py` | What happens |
| --- | --- |
| `build` | Builds the extension target and its dependencies. |
| `test` | Runs the extension test suite, including activation, persistent settings and animation cleanup. |
| `check` | Exercises the starter action with a disposable storage directory and reports JSON. |
| `run` | Launches the development app once. |
| `watch` | Builds that app, watches source and resource edits, and relaunches it after successful builds. |

During development, `run` and `watch` store settings under `.machoo-dev` in the project.
The harness uses `MockHostCapabilities`. Service calls run against test doubles. Register fixtures
in the Harness and cover both successful and denied operations in the target tests.

For a rewrite, keep existing user data and the shipping feature in place. Bring over one independent
Swift model and its views, move host calls behind the SDK context, and route actions through the
plugin. Replace the starter increment command and its assertions together. Adapt app-specific
dependencies individually. A view that requires an application singleton needs an explicit adapter.
Put localized strings and images in the extension's `Resources` directory and use `Bundle.module`.

## Try a service before connecting a host

From the toolkit directory, add the [playback example](Examples/service_lifecycle.swift) to the
test target of the project created above. For a different project, substitute its directory and
test target name.

```sh
cp -n Examples/service_lifecycle.swift "$HOME/DeskPanel/Tests/DeskPanelTests/"
cd "$HOME/DeskPanel"
python3 scripts/dev.py test
```

The example reads the current track, retains two subscriptions and disconnects them on disable.
One subscription fires once. The other receives each update. The action tests cover confirmation,
a track change, a refused command, an unrelated reply and a reply after disable. They use
`MockHostCapabilities` and leave real playback and your manifest untouched. An extension using a live
provider must declare the required permissions and handle a denied or revoked grant.

## Recovery and limitations

- Close the window or use Ctrl-C to end watch mode. A second writer for the same project is refused.
  Separate directories can run independently.
- A compilation error leaves the running process intact. Save a correction to try again.
  If the next build exits with an error before confirming activation, the watcher tries the previous
  working executable once. After a crash, save another change to launch a new process.
- The Harness restores data committed through `PluginStorage`. Unsaved SwiftUI state, open menus
  and in-flight tasks are process-local. Validate or migrate data before changing a stored schema.
  An unreadable state file or different plugin ID stops startup. Keep the file and correct the
  identifier or restore a compatible backup.
- The SwiftUI development process has your local account's privileges. Only build projects you trust.
  Its executable and the generated library are development artifacts. The workflow does not
  grant live service access, install a production extension or provide a distribution signature.

## Test this tooling

```sh
python3 -B -m unittest discover -s scripts -p 'test_*.py' -v
python3 scripts/verify_project.py
```

The verifier creates a disposable project, checks the resolved public revision, runs the starter
and service tests, and verifies that a new failing test is discovered. It then corrects that test
and checks the result. It also checks storage across launches and rejects corrupt, foreign and
unsupported data without changing the saved bytes. Pass `--local-sdk /path/to/MacHooSDK` to test
a local revision, or `--local-sdk ''` to ignore an existing `MACHOO_LOCAL_SDK` override.

For a live watch check, change a Swift file, introduce a compile error, fix it, then edit a resource.
Verify that the working window survives the compiler error and that saved settings survive the relaunch.
