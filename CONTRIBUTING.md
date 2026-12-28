# Contribute to Tizi

This guide explains how to set up a local environment and submit changes to Tizi (`zy-tizi`).

## Prerequisites

Requirements depend on what you build:

- To run `swift test` and `swift build`, you need macOS 14.0 or later and Swift 6.0 from Xcode 16 or later.
- To package `build/Tizi.app` with `./scripts/build-app.sh`, you need Xcode 26 or later because `xcrun actool` compiles `Sources/Tizi/AppIcon.icon`.

## Set up your environment

Follow these steps to clone the repository, fetch bundled assets, run tests, and build the app:

1. Clone the repository and enter the project directory:

	```bash
	git clone https://github.com/gongzhiyun/zy-tizi.git
	cd zy-tizi
	```

2. Download `sing-box`, the `.srs` rule sets, and upstream license texts into `vendor/`, which `.gitignore` excludes from version control:

	```bash
	./scripts/fetch-vendor.sh
	```

3. Run the unit test suite:

	```bash
	swift test
	```

4. Build the standalone app bundle at `build/Tizi.app`:

	```bash
	./scripts/build-app.sh
	```

## Submission guidelines

Follow these rules before you open a pull request:

- Keep each pull request focused on one change and maintain Swift 6 strict concurrency (`Sendable`) compliance.
- Wrap all user-facing strings in `L10n.tr(...)` and add matching English translations in [`Sources/TiziCore/Localization/L10n.swift`](./Sources/TiziCore/Localization/L10n.swift).
- Run `swift test` locally and confirm all tests pass.
- Do not commit personal proxy configurations, subscription URLs, private keys, or generated files from `vendor/` or `build/`.
- Confirm that you can submit your contribution under the repository's [MIT + No Capture License (MITNC-1.1)](./LICENSE).
