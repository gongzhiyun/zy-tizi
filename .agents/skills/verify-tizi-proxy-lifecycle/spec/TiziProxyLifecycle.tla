---- MODULE TiziProxyLifecycle ----
EXTENDS Naturals

\* Formal model of Tizi's connection, system proxy, and XPC helper lifecycle.
\* Covered Swift files:
\*   - Sources/Tizi/State/AppState.swift
\*       finishLaunch (L393-L407), connect/startCore (L919-L1056), endSession (L1077-L1119),
\*       disconnect (L1121-L1132), handleUnexpectedCoreExit/recoverCore (L1156-L1187),
\*       setSystemProxy (L2005-L2089)
\*   - Sources/TiziCore/System/SystemProxyManager.swift
\*       recoverIfNeeded (L114-L130), enable (L190-L213), disable (L216-L233),
\*       updatePreferences (L237-L283)
\*   - Sources/TiziProxyHelper/main.swift
\*       ProxyService.enable (L26-L48), disable (L50-L53), restore (L56-L63),
\*       invalidationHandler (L18-L20)
\*   - Sources/TiziCore/Engine/SingBoxProcessManager.swift
\*       start/launch/stop/stopAsync/terminationHandler (L254-L370, L502-L556)

CONSTANTS
    UseHelper,             \* FALSE = direct SystemProxyManager; TRUE = privileged TiziProxyHelper XPC
    MaxGen                 \* Upper bound on monotonic XPC connection generations

VARIABLES
    appStatus,             \* "disconnected" | "connecting" | "connected" | "disconnecting" | "error" | "crashed"
    core,                  \* "stopped" | "running" (sing-box listener on 127.0.0.1:<mixedPort>)
    appThinksProxy,        \* AppState.isSystemProxyEnabled
    recoveryFailed,        \* AppState.recoveryFailed
    recovering,            \* AppState.coreRecoveryTask != nil
    macProxy,              \* "original" | "tizi" | "external" (SCPreferences committed state)
    macApplied,            \* TRUE if SCPreferencesApplyChanges succeeded after commit
    snapshots,             \* "none" | "saved" (SystemProxyManager.snapshots)
    journal,               \* "none" | "saved" (recovery plist on disk)
    connGen,               \* Monotonic XPC connection id counter (0..MaxGen)
    appConn,               \* AppState.proxyHelper connection id (0 = nil)
    helperOwner,           \* ProxyService.owner connection id (0 = nil)
    pendingInvalidations,  \* Set of closed XPC connection ids whose invalidationHandler has not run yet
    externalSeen           \* TRUE after an external macOS proxy edit until Tizi explicitly re-enables proxy

vars == <<
    appStatus, core, appThinksProxy, recoveryFailed, recovering,
    macProxy, macApplied, snapshots, journal,
    connGen, appConn, helperOwner, pendingInvalidations, externalSeen
>>

TypeOK ==
    /\ appStatus \in {"disconnected", "connecting", "connected", "disconnecting", "error", "crashed"}
    /\ core \in {"stopped", "running"}
    /\ appThinksProxy \in BOOLEAN
    /\ recoveryFailed \in BOOLEAN
    /\ recovering \in BOOLEAN
    /\ macProxy \in {"original", "tizi", "external"}
    /\ macApplied \in BOOLEAN
    /\ snapshots \in {"none", "saved"}
    /\ journal \in {"none", "saved"}
    /\ connGen \in 0..MaxGen
    /\ appConn \in 0..MaxGen
    /\ helperOwner \in 0..MaxGen
    /\ pendingInvalidations \subseteq (1..MaxGen)
    /\ externalSeen \in BOOLEAN

