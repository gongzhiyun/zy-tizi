# Tizi

<p align="center">
  <strong>Standalone macOS proxy client built with SwiftUI and <code>sing-box</code></strong>
</p>

<p align="center">
  <a href="./README.md">简体中文</a> | English
</p>

<p align="center">
  <a href="https://github.com/gongzhiyun/zy-tizi/releases"><img src="https://img.shields.io/github/v/release/gongzhiyun/zy-tizi?label=Release" alt="Release"></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue" alt="macOS 14.0+">
  <img src="https://img.shields.io/badge/Swift-6.0-orange" alt="Swift 6.0">
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MITNC--1.1-red" alt="License MITNC-1.1"></a>
</p>

Tizi is a native macOS proxy client with no external runtime dependencies. It bundles the `sing-box` core and routing rule sets inside `Tizi.app`, and it stores your settings in `~/Library/Application Support/Tizi/`.

## Features

Tizi provides these core capabilities on macOS 14.0 and later:

- **Self-contained app bundle.** `Tizi.app` embeds `sing-box` and four precompiled `.srs` rule sets: `geosite-cn.srs`, `geosite-private.srs`, `geosite-category-ads-all.srs`, and `geoip-cn.srs`.
- **Native interface and live language switch.** The app uses SwiftUI with **Light**, **Dark**, and **System** appearances, optional frosted glass windows, and a menu bar quick panel. You can switch between **System**, **简体中文**, and **English** without a restart.
- **Network activity and interface inspector.** View real-time traffic charts, per-app rates, latency telemetry, and daily or monthly usage summaries. The status bar shows the active physical network interface, such as `VOS_5G en8` or `Wi-Fi en0`. Click it to inspect IPv4 and IPv6 addresses, subnet mask, router, DNS servers, MAC address, and other active interfaces. **Privacy Mode** masks these values.
- **Smart routing and diagnostics.** Switch between **Smart Routing**, **Global Proxy**, and **Direct Only** modes. After repeated HTTPS failures, Tizi compares direct and proxy paths and caches the temporary override for 30 minutes. It also includes connectivity checks, website route diagnosis, Cloudflare throughput tests, custom domain and service rules, and optional ad and tracker blocking. You can disable **Use Local DNS for Domestic Services** or **Allow Direct Probing** in **Settings** under **Advanced Settings**.
- **Nine proxy protocols and native WireGuard.** Tizi supports VLESS with Reality and Vision, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, WireGuard, SOCKS5, and HTTP. For WireGuard, Tizi imports and exports `.conf` files, parses `wireguard://` links, `wg://` links, and Clash YAML, and generates Curve25519 key pairs. It also creates QR codes compatible with the official WireGuard app and switches between WireGuard and other protocols without a core restart.
- **System Proxy and TUN mode.** One approval covers both System Proxy and the built-in TUN core. TUN routes traffic from apps and terminal tools through a virtual interface. When you disconnect, quit, or the app crashes, the helper restores your proxy settings or stops the TUN core.
- **Subscriptions and privacy controls.** Schedule subscription updates, track traffic and expiration status, and run batch HTTPS latency tests. You can also export or restore configuration backups, turn on **Privacy Mode**, and enable **Global Shortcuts**. When enabled, `⌃⌥T` toggles the proxy and `⌃⌥M` switches routing modes.

## Install Tizi

You can install a prebuilt `.dmg` package from GitHub Releases or build `Tizi.app` from source.

### Install from a release DMG

