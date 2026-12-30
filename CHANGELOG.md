# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.5] - 2026-12-30

### Changed

- System Proxy and the built-in TUN core now share one administrator approval. GitHub releases install the helper on first use and reuse it across reconnects and restarts. A different ad-hoc build needs fresh approval. Custom TUN cores still require approval for each launch.
- The helper stops the built-in TUN core when you disconnect, quit Tizi, or the app crashes.

### Fixed

- The System Proxy button stays green while the proxy is on, even when another window has focus.

## [1.0.4] - 2026-12-29

### Fixed

- Reduced background CPU usage by pausing chart and timer updates when the main window or menu bar panel is hidden. Traffic recording and the optional menu bar speed display continue to work.
- Reduced redraws in **Network Activity** by updating per-app rates separately from the main chart. Connection polling also spends less time parsing timestamps.

## [1.0.3] - 2026-12-29

### Fixed

- Fixed an immediate launch crash (`SIGTRAP` in `static NSBundle.module`) on `.app` bundles built with SwiftPM's `native` build system (such as GitHub Actions `macos-26` release DMGs) by replacing `Bundle.module` in `TiziLogo` with `AppResources.bundledResourceURL`, supporting both flat and nested `Tizi_Tizi.bundle` layouts under `Contents/Resources/` with graceful icon fallback.
- Improved core process lifecycle and recovery handling across network interface changes, privileged `TiziProxyHelper` fingerprint refreshes, mixed-port availability checks, global hotkey cleanup, and buffered ANSI-stripped core logs.
- Made `scripts/build-app.sh` fail fast when `Tizi_Tizi.bundle` or required `.srs` rule sets are missing, and added strict `--version` validation across build scripts.

### Changed

- Improved UI and runtime responsiveness with peak-preserving sparkline downsampling, non-blocking asynchronous `ConfigStore` persistence, reduced connection/node list recomputation, and shared ephemeral `URLSession` configuration.
- Updated build and release tooling: parallelized rule/license downloads and `sing-box` version checks in `scripts/fetch-vendor.sh`, switched DMG compression to `ULFO`, added `TIZI_SIGN_IDENTITY` and hardened-runtime signing for embedded `sing-box` in `scripts/build-app.sh`, and refined SemVer and build-number handling in `scripts/release.sh`.

## [1.0.2] - 2026-12-28

### Added

- `Tizi-LICENSE.txt`, `THIRD_PARTY_NOTICES.md`, full `GPL-3.0.txt`, and upstream `sing-box`, `sing-geosite`, and `sing-geoip` license notices bundled in `Tizi.app/Contents/Resources/Licenses/` via `scripts/fetch-vendor.sh` and `scripts/build-app.sh`.

### Changed

- Switched the source code license to the MIT + No Capture License (`MITNC-1.1`).
- Rewrote `README.md`, `README_EN.md`, `CONTRIBUTING.md`, and `THIRD_PARTY_NOTICES.md` with clear ad-hoc and certificate-signed system proxy instructions, Xcode 26 packaging requirements, and upstream source links.

## [1.0.1] - 2026-12-28

### Added

- Layered macOS app icon (`Sources/Tizi/AppIcon.icon`) and shared vector Tizi logo across the app.

### Changed

- Adjusted main window spacing and made the **Network Activity** throughput chart adapt to available window space.
- Removed raw subscription URLs from subscription list cards while keeping URLs in the edit sheet and copy action. Moved the update time and node diff onto one aligned row.
- Updated **Network Activity** and main window toolbar controls for macOS Liquid Glass. Replaced solid active toggle pills with semantic icon-tinted glass buttons, unified button typography and icon scale, and aligned the appearance toggle glyph with the toolbar menu icon.

## [1.0.0] - 2026-12-28

### Added

- Native macOS SwiftUI client for macOS 14.0 and later with optional frosted glass windows, **Light**, **Dark**, and **System** appearances, and a menu bar quick panel.
- Standalone `Tizi.app` bundle with an embedded `sing-box` core and precompiled GeoSite, GeoIP, and ad-blocking `.srs` rule sets.
- Support for nine proxy protocols: VLESS with Reality and Vision, VMess, Trojan, Shadowsocks, Hysteria2, TUIC, WireGuard, SOCKS5, and HTTP.
- Native WireGuard client for `.conf` import and export, `wireguard://` and `wg://` links, Clash YAML, Curve25519 key-pair generation, QR code sharing, and hot switching without a core restart.
- **Smart Routing**, **Global Proxy**, and **Direct Only** modes with adaptive website route probing, custom domain and service rules, and optional ad and tracker blocking.
- Privileged `SMAppService` XPC System Proxy Helper (`TiziProxyHelper`) with a crash-recovery journal, plus TUN virtual interface mode with a parent-PID and lock-file watchdog.
- **Network Activity** dashboard with real-time traffic charts, per-app rates, latency telemetry, active connections inspector, website diagnostics, and Cloudflare throughput testing.
- Active physical network interface status bar item (`SCDynamicStore` and `SCNetworkInterface`) with a detail popover for IPv4, IPv6, subnet mask, router, DNS, MAC address, and other active interfaces, masked in **Privacy Mode**.
- Live interface language switching across **System**, **简体中文**, and **English** without restarting the app.
- Subscription management with scheduled updates, traffic and expiration badges, batch HTTPS latency testing, and configuration backup and restore.
