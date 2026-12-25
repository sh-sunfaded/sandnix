# Shared helpers. Source this file from the test scripts.
# shellcheck shell=bash disable=SC2034
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
# Nix cannot open this repository through git: it uses SHA-256 object names.
flake="path:$root"
# SYSTEM selects another platform, if this host can build and run it.
system=${SYSTEM:-$(nix eval --raw --impure --expr builtins.currentSystem)}
read -r -a bases <<<"${BASES:-debian rhel}"
failures=0

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Session directories go here, so that a test finds only its own containers.
export XDG_RUNTIME_DIR=$tmp/run
mkdir "$XDG_RUNTIME_DIR"
own_containers() {
  local session
  for session in "$XDG_RUNTIME_DIR"/sandnix.*; do
    docker ps -aq --filter "label=sandnix.session=$session"
  done
}

pass() { echo "ok   - $1"; }
fail() {
  echo "FAIL - $1"
  failures=$((failures + 1))
}

# check NAME ACTUAL EXPECTED_REGEX
check() {
  if [[ $2 =~ $3 ]]; then pass "$1"; else fail "$1: got '$2', want /$3/"; fi
}

finish() {
  if [ "$failures" -gt 0 ]; then
    echo "$failures check(s) failed"
    exit 1
  fi
  echo "all checks passed"
}

# Prints the store path of a flake package.
build() { nix build --no-link --print-out-paths "$flake#packages.$system.$1"; }

# Adds the pinned MCP server source to the store, if a checkout is available.
add_mcp_source() {
  local checkout=${MCP_SERVER_DIR:-$root/../sandnix-mcp-server} rev dir
  rev=$(sed -n 's/^ *rev = "\(.*\)";$/\1/p' "$root/modules/mcp.nix")
  git -C "$checkout" cat-file -e "$rev^{commit}" 2>/dev/null || return 0
  dir=$tmp/sandnix-mcp-server-source
  mkdir "$dir"
  git -C "$checkout" archive "$rev" | tar x -C "$dir"
  nix-store --add-fixed --recursive sha256 "$dir" >/dev/null
}