Init ==
    /\ appStatus = "disconnected"
    /\ core = "stopped"
    /\ appThinksProxy = FALSE
    /\ recoveryFailed = FALSE
    /\ recovering = FALSE
    /\ macProxy = "original"
    /\ macApplied = TRUE
    /\ snapshots = "none"
    /\ journal = "none"
    /\ connGen = 0
    /\ appConn = 0
    /\ helperOwner = 0
    /\ pendingInvalidations = {}
    /\ externalSeen = FALSE

\* SystemProxyManager.disable() restores only keys still equal to snapshot.applied (L206-L214).
RestoredMacProxy ==
    IF macProxy = "tizi" THEN "original" ELSE macProxy

\* ---- 1. Connection Startup (AppState.connect / startCore, L738-L858) ----

StartConnect ==
    /\ appStatus \in {"disconnected", "error"}
    /\ core = "stopped"
    /\ appStatus' = "connecting"
    /\ UNCHANGED <<core, appThinksProxy, recoveryFailed, recovering,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

StartCoreSucceeds ==
    /\ appStatus = "connecting"
    /\ ~recovering
    /\ core = "stopped"
    /\ core' = "running"
    /\ appStatus' = "connected"
    /\ UNCHANGED <<appThinksProxy, recoveryFailed, recovering,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

StartCoreFails ==
    /\ appStatus = "connecting"
    /\ ~recovering
    /\ core' = "stopped"
    /\ appStatus' = "error"
    /\ UNCHANGED <<appThinksProxy, recoveryFailed, recovering,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

\* ---- 2. Enable System Proxy (AppState.setSystemProxy(enabled: true), L1574-L1630) ----

\* 2a. Direct mode full success: saveRecovery -> Commit -> snapshots=saved -> Apply (SystemProxyManager.swift:248-261)
EnableProxyDirectOK ==
    /\ ~UseHelper
    /\ appStatus = "connected"
    /\ ~appThinksProxy
    /\ ~recoveryFailed
    /\ journal' = "saved"
    /\ snapshots' = "saved"
    /\ macProxy' = "tizi"
    /\ macApplied' = TRUE
    /\ appThinksProxy' = TRUE
    /\ externalSeen' = FALSE
    /\ UNCHANGED <<appStatus, core, recoveryFailed, recovering,
                   connGen, appConn, helperOwner, pendingInvalidations>>

\* 2b. Direct mode partial failure:
\* saveRecovery OK -> SCPreferencesCommitChanges OK (macProxy="tizi") -> snapshots="saved"
\* -> SCPreferencesApplyChanges FAILS (SystemProxyManager.swift:252)
\* -> rollback `recoveryFailed = !systemProxy.disable()` FAILS (AppState.swift:1622)
EnableProxyDirectApplyFailsRollbackFails ==
    /\ ~UseHelper
    /\ appStatus = "connected"
    /\ ~appThinksProxy
    /\ ~recoveryFailed
    /\ journal' = "saved"
    /\ snapshots' = "saved"
    /\ macProxy' = "tizi"
    /\ macApplied' = FALSE
    /\ recoveryFailed' = TRUE
    /\ appThinksProxy' = FALSE
    /\ externalSeen' = FALSE
    /\ UNCHANGED <<appStatus, core, recovering,
                   connGen, appConn, helperOwner, pendingInvalidations>>

\* 2c. Direct mode retry recovery on subsequent enable attempt (AppState.swift:1577-1583)
RetryRecoveryDirectOK ==
    /\ ~UseHelper
    /\ appStatus = "connected"
    /\ ~appThinksProxy
    /\ recoveryFailed
    /\ journal = "saved"
    /\ macProxy' = RestoredMacProxy
    /\ macApplied' = TRUE
    /\ snapshots' = "none"
    /\ journal' = "none"
    /\ recoveryFailed' = FALSE
    /\ UNCHANGED <<appStatus, core, appThinksProxy, recovering,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

