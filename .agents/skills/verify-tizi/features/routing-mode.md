# Switch routing mode

Switch routing mode changes how Tizi routes traffic between `智能分流` (`Rule`), `全局代理` (`Global`), and `全部直连` (`Direct`), hot-applying the new mode to a running `sing-box` instance via Clash API and persisting it to `settings.json`.

## Sub-features

- `mode-overview-segmented` switches routing mode using the `AppleSegmentedControl` buttons on `概览`.
- `mode-hot-apply` updates the live Clash API `/configs` `mode` without restarting `sing-box`.
- `mode-persist` writes the selected mode (`rule`, `global`, `direct`) to `settings.json`.
- `mode-settings-picker` switches routing mode from the `分流方式` picker in `设置`.

## How to get to it (user POV)

- Click `智能分流`, `全局代理`, or `全部直连` inside the `节点与分流` card on `概览`.
- Change the `分流方式` picker under `网络` in `设置`.
- Choose `代理 → 分流方式` in the macOS menu bar.
- Choose a mode in the menu bar popover segmented control.

## Driving it with control-tizi

Preconditions:

- Isolated `TiziVerify.app` is healthy (`control-tizi doctor --run-dir "$RUN_DIR"` reports `OK`) and connected (`sing_box_child_pids` has 1 PID and `clash_api.mode` is `"Rule"`).

- **Record initial core PID.** Run `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/mode-before.state.json"`. Note `sing_box_child_pids[0]`, `settings_summary.routingMode: "rule"`, and `clash_api.mode: "Rule"`.
- **Switch to Global mode.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "全局代理"` and wait 0.5s.
- **Verify hot switch to Global.** Run `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/mode-global.state.json"` and `control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/mode-global.png"`. Confirm `sing_box_child_pids[0]` is unchanged (hot switch, no restart), `settings_summary.routingMode` is `"global"`, and `clash_api.mode` is `"Global"`.
- **Switch to Direct mode.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "全部直连"` and wait 0.5s.
- **Verify hot switch to Direct.** Run `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/mode-direct.state.json"`. Confirm `sing_box_child_pids[0]` is unchanged, `settings_summary.routingMode` is `"direct"`, and `clash_api.mode` is `"Direct"`.
- **Restore Smart Routing.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "智能分流"` and confirm `clash_api.mode` returns to `"Rule"` and `settings_summary.routingMode` returns to `"rule"`.

## Gotchas

- `AppleSegmentedControl` exposes each mode as an individual `AXButton` (`desc="智能分流"`, `desc="全局代理"`, `desc="全部直连"`) rather than an `AXRadioGroup`.
- Switching modes while `connectionStatus` is `.connecting` or `.disconnecting` is ignored by design; wait until `state` confirms `clash_api` is live before testing hot switches.
- Verify `sing_box_child_pids` stays identical across mode changes — if the PID changed, a full restart occurred instead of a Clash API hot switch.
