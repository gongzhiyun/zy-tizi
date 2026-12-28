# Connect and disconnect proxy

Connect and disconnect starts and stops the embedded `sing-box` proxy core, binds and releases the local mixed HTTP/SOCKS5 listener, exposes the live Clash REST API, and updates the window title, Hero card, sidebar status dot, and toolbar button.

## Sub-features

- `connect-overview-switch` turns on the proxy via the Hero switch on `概览` and boots `sing-box`.
- `connect-live-listener` binds `127.0.0.1:<mixedPort>` and serves Clash API `/configs` and `/proxies/proxy`.
- `disconnect-overview-switch` turns off the proxy via the Hero switch and cleanly terminates `sing-box`.
- `connect-menu-command` toggles proxy connection from the `代理` menu bar command (`⇧⌘P`).
- `connect-toolbar-button` toggles proxy connection from the unified toolbar button on non-Overview tabs (`节点`, `连接`, `订阅`, `设置`).

## How to get to it (user POV)

- Toggle the switch in the Hero card on the `概览` tab (`连接代理` / `断开代理连接`).
- Click the toolbar status button (`连接` / `已连接` → `断开连接`) while viewing `节点`, `连接`, `订阅`, or `设置`.
- Choose `代理 → 连接代理` / `代理 → 断开连接` in the macOS menu bar (or press `⇧⌘P`).
- Toggle the switch in the menu bar popover (`MenuBarExtra`).

## Driving it with control-tizi

Preconditions:

- Isolated `TiziVerify.app` is launched with baseline seed (2 synthetic nodes, `autoSystemProxy: false`, `tunEnabled: false`) and `control-tizi doctor --run-dir "$RUN_DIR"` reports `OK`.
- Window is on `概览` and disconnected (`state` reports `sing_box_child_pids: []` and `mixed_port_listening: false`).

- **Capture disconnected baseline.** Run `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/01-before.ax.txt"`, `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/01-before.state.json"`, and `control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/01-before.png"`. Window title reads `概览 – 未连接` and switch `连接代理` has `value="0"`.
- **Connect via Overview switch.** Run `control-tizi ax toggle --run-dir "$RUN_DIR" --match "连接代理"` and wait ~1.5s for `sing-box` health check. Output reports `toggled before=0 after=1`.
- **Verify connected UI and live core.** Run `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/02-connected.ax.txt"`, `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/02-connected.state.json"`, and `control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/02-connected.png"`. AX tree shows switch `desc="断开代理连接"` with `value="1"`, subtitle containing `端口 <mixedPort>`, and connectivity strip (`连通性与出口`). `state` reports 1 child `sing-box` PID, `mixed_port_listening: true`, and `clash_api.mode: "Rule"` with `clash_api.selected_outbound: "node-11111111"`.
- **Disconnect via Overview switch.** Run `control-tizi ax toggle --run-dir "$RUN_DIR" --match "断开代理连接"` and wait ~1s for `processManager.stopAsync()`. Output reports `toggled before=1 after=0`.
- **Verify clean disconnect.** Run `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/03-disconnected.ax.txt"`, `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/03-disconnected.state.json"`, and `control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/03-disconnected.png"`. Window title returns to `概览 – 未连接`, `sing_box_child_pids` is `[]`, `mixed_port_listening` is `false`, and `clash_api` is `null`.
- **Connect via menu bar command.** Run `control-tizi ax menu --run-dir "$RUN_DIR" --menu "代理" --item "连接代理"`, wait ~1.5s, and verify `control-tizi state --run-dir "$RUN_DIR"` reports `mixed_port_listening: true`. Then run `control-tizi ax menu --run-dir "$RUN_DIR" --menu "代理" --item "断开连接"` and confirm `mixed_port_listening: false`.

## Gotchas

- The Hero switch accessibility description dynamically changes from `连接代理` (when disconnected) to `断开代理连接` (when connected). Match the exact state-appropriate label.
- Synthetic RFC 5737 (`198.51.100.10`) nodes have no real upstream proxy server, so after a few seconds `ConnectivityChecker` may mark the remote targets unreachable and show the orange `代理不可达` notice on `概览`. That is expected with synthetic nodes and does NOT mean `sing-box` failed; verify `sing_box_child_pids`, `mixed_port_listening`, and `clash_api` in `state`.
- Because `autoSystemProxy: false` in the verification seed, `概览` displays the expected inline notice `系统代理尚未开启，浏览器流量暂未经过代理`. Do NOT click `开启系统代理` in verification runs because it would invoke macOS authorization or alter host network preferences.
- The MenuBarExtra popover entry point is not driven by `control-tizi` when an identical `/Applications/Tizi.app` status item also lives in the system menu bar; report menu bar popover coverage as skipped unless explicitly verified.
