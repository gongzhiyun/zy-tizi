# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.0.0] - 2026-12-28

### Added
- Native macOS SwiftUI client (`macOS 14+`) with translucent frosted glass styling, light/dark/system appearance, and menu bar quick panel.
- Self-contained standalone `.app` bundle with embedded `sing-box` core and GeoSite / GeoIP / AdBlock `.srs` rule sets.
- Multi-protocol proxy support: VLESS (including Reality / Vision), VMess, Trojan, Shadowsocks, Hysteria2, TUIC, WireGuard, SOCKS5, and HTTP.
- Native WireGuard client support: `.conf` import/export, `wireguard://` / `wg://` links, Clash YAML, Curve25519 key-pair generation, QR code sharing, and zero-restart hot switching.
- Smart Routing, Global Proxy, and Direct Only modes with adaptive website route probing, custom domain/service rules, and optional ad/tracker blocking.
- Privileged System Proxy Helper (`SMAppService` + XPC with crash-safe recovery journal) and one-click TUN virtual interface mode with automatic watchdog cleanup.
- Network Activity dashboard with real-time traffic sparkline, per-app rates, latency monitoring, active connections inspector, website diagnostics, and Cloudflare throughput speed test.
- Specific network interface display in the status bar (`SCDynamicStore` / `SCNetworkInterface`) with clickable detail popover (IPv4/IPv6, subnet mask, router, DNS, MAC, active physical interfaces) and Privacy Mode masking.
- Live Chinese / English UI language switching (`System`, `简体中文`, `English`) without app restart.
- Subscription management with auto-update intervals, traffic/expiry badges, batch HTTPS latency testing, and backup/restore export.
