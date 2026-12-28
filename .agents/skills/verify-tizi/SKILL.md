---
name: verify-tizi
description: "对 Tizi 原生 macOS SwiftUI 代理客户端进行端到端隔离实机验证：在独立沙盒与独立 Bundle ID 下启动真实应用及内置 sing-box 核心，通过 macOS Accessibility 驱动界面并采集截图、AX 树、Clash API 与持久化配置证据。适用验证 Tizi UI、连接生命周期、分流模式、节点/订阅/设置改动。"
---

# Verify Tizi

Drive the real native macOS `Tizi` SwiftUI application and its embedded `sing-box` core end-to-end inside a fully isolated verification bundle without disturbing a live `/Applications/Tizi.app` session, `~/Library/Application Support/Tizi/`, macOS system proxy, TUN interfaces, or `TiziProxyHelper`.

Read [features/README.md](./features/README.md) before driving a feature, then follow the matching feature recipe under `features/`.

## Isolation Rules (Non-Negotiable)

- **Never drive or restart `/Applications/Tizi.app`.** The user's live macOS internet traffic may depend on `/Applications/Tizi.app` (`com.tizi.client`) and its `sing-box` / `TiziProxyHelper` processes.
- **Never kill by process name** (`killall Tizi`, `pkill sing-box`, etc.). Always terminate only the exact verification PID recorded in `$RUN_DIR/state.json` via `control-tizi cleanup`.
- **Two copies of `com.tizi.client` cannot coexist** because `TiziAppDelegate` enforces a single-instance guard on `Bundle.main.bundleIdentifier`. `control-tizi launch` solves this by assembling a disposable `$RUN_DIR/TiziVerify.app` with a unique bundle ID (`com.tizi.verify.<runid>`), ad-hoc signature (which `TiziProxyHelper` cryptographically rejects), isolated `CFFIXED_USER_HOME` / `HOME`, disposable free ports (`mixedPort` in `27890–27990`, `clashAPIPort` in `29090–29190`), and `autoSystemProxy: false` / `tunEnabled: false` / `globalHotkeysEnabled: false`.

## Launch

Build `Tizi` from the repo and start a fresh isolated instance with baseline seed data (2 synthetic RFC 5737 Shadowsocks nodes + 1 disabled sample subscription):

```bash
RUN_ID="run-$(date +%Y%m%d-%H%M%S)"
RUN_DIR="/tmp/tizi-verify-$RUN_ID"
EVIDENCE_DIR="/tmp/tizi-verify-evidence/$RUN_ID"

.agents/skills/verify-tizi/scripts/control-tizi launch \
  --run-dir "$RUN_DIR" \
  --evidence-dir "$EVIDENCE_DIR"
```

- Pass `--empty` to start from a completely empty node/subscription list (zero nodes, testing onboarding/empty states).
- Pass `--skip-build` only when `swift build --product Tizi` already succeeded for the current tree.
- **Ready condition:** `control-tizi launch` returns exit code `0` and prints JSON with `pid`, `bundle_id`, `data_dir`, `evidence_dir`, `mixed_port`, and `clash_api_port` only after `TiziVerify.app`'s main window is visible in WindowServer and its Accessibility tree is populated (`概览 – 未连接`).

## Doctor

Run this read-only check before driving (and immediately whenever anything looks off):

```bash
.agents/skills/verify-tizi/scripts/control-tizi doctor --run-dir "$RUN_DIR"
```

Doctor verifies all six preconditions without mutating state:
1. macOS Accessibility trust (`AXIsProcessTrusted`) is granted.
2. Recorded `pid` is alive and its executable path belongs to `$RUN_DIR/TiziVerify.app/Contents/MacOS/Tizi`.
3. `bundle_id` is NOT `com.tizi.client`.
4. `data_dir` resides inside `$RUN_DIR` (never `~/Library/Application Support/Tizi`).
5. No accidental `system-proxy-recovery.plist` exists in `data_dir`.
6. The main window has a live `CGWindowID`.

## Drive

