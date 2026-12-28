# Manage and switch nodes

Node management lets users browse, filter, favorite, import, edit, and switch proxy nodes, hot-switching the active outbound in `sing-box` without restarting when the node is already loaded.

## Sub-features

- `nodes-filter-pinned` filters the list to pinned favorites via the `仅收藏` scope pill.
- `nodes-search` filters nodes by name, server, or protocol using the toolbar search field.
- `nodes-select-hot-switch` selects another loaded node and updates both `settings.json` and live Clash API `/proxies/proxy`.
- `nodes-toggle-pin` toggles a node's favorite star and persists `isPinned` in `nodes.json`.
- `nodes-import-sheet` imports a share link via the `+` menu → `粘贴链接 / WireGuard 配置…`.

## How to get to it (user POV)

- Select `节点` in the sidebar (or press `⌘2` / choose `代理 → 节点`).
- Click the active node row in `概览` to open the quick node picker popover.
- Choose `代理 → 从剪贴板导入节点` (`⇧⌘V`) or click the `+` (`添加`) toolbar menu in `节点`.

## Driving it with control-tizi

Preconditions:

- Isolated `TiziVerify.app` is healthy (`control-tizi doctor --run-dir "$RUN_DIR"` reports `OK`) with baseline seed (`🇯🇵 Tokyo Synthetic` pinned & selected, `🇸🇬 Singapore Synthetic` unpinned).

- **Open Nodes tab.** Run `control-tizi ax select-row --run-dir "$RUN_DIR" --match "节点"` and wait 0.3s. Window title reads `节点 – 未连接` (or `节点 – 已连接…`) and both seeded nodes appear in `control-tizi ax tree --run-dir "$RUN_DIR"`.
- **Filter by favorites.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "仅收藏"`, then dump `control-tizi ax tree --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/nodes-pinned.ax.txt"` and screenshot `"$EVIDENCE_DIR/nodes-pinned.png"`. Only `Tokyo Synthetic` appears (`1 个节点`); `Singapore Synthetic` is filtered out. Press `仅收藏` again to clear the filter.
- **Hot-switch active node while connected.** Connect first (see `connect-disconnect.md`), switch to `节点`, then run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "Singapore Synthetic" --contains` and wait 0.5s.
- **Verify hot switch and persistence.** Run `control-tizi state --run-dir "$RUN_DIR" > "$EVIDENCE_DIR/nodes-switched.state.json"`. Confirm `sing_box_child_pids` is unchanged, `settings_summary.selectedNodeId` is `"22222222-2222-4222-8222-222222222222"`, and `clash_api.selected_outbound` is `"node-22222222"`.
- **Verify pin toggle persistence.** Run `control-tizi ax press --run-dir "$RUN_DIR" --role AXButton --match "取消收藏"` (on `Tokyo Synthetic`). Inspect `$DATA_DIR/nodes.json` (via `control-tizi state` or reading the file) to confirm `isPinned` flipped to `false`, then restore if continuing in the same session.

## Gotchas

- Unstarred nodes hide their trailing star button until hovered (`progressive disclosure`), while starred nodes keep `desc="取消收藏"` (`id="star.fill"`) visible. Always assert visibility on the starred node or use the row's `更多节点操作` menu for unstarred nodes.
- Single-clicking a node row while disconnected selects it without starting `sing-box`; single-clicking while connected hot-switches the live outbound (or triggers `replaceCore` if the node was added after connecting).
- Do NOT trigger latency testing (`测速`) expecting positive millisecond values for synthetic RFC 5737 (`198.51.100.x`) nodes — those addresses are non-routable by design and will time out.
