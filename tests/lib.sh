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
