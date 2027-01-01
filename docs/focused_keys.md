# Focused panel shortcuts

`SurfaceUpsertPayload.focusedKeys` lets a supporting host activate an existing button while its
`expandedPanel` has keyboard focus. The plugin receives the same button action and normal routing
metadata. The shortcut adds no parameters. Keep the button visible and usable with a pointer.
The reference server requires a wire 1.8 session and a granted `expandedPanel` permission, including
when the tree contains no data bindings. Version `1.8.0` alone does not imply host support. An
older reader may ignore the optional field and render the same tree.

## Example

```swift
import MacHooSDK
import MacHooUI

let panel = SurfaceUpsertPayload(
    pluginID: "dev.example.panel", surfaceID: "pad", kind: .expandedPanel, title: "Pad",
    node: .button(id: "apply", title: "Apply"),
    focusedKeys: [.init(key: .enter, actionID: "apply")]
)
try panel.validate()
```

A feature using `MacHooServices` can pass the same declaration to the surface API.

```swift
func publishPad(using services: MacHooServices) async throws {

    try await services.show(
        .expandedPanel, id: "pad", title: "Pad", node: .button(id: "apply", title: "Apply"),
        focusedKeys: [.init(key: .enter, actionID: "apply")]
    )

}
```

The payload below is the complete example without its message envelope.

```json
{
  "acceptedFileTypes": [],
  "acceptsFileDrops": false,
  "cameraCutoutLayout": "belowCamera",
  "focusedKeys": [{"actionID": "apply", "key": "enter"}],
  "kind": "expandedPanel",
  "metadata": {},
  "node": {"button": {"id": "apply", "parameters": {}, "role": "standard", "title": "Apply"}},
  "pluginID": "dev.example.panel",
  "surfaceID": "pad",
  "title": "Pad"
}
```

## Wire rules

Omit `focusedKeys` to declare no shortcuts. The original initializer still does this. When present,
the array contains 1–28 objects with exactly two string fields. Each `key` occurs once. Different keys
may share an `actionID`, for example `equals` and `enter`. An identifier contains 1–128 ASCII letters,
digits, periods, underscores, colons or hyphens and matches the button's `id` exactly.

| Semantic keys | Meaning |
| --- | --- |
| `digit0`, `digit1`, `digit2`, `digit3`, `digit4`, `digit5`, `digit6`, `digit7`, `digit8`, `digit9` | Digits |
| `decimal` | Local decimal separator, including period and comma layouts |
| `add`, `subtract`, `multiply`, `divide`, `percent`, `equals` | Arithmetic operators |
| `enter`, `delete`, `clear` | Return or keypad Enter, deletion and Clear |
| `openParenthesis`, `closeParenthesis`, `power`, `factorial`, `exponent`, `pi` | Scientific operations |
| `primaryMode`, `secondaryMode` | Optional host-defined mode choices with no reserved key equivalent |

## Validation and dispatch

Call `validate()` on the surface before publication. A shortcut must identify exactly one visible,
enabled, parameter-free button on the same panel. Another control or hidden button cannot share that
identifier. Panels containing a text field, secure field or text area cannot declare focused keys.

Keep targets outside conditional or conditionally enabled branches, disclosures, scrolling containers,
hover-only overlays and dialogs. Only the top layer of a layered stack can supply a target. Fully
transparent and zero-sized wrappers also exclude their contents. Style-only tint bindings are allowed.

Supporting hosts must preserve the current map across a node patch. Validate the merged tree with
`try existing.focusedKeys?.validate(for: existing.kind, node: updatedNode)` before committing it.
Reject the entire patch if a target becomes ineligible. Use a full upsert to change or remove the map.

Supporting hosts must check the active session, permission, panel focus and the button's current
visibility and enabled state again before dispatch. Leave text editing, system shortcuts, dismissal
and unmatched input to their normal responders. Stop dispatch on focus loss, replacement, dismissal,
permission loss or disconnect. Physical keys and layout interpretation stay local to the host.
The declaration grants no global input access and carries no raw characters, key codes, modifier masks,
wildcards, commands, event stream or action parameters.