\* 2d. Helper mode full success (TiziProxyHelper/main.swift:36-46)
\* When owner == nil, ProxyService first runs proxy.recoverIfNeeded(), then proxy.enable().
EnableProxyHelperOK ==
    /\ UseHelper
    /\ appStatus = "connected"
    /\ ~appThinksProxy
    /\ connGen < MaxGen
    /\ helperOwner = 0
    /\ LET nextId == connGen + 1 IN
       /\ connGen' = nextId
       /\ appConn' = nextId
       /\ helperOwner' = nextId
       /\ journal' = "saved"
       /\ snapshots' = "saved"
       /\ macProxy' = "tizi"
       /\ macApplied' = TRUE
       /\ appThinksProxy' = TRUE
       /\ externalSeen' = FALSE
    /\ UNCHANGED <<appStatus, core, recoveryFailed, recovering, pendingInvalidations>>

\* 2e. Helper mode partial failure:
\* Commit OK (macProxy="tizi") -> Apply FAILS -> recoverIfNeeded() ALSO fails (TiziProxyHelper/main.swift:42-44).
\* ProxyService leaves owner = nil, replies []; AppState clears proxyHelper = nil (queues XPC invalidation).
EnableProxyHelperApplyFailsRollbackFails ==
    /\ UseHelper
    /\ appStatus = "connected"
    /\ ~appThinksProxy
    /\ connGen < MaxGen
    /\ helperOwner = 0
    /\ LET nextId == connGen + 1 IN
       /\ connGen' = nextId
       /\ appConn' = 0
       /\ helperOwner' = 0
       /\ pendingInvalidations' = pendingInvalidations \cup {nextId}
       /\ journal' = "saved"
       /\ snapshots' = "saved"
       /\ macProxy' = "tizi"
       /\ macApplied' = FALSE
       /\ appThinksProxy' = FALSE
       /\ externalSeen' = FALSE
    /\ UNCHANGED <<appStatus, core, recoveryFailed, recovering>>

\* ---- 3. Disconnect (AppState.disconnect -> clearSystemProxyBeforeStopping, L880-L945) ----

DisconnectSucceeds ==
    /\ appStatus \in {"connected", "connecting"}
    /\ (appStatus = "connected" \/ recovering)
    /\ IF appThinksProxy THEN
          /\ macProxy' = RestoredMacProxy
          /\ macApplied' = TRUE
          /\ snapshots' = "none"
          /\ journal' = "none"
          /\ appThinksProxy' = FALSE
          /\ recoveryFailed' = FALSE
          /\ IF UseHelper /\ appConn # 0 THEN
                /\ helperOwner' = IF helperOwner = appConn THEN 0 ELSE helperOwner
                /\ pendingInvalidations' = pendingInvalidations \cup {appConn}
                /\ appConn' = 0
             ELSE
                UNCHANGED <<helperOwner, pendingInvalidations, appConn>>
       ELSE IF recoveryFailed THEN
          /\ macProxy' = RestoredMacProxy
          /\ macApplied' = TRUE
          /\ snapshots' = "none"
          /\ journal' = "none"
          /\ recoveryFailed' = FALSE
          /\ UNCHANGED <<appThinksProxy, helperOwner, pendingInvalidations, appConn>>
       ELSE
          UNCHANGED <<macProxy, macApplied, snapshots, journal, appThinksProxy, recoveryFailed,
                      helperOwner, pendingInvalidations, appConn>>
    /\ appStatus' = "disconnecting"
    /\ recovering' = FALSE
    /\ UNCHANGED <<core, connGen, externalSeen>>

\* AppState.clearSystemProxyBeforeStopping() keeps the listener alive when disable() or recoverIfNeeded() fails.
\* In helper mode, ProxyService.restore(for: id, releaseOnFailure: false) keeps `self.owner = id` on failure.
DisconnectDisableFails ==
    /\ appStatus = "connected"
    /\ (appThinksProxy \/ recoveryFailed)
    /\ UNCHANGED <<appStatus, core, appThinksProxy, recoveryFailed, recovering,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