1. Download the latest `.dmg` file, such as `Tizi-1.0.2-arm64.dmg`, from [GitHub Releases](https://github.com/gongzhiyun/zy-tizi/releases).
2. Open the `.dmg` file and drag `Tizi.app` into the **Applications** folder (`/Applications`).
3. If macOS blocks the ad-hoc signed app as damaged or unidentified, run this command in Terminal before you open Tizi:

	```bash
	xattr -dr com.apple.quarantine /Applications/Tizi.app
	```

### Build from source

Requirements depend on the build target:

- To run `swift test`, you need macOS 14.0 or later and Swift 6.0 from Xcode 16 or later.
- To package `Tizi.app` with `./scripts/build-app.sh`, you need Xcode 26 or later because `xcrun actool` compiles `Sources/Tizi/AppIcon.icon`.

Follow these steps to build `Tizi.app` from source:

1. Clone the repository and enter the project directory:

	```bash
	git clone https://github.com/gongzhiyun/zy-tizi.git
	cd zy-tizi
	```

2. Download `sing-box`, the `.srs` rule sets, and upstream license texts into `vendor/`:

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

5. Optional: install directly to `/Applications/Tizi.app`, or create a release `.dmg` and `.sha256` checksum:

	```bash
	./scripts/build-app.sh --install
	./scripts/build-dmg.sh --reuse-app
	```

## Authorize system proxy and TUN mode

Move Tizi to **Applications**. Follow the prompt the first time you use System Proxy or the built-in TUN core. You can also enable the helper in advance under **Settings → Advanced Settings → System Proxy and TUN Helper**.

- **GitHub Releases and `--adhoc` builds** ask for administrator approval to install the helper and bundled core for that build. The approval covers reconnects, mode changes, app relaunches, and Mac restarts. A different build requires fresh approval.
- **Certificate-signed builds** use macOS background items. After registration, allow Tizi to run in the background under **System Settings → General → Login Items & Extensions**. If the first TUN connection opens System Settings, reconnect in Tizi after approval.
- **Custom cores** require separate approval each time you start TUN. In Advanced Settings, click **Reset** next to `sing-box` to use the approved built-in core.

To remove the helper installed by an ad-hoc build, disconnect and quit Tizi, then run these commands in Terminal. Tizi will ask for approval the next time you use System Proxy or the built-in TUN core.

```bash
sudo launchctl bootout system/com.tizi.client.proxy.adhoc
sudo rm -f /Library/LaunchDaemons/com.tizi.client.proxy.adhoc.plist \
  /Library/PrivilegedHelperTools/com.tizi.client.proxy.adhoc \
  /Library/PrivilegedHelperTools/com.tizi.client.proxy.adhoc.sing-box
```

## Cut a release

Tizi uses [Semantic Versioning](https://semver.org/). The release version lives in [`VERSION`](./VERSION), and release notes live in [`CHANGELOG.md`](./CHANGELOG.md).

`./scripts/release.sh` writes `VERSION` when you pass a version argument and creates an annotated tag when you pass `--tag`. It does not commit files. Commit `VERSION` and `CHANGELOG.md` before you tag so the tag points to the release commit. Run `./scripts/fetch-vendor.sh` first if `vendor/` is empty.

1. Update [`VERSION`](./VERSION) and [`CHANGELOG.md`](./CHANGELOG.md), then commit the changes to `main`.
2. Run the release script to test, package an ad-hoc `.dmg` and `.sha256` checksum, and tag `HEAD`:

	```bash
	./scripts/release.sh --tag
	```

	To test and package without a tag, run `./scripts/release.sh`. To sign the local `.dmg` with your `Apple Development` certificate instead of `--adhoc`, pass `--dev-sign`.

3. Push `main` and the new tag so [`.github/workflows/release.yml`](./.github/workflows/release.yml) builds and publishes the GitHub Release:

	```bash
	git push origin main --tags
	```

## Third-party components

Release distributions bundle these upstream projects:

- [sing-box](https://github.com/SagerNet/sing-box) provides the proxy core binary (`Contents/Resources/bin/sing-box`).
- [sing-geosite](https://github.com/SagerNet/sing-geosite) and [sing-geoip](https://github.com/SagerNet/sing-geoip) provide precompiled `.srs` routing rule sets (`Contents/Resources/rules/`).

Read [Third-Party Notices](./THIRD_PARTY_NOTICES.md) for upstream license details.

## License

Tizi source code uses the **MIT + No Capture License (MITNC-1.1)**, a source-available license. Read the full terms in [`LICENSE`](./LICENSE).

- **Permitted uses.** Any person or entity that is not an Excluded Party may use, copy, modify, merge, publish, distribute, sublicense, and sell the Work free of charge. Copies must keep the copyright notice and full license text.
- **Excluded parties.** All rights, including text and data mining rights, are reserved against Excluded Parties. Excluded Parties are AI labs or controlled groups that train general-purpose AI models on public works and impose asymmetric research restrictions or VIP gating. Prospective rights resume automatically after 30 consecutive days of publicly verifiable cure.
