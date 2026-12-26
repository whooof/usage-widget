# Contributing

Keep changes small, add a focused test for changed logic, then run:

```bash
swift build --package-path swift
./swift/scripts/test.sh
```

Requires a Swift 6 toolchain and matching macOS SDK. Tests use Swift Testing;
`test.sh` supports both full Xcode and Swift 6 Command Line Tools, including
CLT releases that omit the Foundation testing overlay. CI and release builds
select Xcode 26.2 explicitly and verify a universal Intel/Apple Silicon bundle.

To verify release packaging locally:

```bash
UNIVERSAL_BUILD=1 ./swift/scripts/build-app.sh
```

Do not commit usage logs, OAuth tokens, or local pricing overrides.
