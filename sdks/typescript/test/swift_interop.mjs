// Invoked by the Python integration harness with a private headless Swift simulator.
import assert from "node:assert/strict";
import { MacHooClient, MacHooUI as ui, binding_vocabularies as fields } from "../src/index.mjs";

const [socket_path, version] = process.argv.slice(2);
assert.ok(socket_path && version, "Use the Swift interop harness with an isolated socket.");
const modern = version === "1.8.0";
const grants = ["ipc", "expandedPanel", "mediaRead", "mediaControl", "weather", "systemEvents",
  "activeApp", "calendar", "devices", "systemStats"];
const client = new MacHooClient({

  pluginID:          "dev.machoo.interop.node",
  clientName:        "Node interop",
  socketPath:        socket_path,
  protocolVersion:   version,
  permissions:       modern ? grants : ["ipc", "expandedPanel"],
  reportPermissions: modern,

});

function accepted(reply) {

  assert.equal(reply.protocolVersion, version);
  assert.equal(reply.type, "ack", JSON.stringify(reply));
  assert.equal(reply.payload.accepted, true);

}

const panel = { surfaceID: "status", kind: "expandedPanel", title: "Status" };
const nodes = [

  ...fields.text_sources.map((field) => ui.boundText(field)),
  ...fields.image_sources.map((field) => ui.boundImage(field)),
  ...fields.symbol_sources.map((field) => ui.boundSymbol(field)),
  ...fields.progress_sources.map((field) => ui.boundProgress(field)),
  ...fields.list_sources.map((field) => ui.boundList(field)),
  ...fields.native_actions.map((command) => ui.boundAction(command, "Control")),
  ...fields.native_toggles.map((control) => ui.boundToggle(control, "Toggle")),
  ...fields.simple_conditions.map((condition) => ui.boundWhen(condition, ui.divider())),

];
for (const domain of fields.binding_domains) {

  for (const state of fields.binding_statuses) {

    nodes.push(ui.boundWhen(ui.statusCondition(domain, state), ui.divider()));

  }

}

try {

  accepted(await client.connect());
  if (modern) {

    assert.deepEqual(new Set(client.grantedPermissions), new Set(grants));
    for (const node of nodes) accepted(await client.upsertSurface({ ...panel, node }));

  } else {

    await assert.rejects(() => client.upsertSurface({ ...panel, node: ui.boundText("musicTitle") }));

  }
  accepted(await client.upsertSurface({ ...panel, node: ui.keyed("item", ui.text("Initial")) }));
  accepted(await client.patchSurface({

    ...panel,
    patches: [["item", modern ? ui.boundText("musicTitle") : ui.text("Updated")]],

  }));
  accepted(await client.dismissSurface(panel));
  process.stdout.write(JSON.stringify(modern ? nodes : []));

} finally {

  client.close();
  assert.equal(client.grantedPermissions, null);

}
