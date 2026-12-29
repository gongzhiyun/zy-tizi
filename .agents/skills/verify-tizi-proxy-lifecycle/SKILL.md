---
name: verify-tizi-proxy-lifecycle
description: "形式化验证 Tizi 核心连接、macOS 系统代理（SCPreferences + 恢复日志）与特权辅助进程（TiziProxyHelper XPC）的并发与崩溃恢复不变量。适用修改 AppState 连接/断开/恢复/系统代理逻辑、SystemProxyManager、TiziProxyHelper 或 SingBoxProcessManager 时。"
---

# Formal Verification: Tizi Proxy & Core Lifecycle

Verify safety properties across every interleaving of Tizi's connection startup, disconnect, `sing-box` crash/recovery, macOS `SCPreferences` commit/apply partial failures, external proxy changes, hard app termination (`SIGKILL`), and privileged `TiziProxyHelper` XPC invalidation callbacks.

## What Is Verified (In Plain English)

The TLA+ specification [TiziProxyLifecycle.tla](./spec/TiziProxyLifecycle.tla) checks four safety properties across two configurations ([direct.cfg](./spec/direct.cfg) for direct `SystemProxyManager` mode and [helper.cfg](./spec/helper.cfg) for privileged `TiziProxyHelper` XPC mode):

1. **`NoBlackholeWhenStopped`**
   - **Property:** Once Tizi has stopped (`.disconnected` or `.error`) with `sing-box` not running and all async XPC invalidations quiesced, macOS system proxy must not still point at Tizi's local listener.
   - **Harm if broken:** The user's entire macOS network (browsers, system apps) is blackholed to a dead `127.0.0.1:<port>` listener until manually fixed in System Settings or until Tizi relaunches.
2. **`JournalCoversTiziProxy`**
   - **Property:** Whenever macOS system proxy is committed to Tizi, the on-disk recovery journal (`system-proxy-recovery.plist` or `/var/db/com.tizi.client.proxy.plist`) must already exist.
   - **Harm if broken:** A sudden `SIGKILL`, crash, or power loss leaves macOS pointing at Tizi with no recovery snapshot on disk, making automatic restoration impossible.
3. **`RespectsExternalProxy`**
   - **Property:** If the user or another VPN/proxy app modifies macOS system proxy while Tizi is active, Tizi's `disable()` or crash recovery must never overwrite those external settings back to Tizi's old snapshot.
   - **Harm if broken:** Disconnecting or quitting Tizi silently destroys another VPN's or user's proxy configuration.
4. **`ActiveSessionProxyNotSilentlyWiped`**
   - **Property:** While Tizi is connected and believes system proxy is enabled, an older XPC connection's delayed invalidation must never silently clear macOS system proxy back to `"original"`.
   - **Harm if broken:** Tizi continues showing "系统代理已开启", while browser traffic silently leaks direct without going through the proxy.

## Scope, Bounds, and Assumptions

- **Verified:** All reachable interleavings in direct mode (`UseHelper = FALSE, MaxGen = 1`, 30 states / 109 steps) and privileged helper mode (`UseHelper = TRUE, MaxGen = 2`, 246 states / 1,039 steps), including `SCPreferencesCommitChanges` succeeding while `SCPreferencesApplyChanges` fails, failed `disable()` calls, external macOS proxy edits, `sing-box` unexpected exits, `SIGKILL` crashes, and out-of-order XPC `invalidationHandler` delivery.
- **Not covered:** TUN elevated root supervisor (`startElevated` / `tun-supervisor.sh`), per-protocol key differences (`HTTP`/`HTTPS`/`SOCKS`/`ExceptionsList` are abstracted as one atomic `macProxy` state), `replaceCore` rollback beyond `setSystemProxy`, `SMAppService` approval polling, and >2 concurrent XPC connection generations (`MaxGen = 2`).
- **Assumptions:** `SCPreferencesCommitChanges` and `saveRecovery` atomic file write are individually atomic; `AppState` transitions run serialized on `@MainActor` between `await` points; `ProxyService` holds its `NSLock` across `enable` and `restore`.

## Coverage Record & Sync Baseline

Run the sync check first to see whether covered Swift code changed since this model was last verified against the source:

```bash
.agents/skills/verify-tizi-proxy-lifecycle/scripts/check-sync.sh
```

> Note: This workspace has no `.git` repository yet, so sync state is tracked by SHA-256 digests of the four covered Swift files. Once the repo uses git, replace these hashes with the verified commit SHA.

| Covered File | Covered Functions | Verified SHA-256 |
| :--- | :--- | :--- |
| [AppState.swift](../../../../Sources/Tizi/State/AppState.swift) | `finishLaunch`, `connect`, `startCore`, `clearSystemProxyBeforeStopping`, `endSession`, `disconnect`, `cleanupBeforeQuit`, `handleUnexpectedCoreExit`, `recoverCore`, `replaceCore`, `setSystemProxy` | `b65c32f81a3db3fcceba73c8f464fadb654197c8d872a0239c602385e71b07dd` |
| [SystemProxyManager.swift](../../../../Sources/TiziCore/System/SystemProxyManager.swift) | `recoverIfNeeded`, `enable`, `disable`, `updatePreferences` | `ce5b64ad0bb52af7363b787262a03326cabc2585e1112b59fd3b0f595bfe0656` |
| [main.swift](../../../../Sources/TiziProxyHelper/main.swift) | `listener(_:shouldAcceptNewConnection:)`, `enable`, `disable`, `restore(for:releaseOnFailure:)` | `5ea42aa0ca6b357cc900c603587e805e1e6595cbfb1657cfef6e922f3e38f6a6` |
| [SingBoxProcessManager.swift](../../../../Sources/TiziCore/Engine/SingBoxProcessManager.swift) | `start`, `launch`, `stop`, `stopAsync`, `terminationHandler` | `1b7e67a12049a518478e60197bc4fe31a633a4c929abff693ddcd9f4fd36cecf` |

