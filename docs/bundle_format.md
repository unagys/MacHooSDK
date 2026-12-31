# `.machooext` Bundle Format & Ed25519 Signing

Out-of-process extensions are packaged into self-contained `.machooext` directories:

```text
MyFeature.machooext/
├── extension.json      # ExtensionBundleManifest (formatVersion, PluginManifest, executableSHA256, backupSchema, resource limits)
├── signature.json      # Optional ExtensionBundleSignature (CryptoKit Ed25519 signature over canonical SHA-256 digest + keyID)
├── LICENSE.txt         # Optional feature license
├── README.md           # Optional documentation
└── bin/
    └── MyFeatureRunner # Executable binary verified by SHA-256
```

## Storage lifetime

Set `persistentData: true` when calling `ExtensionBundleTool.pack` or pass `--persistent-data` to
`machoo-dev pack` in project or binary mode. This adds a boolean to the manifest before signing.
With no option the packer omits the field, preserving the wire format of older bundles.

A supporting supervisor sets `MACHOO_DATA_LIFETIME=installation` and provides a private
`MACHOO_DATA_DIR` for the approved installation. Check the lifetime before relying on retention.
Older hosts may ignore the request and provide temporary storage. A plugin that cannot run without
durable state should decline activation in that case. Use [file storage](persistence.md) to open the
directory, verify its namespace, and import only explicitly authorized legacy keys. An installation
directory does not grant general file access or automatically move any existing preferences.

## CLI Commands

```bash
# 1. Pack & validate bundle integrity (SHA-256 + no symlinks / path traversal)
swift run machoo-dev pack \
  --id com.example.my-feature \
  --name "My Feature" \
  --version 1.0.0 \
  --binary .build/debug/MyFeatureRunner \
  --arg --feature \
  --arg my_feature \
  --output dist/MyFeature.machooext \
  --license LICENSE.txt \
  --readme README.md

swift run machoo-dev validate dist/MyFeature.machooext

# 2. Generate an Ed25519 publisher keypair, sign, and verify (v1.0+)
swift run machoo-dev keygen --key-id publisher-default --output ./publisher-key.json
swift run machoo-dev sign --bundle dist/MyFeature.machooext --key-file ./publisher-key.json
swift run machoo-dev verify-signature --bundle dist/MyFeature.machooext --key-id publisher-default --public-key <base64-public-key>
```

`ExtensionBundleTool.validateBundle(at:)` rejects symlinks, path traversal, non-executable binaries, malformed manifests, and SHA-256 mismatches. `ExtensionBundleVerifier.verify(bundleURL:trustedPublicKeys:)` additionally verifies the Ed25519 signature in `signature.json` over the canonical manifest + executable digest against pinned publisher public keys.
