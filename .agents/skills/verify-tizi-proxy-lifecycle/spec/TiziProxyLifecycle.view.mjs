export const title = "Tizi System Proxy and Core Lifecycle";

export const state = (v) => {
  if (v.appStatus === "crashed") {
    return v.macProxy === "tizi"
      ? "App crashed (proxy still Tizi, journal on disk)"
      : "App crashed (proxy clean)";
  }
  if (v.appStatus === "disconnected" || v.appStatus === "error") {
    if (v.core === "stopped" && v.macProxy === "tizi" && v.pendingInvalidations.length === 0) {
      return "Stopped with dead Tizi proxy (BLACKHOLE)";
    }
    if (v.core === "stopped" && v.macProxy === "tizi") {
      return "Stopped (helper cleanup pending)";
    }
    return v.appStatus === "error" ? "Stopped in error" : "Disconnected";
  }
  if (v.appStatus === "connecting") {
    if (v.macProxy === "tizi") return "Connecting (stale Tizi proxy)";
    return v.recovering ? "Recovering core" : "Connecting";
  }
  if (v.appStatus === "disconnecting") {
    return v.macProxy === "tizi"
      ? "Disconnecting (proxy still Tizi)"
      : "Disconnecting";
  }
  // connected: isolate invariant-violating state before other sub-states so breaks never mixes with safe states
  if (v.appThinksProxy && v.macProxy === "original") {
    return "Connected, app thinks proxy ON (WIPED)";
  }
  if (v.core === "stopped") {
    return v.appThinksProxy
      ? "Connected, core exited (proxy active)"
      : "Connected, core exited";
  }
  if (v.appThinksProxy) {
    if (v.helperOwner === 0 && v.appConn > 0) {
      return "Connected, proxy ON (helper owner dropped)";
    }
    return v.macProxy === "external"
      ? "Connected (external proxy override)"
      : "Connected with system proxy ON";
  }
  if (v.macProxy === "tizi") {
    return "Connected, proxy rollback failed (committed)";
  }
  return "Connected (local proxy only)";
};

export const group = (v) => {
  if (v.appStatus === "disconnected" && v.macProxy !== "tizi") return "Idle";
  if (v.appStatus === "crashed") return "Crash";
  if (v.appStatus === "connected" && v.appThinksProxy && v.macProxy === "original") return "Bug";
  if ((v.appStatus === "disconnected" || v.appStatus === "error") && v.core === "stopped" && v.macProxy === "tizi" && v.pendingInvalidations.length === 0) return "Bug";
  if (v.appStatus === "connected") return "Active";
  return "Transition";
};

export const colors = {
  Idle: "blue",
  Active: "teal",
  Transition: "yellow",
  Crash: "orange",
  Bug: "pink",
};

export const step = (action, from, to) => {
  switch (action) {
    case "StartConnect":
      return "user connects";
    case "StartCoreSucceeds":
      return "sing-box starts";
    case "StartCoreFails":
      return "sing-box fails to start";
    case "EnableProxyDirectOK":
    case "EnableProxyHelperOK":
      return "enable system proxy succeeds";
    case "EnableProxyDirectApplyFailsRollbackFails":
    case "EnableProxyHelperApplyFailsRollbackFails":
      return "enable commits proxy, apply and rollback fail";
    case "RetryRecoveryDirectOK":
      return "retry recovery restores proxy";
    case "DisconnectSucceeds":
      return "user disconnects";
    case "DisconnectDisableFails":
      return "disconnect fails to disable proxy";
    case "FinishDisconnect":
      return "sing-box stops";
    case "CoreCrashes":
      return "sing-box exits unexpectedly";
    case "RecoverCoreStarts":
      return "auto-recovery restarts core";
    case "FinishRecoverySucceeds":
      return "recovery restarts sing-box";
    case "FinishRecoveryFails":
      return "recovery fails";
    case "ExternalProxyEdit":
      return "user or another app changes macOS proxy";
    case "AppKilledHard":
      return "app killed (SIGKILL)";
    case "HelperHandlesInvalidation":
      return "helper handles closed XPC connection";
    case "AppRelaunchRecoverOK":
      return "app relaunches and runs recovery";
    default:
      return action;
  }
};