Drive the live SwiftUI UI strictly through macOS Accessibility handles (`AXRole`, `AXDescription`, `AXTitle`, `AXHelp`) — never screen coordinates:

- **Inspect AX tree:**
  `control-tizi ax tree --run-dir "$RUN_DIR"`
- **Switch sidebar tab** (`概览`, `节点`, `连接`, `订阅`, `设置`):
  `control-tizi ax select-row --run-dir "$RUN_DIR" --match "节点"`
- **Toggle a SwiftUI switch** (`连接代理` / `断开代理连接`, `TUN 虚拟网卡`, `自动选择节点`):
  `control-tizi ax toggle --run-dir "$RUN_DIR" --match "连接代理"`
- **Press a button or segmented control item** (`智能分流`, `全局代理`, `全部直连`, `仅收藏`, `添加订阅`, `复制终端命令`):
  `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "全局代理"`
- **Invoke a macOS menu bar command** (`代理` → `连接代理`, `断开连接`, `概览`, `节点`, `连接`, `订阅`, `设置`):
  `control-tizi ax menu --run-dir "$RUN_DIR" --menu "代理" --item "连接代理"`
- **Fill a text or search field:**
  `control-tizi ax fill --run-dir "$RUN_DIR" --match "<field-desc>" --value "<text>" --contains`
- **Inspect runtime & persisted state** (child `sing-box` PID, TCP listener on `127.0.0.1:<mixedPort>`, live Clash API `/configs` & `/proxies/proxy`, and persisted JSON files under `$DATA_DIR`):
  `control-tizi state --run-dir "$RUN_DIR"`

## Evidence

Write all proof artifacts into `$EVIDENCE_DIR` (outside `$RUN_DIR` so teardown never deletes them). A valid proof satisfies all four standards:

1. **Real user path:** Trigger actions via `control-tizi ax` (`toggle`, `press`, `select-row`, `menu`, `fill`), never by editing JSON behind the app's back.
2. **Action + resulting state:** Capture both before and after states — an AX snapshot (`control-tizi ax tree > "$EVIDENCE_DIR/<step>.ax.txt"`) and a Retina window screenshot (`control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/<step>.png"`).
3. **Side effects verified independently:** Pair UI evidence with `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/<step>.state.json"` to prove real `sing-box` child lifecycle, real local TCP port listening, live Clash API mode/outbound state, and persisted `settings.json` / `nodes.json` / `subscriptions.json`.
4. **Honest boundaries:** Synthetic RFC 5737 (`198.51.100.x`) nodes prove real `sing-box` startup, local proxy listener binding, Clash API hot-switching, and UI/storage behavior without sending traffic over real proxy servers. Upstream internet reachability, macOS System Proxy authorization, and privileged TUN creation cannot be exercised in the isolated sandbox and must be reported as out of scope rather than claimed verified.

## Cleanup

Run cleanup after every verification run — including failed runs — so no verification process or port is left stranded:

```bash
.agents/skills/verify-tizi/scripts/control-tizi cleanup --run-dir "$RUN_DIR"
```

Cleanup sends `SIGTERM` exclusively to the recorded verification `app.pid` (invoking `TiziAppDelegate`'s `cleanupBeforeQuit()` to shut down its child `sing-box` gracefully), waits up to 4 seconds, cleans any surviving direct child PID, and deletes `$RUN_DIR` (`TiziVerify.app`, `home/`, `state.json`, `app.log`). **Cleanup never removes `$EVIDENCE_DIR`.** Always confirm `ls -la "$EVIDENCE_DIR"` after cleanup.

## Helpers

All helpers live under `.agents/skills/verify-tizi/scripts/`:

- [control-tizi](./scripts/control-tizi) (executable): Orchestrates isolated build/bundle/seed, `launch`, `doctor`, `ax`, `screenshot`, `state`, and `cleanup`. Auto-compiles `tizi-ax.swift` into `/tmp/tizi-verify-bin/tizi-ax` when missing or stale.
- [tizi-ax.swift](./scripts/tizi-ax.swift): Native Swift `AXUIElement` + `CGWindowList` helper invoked by `control-tizi`.
