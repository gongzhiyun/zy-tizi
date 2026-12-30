# Tizi

<p align="center">
  <strong>基于 SwiftUI 与 <code>sing-box</code> 的独立 macOS 代理客户端</strong>
</p>

<p align="center">
  简体中文 | <a href="./README_EN.md">English</a>
</p>

<p align="center">
  <a href="https://github.com/gongzhiyun/zy-tizi/releases"><img src="https://img.shields.io/github/v/release/gongzhiyun/zy-tizi?label=Release" alt="Release"></a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-blue" alt="macOS 14.0+">
  <img src="https://img.shields.io/badge/Swift-6.0-orange" alt="Swift 6.0">
  <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MITNC--1.1-red" alt="License MITNC-1.1"></a>
</p>

Tizi 是原生 macOS 代理客户端，不依赖外部客户端或额外运行环境。`Tizi.app` 内置 `sing-box` 核心与分流规则库，并将个人配置保存在 `~/Library/Application Support/Tizi/`。

## 功能特性

Tizi 在 macOS 14.0 及以上版本提供以下核心能力：

- **独立应用包。** `Tizi.app` 内置 `sing-box` 核心与四份预编译 `.srs` 规则文件：`geosite-cn.srs`、`geosite-private.srs`、`geosite-category-ads-all.srs` 和 `geoip-cn.srs`。
- **原生界面与实时语言切换。** 界面采用 SwiftUI 构建，支持**浅色**、**深色**和**跟随系统**外观、可选毛玻璃窗口以及菜单栏快捷面板。你可以在**跟随系统**、**简体中文**和**English**之间实时切换，无需重启应用。
- **网络活动与网卡详情。** 查看实时流量曲线、应用级速率、延迟监测以及今日与本月流量统计。状态栏显示当前活跃物理网卡与接口名，例如 `VOS_5G en8` 或 `Wi-Fi en0`。点击状态栏可查看 IPv4 与 IPv6 地址、子网掩码、默认网关、DNS 服务器、MAC 地址以及其他活跃物理网卡，开启**隐私模式**时这些字段会自动打码。
- **智能分流与网站诊断。** 在**智能分流**、**全局代理**和**全部直连**三种模式之间切换。HTTPS 连接反复失败时，Tizi 会自动对比直连与代理路径，并将临时选路覆盖缓存 30 分钟。应用还提供连通性检测、网站选路诊断、Cloudflare 吞吐测速、自定义域名与服务规则，以及可选的广告与追踪域名拦截。如需关闭本地 DNS 识别或直连探测，请在**设置**中展开**高级设置**，关闭**使用本地 DNS 识别国内服务**或**允许直连探测**。
- **九种代理协议与原生 WireGuard。** 支持 VLESS（含 Reality 与 Vision）、VMess、Trojan、Shadowsocks、Hysteria2、TUIC、WireGuard、SOCKS5 和 HTTP。对于 WireGuard，Tizi 支持导入与导出 `.conf` 文件、解析 `wireguard://` 链接、`wg://` 链接和 Clash YAML，并可生成 Curve25519 密钥对。它还能生成兼容官方 WireGuard 客户端的二维码，并在不重启核心的情况下与其他协议热切换。
- **系统代理与 TUN 模式。** 系统代理和内置 TUN 核心共用一次授权。TUN 通过虚拟网卡接管应用与终端工具的网络流量。断开连接、退出应用或应用崩溃时，辅助服务会还原系统代理设置或停止 TUN 核心。
- **订阅管理与隐私控制。** 支持定时更新订阅、展示流量与到期状态、批量 HTTPS 延迟测速，以及导出和恢复配置备份。你还可以开启**隐私模式**或**全局快捷键**。启用全局快捷键后，按 `⌃⌥T` 开关代理，按 `⌃⌥M` 切换分流模式。

## 安装 Tizi

你可以直接下载 GitHub Releases 发布的 `.dmg` 安装包，也可以从源码构建 `Tizi.app`。

### 从发布版 DMG 安装