FinishDisconnect ==
    /\ appStatus = "disconnecting"
    /\ core' = "stopped"
    /\ appStatus' = "disconnected"
    /\ UNCHANGED <<appThinksProxy, recoveryFailed, recovering,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

\* ---- 4. Unexpected Core Exit & Recovery (AppState.swift:940-973) ----

CoreCrashes ==
    /\ core = "running"
    /\ core' = "stopped"
    /\ UNCHANGED <<appStatus, appThinksProxy, recoveryFailed, recovering,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

RecoverCoreStarts ==
    /\ appStatus = "connected"
    /\ core = "stopped"
    /\ IF appThinksProxy THEN
          /\ macProxy' = RestoredMacProxy
          /\ macApplied' = TRUE
          /\ snapshots' = "none"
          /\ journal' = "none"
          /\ appThinksProxy' = FALSE
          /\ recoveryFailed' = FALSE
          /\ IF UseHelper /\ appConn # 0 THEN
                /\ helperOwner' = IF helperOwner = appConn THEN 0 ELSE helperOwner
                /\ pendingInvalidations' = pendingInvalidations \cup {appConn}
                /\ appConn' = 0
             ELSE
                UNCHANGED <<helperOwner, pendingInvalidations, appConn>>
       ELSE IF recoveryFailed THEN
          /\ macProxy' = RestoredMacProxy
          /\ macApplied' = TRUE
          /\ snapshots' = "none"
          /\ journal' = "none"
          /\ recoveryFailed' = FALSE
          /\ UNCHANGED <<appThinksProxy, helperOwner, pendingInvalidations, appConn>>
       ELSE
          UNCHANGED <<macProxy, macApplied, snapshots, journal, appThinksProxy, recoveryFailed,
                      helperOwner, pendingInvalidations, appConn>>
    /\ appStatus' = "connecting"
    /\ recovering' = TRUE
    /\ UNCHANGED <<core, connGen, externalSeen>>

FinishRecoverySucceeds ==
    /\ appStatus = "connecting"
    /\ recovering
    /\ core = "stopped"
    /\ core' = "running"
    /\ appStatus' = "connected"
    /\ recovering' = FALSE
    /\ UNCHANGED <<appThinksProxy, recoveryFailed,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

FinishRecoveryFails ==
    /\ appStatus = "connecting"
    /\ recovering
    /\ core' = "stopped"
    /\ appStatus' = "error"
    /\ recovering' = FALSE
    /\ UNCHANGED <<appThinksProxy, recoveryFailed,
                   macProxy, macApplied, snapshots, journal,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

\* ---- 5. External macOS System Proxy Change ----

ExternalProxyEdit ==
    /\ macProxy \in {"original", "tizi"}
    /\ macProxy' = "external"
    /\ macApplied' = TRUE
    /\ externalSeen' = TRUE
    /\ UNCHANGED <<appStatus, core, appThinksProxy, recoveryFailed, recovering,
                   snapshots, journal, connGen, appConn, helperOwner, pendingInvalidations>>

\* ---- 6. Hard App Crash (SIGKILL), XPC Invalidation & Relaunch ----

AppKilledHard ==
    /\ appStatus # "crashed"
    /\ appStatus' = "crashed"
    /\ core' = "stopped"
    /\ appThinksProxy' = FALSE
    /\ recovering' = FALSE
    /\ IF UseHelper THEN
          /\ pendingInvalidations' = IF appConn # 0 THEN pendingInvalidations \cup {appConn} ELSE pendingInvalidations
          /\ appConn' = 0
          /\ UNCHANGED snapshots
       ELSE
          /\ snapshots' = "none"
          /\ UNCHANGED <<pendingInvalidations, appConn>>
    /\ UNCHANGED <<recoveryFailed, macProxy, macApplied, journal,
                   connGen, helperOwner, externalSeen>>

