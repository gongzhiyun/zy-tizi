#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"

EXPECTED=(
  "a7e229f15e73cfe363b5037166c32a21e5cbca06b59f3d622ebd1f88784f4fd0  Sources/Tizi/State/AppState.swift"
  "fcd466cbcab20f072e2b9da8d029331752d6c6cde4614665f730ca95527a0b7e  Sources/TiziCore/System/SystemProxyManager.swift"
  "5ea42aa0ca6b357cc900c603587e805e1e6595cbfb1657cfef6e922f3e38f6a6  Sources/TiziProxyHelper/main.swift"
  "fdf0c1649f2604eaf85568e3615a391730ad0fbd99bd4a791d3fa979b2b809b2  Sources/TiziCore/Engine/SingBoxProcessManager.swift"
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
