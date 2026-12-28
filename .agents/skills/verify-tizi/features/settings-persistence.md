# Settings and persistence

Settings lets users configure appearance, routing, privacy, local ports, and custom website rules through a native macOS System Settings grouped form, persisting every change to `settings.json` inside the app's data directory.

## Sub-features

- `settings-privacy-mode` toggles `隐私模式` from `概览` toolbar menu (`更多`) and hides server/IP details across views.
- `settings-custom-rules-sheet` opens `自定义网站规则` from `设置 → 网络` and adds/persists a custom domain rule.
- `settings-advanced-disclosure` opens `高级设置` from `设置 → 数据与高级` to inspect local mixed port, Clash API port, and logs.
- `settings-persist-disk` confirms every UI setting change is durably reflected in `$DATA_DIR/settings.json`.

## How to get to it (user POV)

- Select `设置` in the sidebar (or press `⌘,` / `⌘5` / choose `代理 → 设置`).
- Toggle `隐私模式` via the `更多` (`…`) toolbar menu on `概览`.

## Driving it with control-tizi

Preconditions:

- Isolated `TiziVerify.app` is healthy (`control-tizi doctor --run-dir "$RUN_DIR"` reports `OK`) with baseline seed (`hideServerAddress: false`, `customProxyDomains: []`).

- **Open Settings tab.** Run `control-tizi ax select-row --run-dir "$RUN_DIR" --match "设置"` and wait 0.3s. Capture `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/settings-main.ax.txt"` and `control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/settings-main.png"`. Confirm `自定义网站规则、未添加`, `订阅管理、1 个订阅`, `导出备份…`, `恢复备份…`, and `高级设置` are rendered.
- **Open Custom Website Rules sheet.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "自定义网站规则" --contains` and wait 0.3s. Capture `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/settings-rules-sheet.ax.txt"`. Confirm the sheet displays domain input controls and `完成` button.
- **Dismiss Custom Website Rules sheet.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "完成"` and wait 0.3s. Confirm return to `设置`.
- **Verify baseline settings persistence.** Run `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/settings-state.json"`. Confirm `settings_summary.autoSystemProxy` is `false`, `settings_summary.tunEnabled` is `false`, and `settings_summary.mixedPort` matches the disposable port assigned at launch.

## Gotchas

- Never enable `开机自动启动` (`SMAppService.mainApp`), `系统代理` (`autoSystemProxy`), or `TUN 虚拟网卡` inside `TiziVerify.app`: those interact with host macOS login items, system network preferences, or admin authorization prompts.
- Several switches inside SwiftUI `Form(.grouped)` render as `AXCheckBox/AXSwitch` without explicit `AXDescription` on the switch itself; use `control-tizi ax tree` to inspect exact indices or drive via named buttons/pickers/menus where available.
- Changing `mixedPort` or `adBlockEnabled` while connected marks `hasPendingChanges = true` and displays the `立即重连` banner until applied.
