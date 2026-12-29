#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

EXPECTED=(
  "b65c32f81a3db3fcceba73c8f464fadb654197c8d872a0239c602385e71b07dd  Sources/Tizi/State/AppState.swift"
  "ce5b64ad0bb52af7363b787262a03326cabc2585e1112b59fd3b0f595bfe0656  Sources/TiziCore/System/SystemProxyManager.swift"
  "5ea42aa0ca6b357cc900c603587e805e1e6595cbfb1657cfef6e922f3e38f6a6  Sources/TiziProxyHelper/main.swift"
  "1b7e67a12049a518478e60197bc4fe31a633a4c929abff693ddcd9f4fd36cecf  Sources/TiziCore/Engine/SingBoxProcessManager.swift"
)

cd "$REPO_ROOT"
DRIFT=0
for entry in "${EXPECTED[@]}"; do
  want_hash="${entry%%  *}"
  rel_path="${entry#*  }"
  if [[ ! -f "$rel_path" ]]; then
    echo "MISSING: $rel_path" >&2
    DRIFT=1
    continue
  fi
  got_hash="$(shasum -a 256 "$rel_path" | awk '{print $1}')"
  if [[ "$got_hash" != "$want_hash" ]]; then
    echo "DRIFT: $rel_path"
    echo "  verified: $want_hash"
    echo "  current:  $got_hash"
    DRIFT=1
  else
    echo "SYNCED: $rel_path"
  fi
done

if [[ "$DRIFT" -ne 0 ]]; then
  echo ""
  echo "Covered code changed since last formal verification. Inspect the diff, update spec/TiziProxyLifecycle.tla if behavior changed, and re-run /statechart on direct.cfg and helper.cfg." >&2
  exit 1
fi
echo "All covered files match the verified sync baseline."