1. 前往 [GitHub Releases](https://github.com/gongzhiyun/zy-tizi/releases) 下载最新版本的 `.dmg` 安装包，例如 `Tizi-1.0.2-arm64.dmg`。
2. 打开 `.dmg` 文件，将 `Tizi.app` 拖入**应用程序**（`/Applications`）文件夹。
3. 如果 macOS 提示该 Ad-Hoc 签名应用"已损坏"或"无法验证开发者"，先在终端移除隔离属性，再重新打开 Tizi：

	```bash
	xattr -dr com.apple.quarantine /Applications/Tizi.app
	```

### 从源码构建

本地环境要求取决于你要执行的构建目标：

- 运行 `swift test` 需要 macOS 14.0 及以上版本，以及 Xcode 16 及以上版本提供的 Swift 6.0 工具链。
- 运行 `./scripts/build-app.sh` 打包 `Tizi.app` 需要 Xcode 26 及以上版本，因为 `xcrun actool` 需要编译分层图标 `Sources/Tizi/AppIcon.icon`。

按以下步骤从源码构建 `Tizi.app`：

1. 克隆仓库并进入项目根目录：

	```bash
	git clone https://github.com/gongzhiyun/zy-tizi.git
	cd zy-tizi
	```

2. 下载 `sing-box` 二进制文件、`.srs` 规则库与上游许可证文本到 `vendor/`：

	```bash
	./scripts/fetch-vendor.sh
	```

3. 运行单元测试：

	```bash
	swift test
	```

4. 构建独立应用包 `build/Tizi.app`：

	```bash
	./scripts/build-app.sh
	```

5. 可选步骤：直接安装到 `/Applications/Tizi.app`，或打包发布用 `.dmg` 与 `.sha256` 校验文件：

	```bash
	./scripts/build-app.sh --install
	./scripts/build-dmg.sh --reuse-app
	```

## 系统代理与 TUN 授权

把 Tizi 放入**应用程序**文件夹。首次使用系统代理或内置 TUN 核心时，按提示启用辅助服务。也可以在**设置 → 高级设置 → 系统代理与 TUN 辅助服务**中提前启用。

- **GitHub Releases 和 `--adhoc` 构建**会请求管理员授权，安装与当前版本绑定的辅助服务和内置核心。同一构建下，断开重连、切换模式、重启应用或重启 Mac 都可复用授权。更换构建后需为新版本重新授权。
- **证书签名构建**使用 macOS 的后台项目管理。首次注册后，在**系统设置 → 通用 → 登录项与扩展**中允许 Tizi 在后台运行。如果首次连接 TUN 时跳转到了系统设置，授权后返回 Tizi 重新连接。
- **自定义核心**每次启动 TUN 时仍需单独授权。要复用授权，请在高级设置的 `sing-box` 一栏点击**恢复默认**。

如需移除 Ad-Hoc 版安装的辅助服务，先断开连接并退出 Tizi，再在终端执行以下命令。下次使用系统代理或内置 TUN 时会重新请求授权。

```bash
sudo launchctl bootout system/com.tizi.client.proxy.adhoc
sudo rm -f /Library/LaunchDaemons/com.tizi.client.proxy.adhoc.plist \
  /Library/PrivilegedHelperTools/com.tizi.client.proxy.adhoc \
  /Library/PrivilegedHelperTools/com.tizi.client.proxy.adhoc.sing-box
```

## 发布新版本

项目遵循[语义化版本](https://semver.org/)。版本号保存在 [`VERSION`](./VERSION)，变更记录保存在 [`CHANGELOG.md`](./CHANGELOG.md)。

传入版本号参数时，`./scripts/release.sh` 会写入 `VERSION`；传入 `--tag` 时，脚本会在当前 `HEAD` 创建 Annotated Tag，但不会自动提交文件。打 Tag 前请先提交 `VERSION` 与 `CHANGELOG.md`，让 Tag 指向正式发布提交。如果尚未下载内置依赖，请先运行 `./scripts/fetch-vendor.sh`。

1. 更新 [`VERSION`](./VERSION) 与 [`CHANGELOG.md`](./CHANGELOG.md)，并将修改提交到 `main`。
2. 运行发布脚本，执行测试、打包 Ad-Hoc `.dmg` 与 `.sha256` 校验文件，并在当前 `HEAD` 创建 Tag：

	```bash
	./scripts/release.sh --tag
	```

	如果只想测试并打包而不创建 Tag，请运行 `./scripts/release.sh`。如需使用本机 `Apple Development` 证书签名本地 `.dmg`，请传入 `--dev-sign`。

3. 推送 `main` 分支与新 Tag，触发 [`.github/workflows/release.yml`](./.github/workflows/release.yml) 自动构建并发布 GitHub Release：

	```bash
	git push origin main --tags
	```

## 第三方组件

发布版安装包内置以下上游项目：

- [sing-box](https://github.com/SagerNet/sing-box) 提供代理核心可执行文件（`Contents/Resources/bin/sing-box`）。
- [sing-geosite](https://github.com/SagerNet/sing-geosite) 与 [sing-geoip](https://github.com/SagerNet/sing-geoip) 提供预编译 `.srs` 分流规则库（`Contents/Resources/rules/`）。

上游许可证详情请参阅[第三方组件声明](./THIRD_PARTY_NOTICES.md)。

## 许可协议

本项目源码采用 **MIT + No Capture License (MITNC-1.1)**（Source-Available 协议）。完整条款请参阅 [`LICENSE`](./LICENSE)。

- **允许范围。** 除被排除方外，任何个人或机构均可免费使用、复制、修改、合并、发布、分发、再授权及销售本作品。所有副本必须保留版权声明与完整协议文本。
- **排除范围。** 本协议向被排除方保留所有可保留权利，包括文本与数据挖掘权利。被排除方指利用公开作品训练通用 AI 模型，且对公众实施不对称研究限制或不对称 VIP 封锁的 AI 实验室或其控制集团。公开可验证地停止全部触发行为满 30 个连续日后，面向未来的授权自动恢复。
