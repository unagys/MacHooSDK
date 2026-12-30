# `.machooext` Bundle Format

Out-of-process extensions can be packaged into self-contained `.machooext` directories:

```text
MyFeature.machooext/
├── extension.json      # ExtensionBundleManifest (formatVersion, PluginManifest, executableSHA256, backupSchema, resource limits)
├── LICENSE.txt         # Optional feature license
├── README.md           # Optional documentation
└── bin/
    └── MyFeatureRunner # Executable binary verified by SHA-256
```

## CLI Commands

```bash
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
```

`ExtensionBundleTool.validateBundle(at:)` rejects symlinks, path traversal, non-executable binaries, malformed manifests, and SHA-256 mismatches.