## When To Run This Check

Run this verification whenever a change touches any of the four files above — especially:
- Adding, removing, or reordering guards in `AppState.disconnect()`, `recoverCore()`, `startCore()`, `setSystemProxy()`, or `finishLaunch()`.
- Changing commit/apply/journal order or the `isEqual(to: applied)` guard in `SystemProxyManager.updatePreferences()` / `disable()`.
- Changing `owner` management, `recoverIfNeeded()`, or `invalidationHandler` in `TiziProxyHelper/main.swift`.

## How To Run and Read Results

1. Run `.agents/skills/verify-tizi-proxy-lifecycle/scripts/check-sync.sh`.
   - If a covered file changed, inspect the diff first and update [TiziProxyLifecycle.tla](./spec/TiziProxyLifecycle.tla) so every changed guard, ordering, or branch in Swift is faithfully reflected in the spec. Never weaken an `INVARIANT` to hide a violation.
2. Run the pstack **`/statechart`** skill against BOTH configurations, using the plain-English view [TiziProxyLifecycle.view.mjs](./spec/TiziProxyLifecycle.view.mjs) and writing outputs to a fresh scratch directory outside the repo (such as `/tmp/tizi-statechart-direct` and `/tmp/tizi-statechart-helper`):
   - Spec: `.agents/skills/verify-tizi-proxy-lifecycle/spec/TiziProxyLifecycle.tla`
   - Config 1 (direct mode): `.agents/skills/verify-tizi-proxy-lifecycle/spec/direct.cfg`
   - Config 2 (helper mode): `.agents/skills/verify-tizi-proxy-lifecycle/spec/helper.cfg`
   - View: `.agents/skills/verify-tizi-proxy-lifecycle/spec/TiziProxyLifecycle.view.mjs`
3. Read each `/statechart` report and Mermaid chart. Every invariant violation is reported as its shortest counterexample path in plain words; passing configs produce a clean state-transition chart.

## Telling a Real Bug From a Modeling Error

Whenever `/statechart` reports a broken invariant:

1. Walk the shortest counterexample path **one step at a time** against the exact Swift lines cited in [TiziProxyLifecycle.tla](./spec/TiziProxyLifecycle.tla).
2. Confirm whether each transition is genuinely executable in the real Swift code (for example, verify the `guard`, `NSLock`, `@MainActor` suspension point, or `SCPreferences` call order).
3. If a step in the trace is impossible in the real Swift code (for example, a guard in Swift blocks it that the model omitted), **the model is stale or wrong** — fix the model action and re-run `/statechart`.
4. If every step executes in the real Swift code, **it is a real bug** — report the counterexample in code terms and do not weaken the invariant.

## Updating the Verification After an Intended Code Change

1. Update [TiziProxyLifecycle.tla](./spec/TiziProxyLifecycle.tla) (and [TiziProxyLifecycle.view.mjs](./spec/TiziProxyLifecycle.view.mjs) if new states or actions were introduced) to match the new Swift behavior 1-to-1.
2. Re-run `/statechart` on both `direct.cfg` and `helper.cfg` and verify no new invariant regressions were introduced.
3. Only after confirming the model accurately describes the updated code, update the SHA-256 digests in both this `SKILL.md` table and `.agents/skills/verify-tizi-proxy-lifecycle/scripts/check-sync.sh` (or update the git commit SHA once under git).

## Verified Baseline Status

At the sync baseline above, **all four invariants (`NoBlackholeWhenStopped`, `JournalCoversTiziProxy`, `RespectsExternalProxy`, `ActiveSessionProxyNotSilentlyWiped`) plus `TypeOK` and `NoDeadlock` pass cleanly** on both `direct.cfg` (30 states / 109 steps) and `helper.cfg` (246 states / 1,039 steps).

Two previously discovered bugs were fixed and verified at this baseline:
- **Direct-mode disconnect blackhole**: `AppState.clearSystemProxyBeforeStopping()` now runs `systemProxy.recoverIfNeeded()` whenever `recoveryFailed` is true and aborts teardown if restoration still fails, preventing `disconnect()` / `recoverCore()` / `replaceCore()` from stopping `sing-box` while macOS preferences remain committed to Tizi.
- **Helper-mode premature owner clear**: `ProxyService.restore(for:releaseOnFailure:)` in `TiziProxyHelper/main.swift` now retains `self.owner` when an in-session `disable()` call fails (`releaseOnFailure: false`), releasing ownership on failure only when the owning XPC connection disconnects (`invalidationHandler`) or the daemon exits (`SIGTERM`).
