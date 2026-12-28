# Tizi verification map

This directory is the maintained source for verifying user-facing behavior of `Tizi` (`TiziVerify.app` isolated verification instance). Read this index before driving the app, then follow the matching feature recipe.

## Baseline preconditions

- Launch an isolated verification instance with `.agents/skills/verify-tizi/scripts/control-tizi launch --run-dir "$RUN_DIR" --evidence-dir "$EVIDENCE_DIR"`.
- Confirm isolation via `control-tizi doctor --run-dir "$RUN_DIR"` (unique bundle ID `com.tizi.verify.*`, isolated `$RUN_DIR/home`, free disposable `mixedPort` & `clashAPIPort`, no `system-proxy-recovery.plist`, Accessibility trusted).
- Baseline seed provides:
  - 2 synthetic RFC 5737 Shadowsocks nodes: `🇯🇵 Tokyo Synthetic` (pinned, selected by default) and `🇸🇬 Singapore Synthetic`.
  - 1 disabled sample subscription: `Verification Sub` (`2` nodes).
  - Settings: `routingMode: "rule"`, `autoSystemProxy: false`, `tunEnabled: false`, `globalHotkeysEnabled: false`, `autoConnectOnLaunch: false`, `autoRefreshLatency: false`.
- Never interact with `/Applications/Tizi.app` or `~/Library/Application Support/Tizi/`.

## Driving conventions

- Start every recipe from the baseline disconnected state on the `概览` tab unless its preconditions say otherwise.
- Prefer Accessibility roles and descriptions (`AXCheckBox`, `AXButton`, `AXRow`, `AXMenuButton`) over coordinates.
- Run UI actions through `.agents/skills/verify-tizi/scripts/control-tizi ax ...`.
- Run window captures through `control-tizi screenshot --run-dir "$RUN_DIR" --out "$EVIDENCE_DIR/<name>.png"`.
- Run backend/process/storage checks through `control-tizi state --run-dir "$RUN_DIR"`.
- Always run `control-tizi cleanup --run-dir "$RUN_DIR"` after finishing (or failing) a run, and verify proof artifacts still exist in `$EVIDENCE_DIR`.

## Proof and skip reporting

- Capture both the action and the resulting state, not only the final screen.
- UI proof includes an AX tree dump (`*.ax.txt`) and a Retina window screenshot (`*.png`) showing the verification window state.
- Runtime/persistence proof includes `control-tizi state` JSON (`*.state.json`) confirming real `sing-box` child PIDs, TCP port binding, Clash API state, and persisted `settings.json` / `nodes.json` / `subscriptions.json`.
- Record the feature ID and entry point used alongside each artifact.
- Report unreachable paths (such as TUN admin dialog or live `TiziProxyHelper` system proxy takeover) honestly with the unmet precondition; never report them as verified via another path.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph describing the user-visible behavior. It then uses exactly four H2 sections in this order:

1. `Sub-features` lists short IDs with one line for each behavior.
2. `How to get to it (user POV)` lists every user entry point.
3. `Driving it with control-tizi` starts with `Preconditions:` and uses labeled bullets pairing each user action with an exact command and observable result.
4. `Gotchas` lists traps that can waste or invalidate a verification run.

## Features

- [Connect and disconnect proxy](./connect-disconnect.md) covers connecting/disconnecting from Overview, toolbar, and menu bar, verifying real `sing-box` lifecycle and local mixed port binding.
- [Switch routing mode](./routing-mode.md) covers switching between `智能分流`, `全局代理`, and `全部直连` with live Clash API updates and persistence.
- [Manage and switch nodes](./node-management.md) covers node list filtering, pinning, selection/hot-switching, and importing/creating nodes.
- [Manage subscriptions](./subscriptions.md) covers viewing subscriptions, jumping to filtered nodes, and adding/deleting subscription entries.
- [Settings and persistence](./settings-persistence.md) covers changing appearance, privacy mode, and custom website rules with persistence verification.
