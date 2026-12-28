# Tizi

<p align="center">
  <strong>原生 macOS SwiftUI 独立代理客户端</strong><br>
  追求 Apple 原生通透质感、极简交互与零外部依赖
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

---

## 特性亮点

- **完全独立自包含**：`Tizi.app` 内置 `sing-box` 核心与 GeoSite / GeoIP / 广告拦截 `.srs` 规则库，开箱即用、不依赖任何外部客户端；所有个人配置与数据均独立存于 `~/Library/Application Support/Tizi/`。
- **原生体验与双语界面**：纯 SwiftUI 构建，支持浅色 / 深色 / 跟随系统外观、动态毛玻璃效果、菜单栏快捷面板，以及 **跟随系统 / 简体中文 / English** 实时无缝切换（无需重启）。
- **网络活动与网卡详情**：
  - 实时流量曲线、应用级速率与累计流量统计；
  - 状态栏直接识别并显示当前活跃物理网卡名称与接口（如 `VOS_5G en8`、`Wi-Fi en0`），点击弹窗查看 IPv4 / IPv6、子网掩码、默认网关、DNS、MAC 与其他活动网卡，并联动隐私模式打码。
- **智能分流与网站诊断**：
  - 支持「智能分流 / 全局代理 / 全部直连」三种模式；
  - HTTPS 连接反复失败时自动对比直连与代理（临时选路保留 30 分钟），内置连通性检测、网站选路诊断与 Cloudflare 吞吐测速；
  - 支持自定义直连/代理域名、服务例外规则与可选广告域名拦截（可在「设置 → 高级设置」按需关闭本地 DNS 识别与直连探测）。
- **多协议与原生 WireGuard 支持**：
  - 支持 VLESS（含 Reality / Vision）、VMess、Trojan、Shadowsocks、Hysteria2、TUIC、WireGuard、SOCKS5、HTTP；
  - WireGuard 原生支持 `.conf` 导入导出、`wireguard://` / `wg://` 链接、Clash YAML、Curve25519 密钥对生成、官方 App 兼容二维码，并可与其他协议节点零重启热切换。
- **系统代理与 TUN 虚拟网卡**：
  - 内置 `SMAppService` + XPC 系统代理辅助服务与崩溃恢复日志，连接、断开与退出时自动安全还原系统代理；
  - 一键开启 TUN 虚拟网卡模式，直接接管终端（`curl` / `git` / `ssh` / `npm` / `brew` / `docker`）及全局流量，断开或退出时看门狗自动清理路由与进程且无需二次授权。
- **订阅管理与隐私模式**：支持订阅自动更新、流量与到期提醒、批量 HTTPS 延迟测速、配置备份与恢复、隐私打码模式与全局快捷键。

---

## 安装

### 方式一：下载安装包（推荐）

前往 [GitHub Releases](https://github.com/gongzhiyun/zy-tizi/releases) 下载最新版本的 `.dmg` 安装包（例如 `Tizi-1.0.0-arm64.dmg`），打开后将 `Tizi.app` 拖入 `Applications` 文件夹即可。

> **macOS 首次打开提示说明**：如果下载的是社区 Ad-Hoc 签名版本，macOS 可能会提示“已损坏”或“无法验证开发者”。可在终端执行以下命令移除隔离属性后再打开：
> ```bash
> xattr -dr com.apple.quarantine /Applications/Tizi.app
> ```

### 方式二：从源码构建

需要 **macOS 14.0+** 与 **Xcode 16+ / Swift 6.0** 工具链。

```bash
# 1. 克隆仓库
git clone https://github.com/gongzhiyun/zy-tizi.git
cd zy-tizi

# 2. 拉取内置 sing-box 核心与 .srs 规则文件到 vendor/
./scripts/fetch-vendor.sh

# 3. 运行全部单元测试
swift test

# 4. 构建独立自包含的 build/Tizi.app
./scripts/build-app.sh

# （可选）直接安装到 /Applications/Tizi.app
./scripts/build-app.sh --install

# （可选）打包发布用 .dmg 安装包与 .sha256 校验文件
./scripts/build-dmg.sh --reuse-app
```

---

## 系统代理与 TUN 授权说明

- **系统代理辅助服务**：首次使用系统代理时，请在 macOS「系统设置 → 通用 → 登录项与扩展」中允许 Tizi 在后台运行，然后在 Tizi「设置 → 高级设置」确认「系统代理辅助服务」显示为「已启用」。之后连接、断开和退出均会自动管理并还原系统代理。
  - 构建脚本会优先使用本机 `Apple Development` 证书签名主程序与辅助服务；若无可用证书或指定 `--adhoc`，应用会自动退回到系统逐次授权方式。
- **TUN 模式**：开启 TUN 连接时会弹出原生 macOS 管理员授权（支持触控 ID），断开或退出时由看门狗自动清理，无需再次授权。

---

## 版本管理与发布流程

项目采用语义化版本（[SemVer](https://semver.org/)），版本号统一由根目录 [`VERSION`](./VERSION) 文件维护，更新记录见 [`CHANGELOG.md`](./CHANGELOG.md)。

```bash
# 使用当前 VERSION 构建并验证测试 + DMG 安装包 + SHA-256
./scripts/release.sh

# 更新版本号、构建 DMG 校验并自动创建 Annotated Tag（例如 v1.0.1）
./scripts/release.sh 1.0.1 --tag

# 推送代码与 Tag（触发 GitHub Actions 自动构建并发布 GitHub Release）
git push origin main --tags
```

---

## 致谢与第三方组件

- [sing-box](https://github.com/SagerNet/sing-box)：高性能通用代理核心
- [sing-geosite](https://github.com/SagerNet/sing-geosite) & [sing-geoip](https://github.com/SagerNet/sing-geoip)：分流规则库

详情请参阅 [`THIRD_PARTY_NOTICES.md`](./THIRD_PARTY_NOTICES.md)。

---

## 许可协议

本项目源码采用 **MIT + No Capture License（MITNC-1.1）**（Source-Available 协议），完整条款见 [`LICENSE`](./LICENSE)：

- **允许**：除被排除方外，任何个人或机构均可免费使用、复制、修改、分发、再授权及商用（需保留版权声明与完整协议条款）。
- **排除**：不向利用公开作品训练通用 AI 模型且对公众实施不对称研究限制或 VIP 封锁的 AI 实验室及其关联方授予任何抓取、训练、评测或使用权利（公开可验证地停止相关行为满 30 天后自动恢复授权）。
