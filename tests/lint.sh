#!/usr/bin/env bash
# Checks formatting, scripts and workflows, and evaluates every output for
# every system. Needs neither Docker nor the MCP server source.
source "$(dirname "$0")/lib.sh"
cd "$root"

# Runs a tool from the locked nixpkgs.
tool() {
  local name=$1
  shift
  nix run --inputs-from "$flake" "nixpkgs#$name" -- "$@"
}
lint() { # NAME COMMAND...
  local name=$1
  shift
  if "$@" >"$tmp/lint.log" 2>&1; then
    pass "$name"
  else
    cat "$tmp/lint.log"
    fail "$name"
  fi
}

lint "Nix files are formatted" tool nixfmt --check flake.nix modules/*.nix image/*.nix
lint "scripts pass shellcheck" tool shellcheck -x -P tests tests/*.sh
lint "workflows pass actionlint" tool actionlint
lint "flake evaluates for all systems" nix flake show --all-systems --no-update-lock-file "$flake"

finish
