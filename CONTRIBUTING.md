# Contributing to Tizi / 参与贡献

Thanks for your interest in contributing to **Tizi** (`zy-tizi`)!

## Local Setup / 本地开发环境

- **macOS 14.0+**
- **Xcode 16+ / Swift 6.0**

```bash
git clone https://github.com/gongzhiyun/zy-tizi.git
cd zy-tizi

# Fetch bundled sing-box binary and .srs rule sets (ignored by git)
./scripts/fetch-vendor.sh

# Run unit tests
swift test

# Build standalone app bundle
./scripts/build-app.sh
```

## Guidelines / 提交规范

- Keep changes focused and maintain Swift 6 strict concurrency (`Sendable`) compliance.
- Wrap all user-facing strings in `L10n.tr(...)` and add matching English entries in `Sources/TiziCore/Localization/L10n.swift`.
- Run `swift test` before opening a Pull Request.
- Never commit personal proxy configs, subscription URLs, keys, or binaries inside `vendor/` / `build/`.
- All contributions are licensed under the repository's [MIT + No Capture License (MITNC-1.1)](./LICENSE).
