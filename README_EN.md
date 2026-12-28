# Tizi

<p align="center">
  <strong>Native macOS SwiftUI Standalone Proxy Client</strong><br>
  Crafted for Apple-native translucency, minimal workflows, and zero external dependencies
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

---

## Highlights

- **100% Self-Contained Bundle**: `Tizi.app` embeds the `sing-box` core and GeoSite / GeoIP / AdBlock `.srs` rule sets with zero external app dependencies. All user data is stored cleanly in `~/Library/Application Support/Tizi/`.
- **Native macOS UI & Live Bilingual Switch**: Built in pure SwiftUI with Light / Dark / System appearance, translucent frosted glass surfaces, a menu bar quick panel, and instant **System / 简体中文 / English** language switching without restarting.
- **Network Activity & Active Interface Inspector**:
  - Real-time traffic sparkline, per-app throughput, latency telemetry, and daily/monthly usage summaries.
  - Displays the concrete active physical network adapter in the status bar (e.g., `VOS_5G en8`, `Wi-Fi en0`) with a clickable detail popover showing IPv4/IPv6, subnet mask, router, DNS, MAC address, and other active physical interfaces — fully integrated with Privacy Mode masking.
- **Smart Routing & Diagnostics**:
  - Supports **Smart Routing**, **Global Proxy**, and **Direct Only** modes.
  - Automatically compares direct vs. proxy paths on repeated HTTPS failures (cached for 30 minutes), with built-in connectivity probes, website route diagnosis, and Cloudflare throughput testing.
  - Custom direct/proxy domain rules, per-service overrides, and optional ad/tracker blocking (local DNS detection and direct probing can both be disabled in Advanced Settings).
- **Multi-Protocol & Native WireGuard Support**:
  - Supports VLESS (Reality / Vision), VMess, Trojan, Shadowsocks, Hysteria2, TUIC, WireGuard, SOCKS5, and HTTP.
  - First-class WireGuard support: `.conf` import/export, `wireguard://` / `wg://` links, Clash YAML, Curve25519 key-pair generation, official-app-compatible QR codes, and zero-restart hot switching across protocols.
- **System Proxy Helper & TUN Mode**:
  - Built-in `SMAppService` + XPC privileged System Proxy Helper with a crash-safe recovery journal so macOS proxy settings are always restored cleanly.
  - One-click TUN virtual interface mode capturing terminal tools (`curl`, `git`, `ssh`, `npm`, `brew`, `docker`) and system traffic, with automatic watchdog teardown on disconnect or quit requiring no second prompt.
- **Subscriptions & Privacy Mode**: Scheduled subscription auto-updates, traffic/expiration indicators, batch HTTPS latency testing, backup & restore, Privacy Mode masking, and global shortcuts.

---

## Installation

### Option 1: Download DMG Installer (Recommended)

Download the latest `.dmg` package (e.g., `Tizi-1.0.0-arm64.dmg`) from [GitHub Releases](https://github.com/gongzhiyun/zy-tizi/releases), open it, and drag `Tizi.app` into `Applications`.

> **macOS Gatekeeper Note**: For ad-hoc signed community releases, macOS may show a "damaged" or "unidentified developer" warning on first launch. Remove the quarantine attribute in Terminal before opening:
> ```bash
> xattr -dr com.apple.quarantine /Applications/Tizi.app
> ```

### Option 2: Build from Source

Requires **macOS 14.0+** and **Xcode 16+ / Swift 6.0**.

```bash
# 1. Clone the repository
git clone https://github.com/gongzhiyun/zy-tizi.git
cd zy-tizi

# 2. Download the bundled sing-box binary and .srs rule sets into vendor/
./scripts/fetch-vendor.sh

# 3. Run unit tests
swift test

# 4. Build the standalone build/Tizi.app bundle
./scripts/build-app.sh

# (Optional) Build and install to /Applications/Tizi.app
./scripts/build-app.sh --install

# (Optional) Build release .dmg installer and .sha256 checksum
./scripts/build-dmg.sh --reuse-app
```

---

## System Proxy & TUN Authorization

- **System Proxy Helper**: On first use, allow Tizi to run in the background under macOS **System Settings → General → Login Items & Extensions**, then verify **System Proxy Helper** shows **Enabled** in Tizi **Settings → Advanced Settings**. Tizi will then configure and restore system proxy settings automatically on connect, disconnect, and quit.
  - `scripts/build-app.sh` signs the app and helper with a local `Apple Development` identity when present, or falls back to ad-hoc signing (`--adhoc`) with interactive macOS authorization prompts.
- **TUN Mode**: Enabling TUN prompts once for macOS administrator approval (Touch ID supported) on connect. Disconnecting or quitting tears down the TUN core automatically via a lock/parent-PID watchdog with no additional prompt.

---

## Versioning & Releases

This project follows [Semantic Versioning](https://semver.org/). The single source of truth for the release version is [`VERSION`](./VERSION), with release history tracked in [`CHANGELOG.md`](./CHANGELOG.md).

```bash
# Test and build DMG + SHA-256 for the current VERSION
./scripts/release.sh

# Bump version, test, build DMG + SHA-256, and create an annotated git tag (e.g. v1.0.1)
./scripts/release.sh 1.0.1 --tag

# Push commits and tags (GitHub Actions automatically builds & publishes the GitHub Release)
git push origin main --tags
```

---

## Acknowledgements & Third-Party Components

- [sing-box](https://github.com/SagerNet/sing-box) — Universal proxy platform core
- [sing-geosite](https://github.com/SagerNet/sing-geosite) & [sing-geoip](https://github.com/SagerNet/sing-geoip) — Routing rule sets

See [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md) for upstream license details.

---

## License

This project is licensed under the **MIT + No Capture License (MITNC-1.1)** (source-available license) — see [`LICENSE`](./LICENSE) for full terms:

- **Permitted**: Everyone other than Excluded Parties is granted standard MIT rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell the Work while retaining copyright and license notices.
- **Excluded**: All rights (including text and data mining rights) are reserved against any AI lab or controlled group that trains general-purpose AI models on public works while imposing asymmetric research restrictions or VIP gating on the public (rights resume automatically after 30 consecutive days of publicly verifiable cure).