\* Privileged daemon XPC invalidation callback (TiziProxyHelper/main.swift:18-20, L56-L63)
HelperHandlesInvalidation(c) ==
    /\ UseHelper
    /\ c \in pendingInvalidations
    /\ pendingInvalidations' = pendingInvalidations \ {c}
    /\ IF helperOwner = 0 THEN
          /\ UNCHANGED helperOwner
          /\ IF journal = "saved" THEN
                /\ macProxy' = RestoredMacProxy
                /\ macApplied' = TRUE
                /\ snapshots' = "none"
                /\ journal' = "none"
             ELSE
                UNCHANGED <<macProxy, macApplied, snapshots, journal>>
       ELSE IF helperOwner = c THEN
          /\ helperOwner' = 0
          /\ macProxy' = RestoredMacProxy
          /\ macApplied' = TRUE
          /\ snapshots' = "none"
          /\ journal' = "none"
       ELSE
          \* Guarded by `if let id, id != owner { return false }` (TiziProxyHelper/main.swift:58)
          UNCHANGED <<helperOwner, macProxy, macApplied, snapshots, journal>>
    /\ UNCHANGED <<appStatus, core, appThinksProxy, recoveryFailed, recovering,
                   connGen, appConn, externalSeen>>

\* Relaunch runs AppState.finishLaunch() -> systemProxy.recoverIfNeeded() (AppState.swift:328)
AppRelaunchRecoverOK ==
    /\ appStatus = "crashed"
    /\ appStatus' = "disconnected"
    /\ IF ~UseHelper /\ journal = "saved" THEN
          /\ macProxy' = RestoredMacProxy
          /\ macApplied' = TRUE
          /\ snapshots' = "none"
          /\ journal' = "none"
          /\ recoveryFailed' = FALSE
       ELSE
          /\ recoveryFailed' = FALSE
          /\ UNCHANGED <<macProxy, macApplied, snapshots, journal>>
    /\ UNCHANGED <<core, appThinksProxy, recovering,
                   connGen, appConn, helperOwner, pendingInvalidations, externalSeen>>

Next ==
    \/ StartConnect
    \/ StartCoreSucceeds
    \/ StartCoreFails
    \/ EnableProxyDirectOK
    \/ EnableProxyDirectApplyFailsRollbackFails
    \/ RetryRecoveryDirectOK
    \/ EnableProxyHelperOK
    \/ EnableProxyHelperApplyFailsRollbackFails
    \/ DisconnectSucceeds
    \/ DisconnectDisableFails
    \/ FinishDisconnect
    \/ CoreCrashes
    \/ RecoverCoreStarts
    \/ FinishRecoverySucceeds
    \/ FinishRecoveryFails
    \/ ExternalProxyEdit
    \/ AppKilledHard
    \/ \E c \in 1..MaxGen : HelperHandlesInvalidation(c)
    \/ AppRelaunchRecoverOK

\* ---- Safety Invariants ----

\* 1. Once Tizi is stopped (.disconnected or .error) and all async XPC invalidations have quiesced,
\*    macOS system proxy must NOT still point at Tizi's dead local listener.
NoBlackholeWhenStopped ==
    (appStatus \in {"disconnected", "error"} /\ core = "stopped" /\ pendingInvalidations = {})
        => (macProxy # "tizi")

\* 2. Whenever macOS system proxy points at Tizi, the on-disk recovery journal must exist.
JournalCoversTiziProxy ==
    (macProxy = "tizi") => (journal = "saved")

\* 3. Once the user or another app changes macOS proxy externally, Tizi never reverts it to "original".
RespectsExternalProxy ==
    externalSeen => (macProxy = "external")

\* 4. While Tizi is connected and believes system proxy is active, a stale XPC invalidation
\*    must never silently wipe macOS system proxy back to "original".
ActiveSessionProxyNotSilentlyWiped ==
    (appStatus = "connected" /\ appThinksProxy) => (macProxy \in {"tizi", "external"})

====
