# Manage subscriptions

Subscription management displays configured subscription sources, shows their node counts and update controls, lets users jump directly to the nodes belonging to a subscription, and persists subscription changes in `subscriptions.json`.

## Sub-features

- `subs-list-view` renders seeded subscriptions with name, node count badge, and action controls.
- `subs-jump-to-nodes` clicks `<N> 个节点` on a subscription card to navigate to `节点` filtered by that subscription.
- `subs-open-editor` opens the native `添加订阅` sheet from the toolbar button (`+`).
- `subs-empty-state` renders `暂无订阅` with an `添加订阅` action when launched with `--empty`.

## How to get to it (user POV)

- Select `订阅` in the sidebar (or press `⌘4` / choose `代理 → 订阅`).
- Click `订阅管理` inside `设置 → 数据与高级`.
- Click `添加订阅` from the empty state of `节点`.

## Driving it with control-tizi

Preconditions:

- Isolated `TiziVerify.app` is healthy (`control-tizi doctor --run-dir "$RUN_DIR"` reports `OK`) with baseline seed (`Verification Sub`, `2` nodes, disabled auto-update).

- **Open Subscriptions tab.** Run `control-tizi ax select-row --run-dir "$RUN_DIR" --match "订阅"` and wait 0.3s. Capture `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/subs-list.ax.txt"` and `control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/subs-list.png"`. Window title reads `订阅 – 未连接` and shows `Verification Sub`, button `2 个节点`, `更新`, and toolbar button `添加订阅`.
- **Jump from subscription to filtered node list.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "2 个节点"` and wait 0.3s. Capture `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/subs-filtered-nodes.ax.txt"`. Window title changes to `节点 – 未连接` and the scope bar displays the active subscription filter (`Verification Sub`) with a `清除` link.
- **Open and cancel Add Subscription sheet.** Return to `订阅` (`control-tizi ax select-row --run-dir "$RUN_DIR" --match "订阅"`), then press `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "添加订阅"`. Confirm sheet fields (`名称`, `订阅地址`, `User-Agent（可选）`) appear in `ax tree`, then dismiss via `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "取消"`.
- **Confirm storage unchanged after cancel.** Run `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/subs-after-cancel.state.json"`. Confirm `subscription_count` remains `1` and `subscription_names` is `["Verification Sub"]`.

## Gotchas

- The seeded `Verification Sub` intentionally uses `https://example.invalid/verify-sub.txt` so verification runs never send real HTTP subscription fetches. Clicking `更新` on it will produce a network error banner on the card; if you need to test live fetching, serve a local `http://127.0.0.1:<port>/sub.txt` fixture with `python3 -m http.server`.
- When jumping to `节点` via `2 个节点`, remember to clear the subscription filter (`清除`) before running subsequent node-list checks in the same session.
