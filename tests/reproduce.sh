#!/usr/bin/env bash
# Rebuilds the images and compares them, then applies a sample change to the
# declaration and checks that only the changed value differs.
source "$(dirname "$0")/lib.sh"
add_mcp_source

echo "# rebuild"
packages=(mcp-server image-broker "${bases[@]/#/image-}")
for package in "${packages[@]}"; do
  build "$package" >/dev/null
  # --rebuild fails if the second build differs from the first.
  if nix build --no-link --rebuild "$flake#packages.$system.$package" 2>"$tmp/rebuild.log"; then
    pass "$package is identical after a rebuild"
  else
    fail "$package differs: $(tail -n 3 "$tmp/rebuild.log")"
  fi
done

echo "# invalid declarations"
if nix build --no-link "$flake#checks.$system.declaration" 2>"$tmp/check.log"; then
  pass "invalid declarations are rejected"
else
  fail "declaration check: $(tail -n 3 "$tmp/check.log")"
fi

echo "# sample change"
workload_args() { # DECLARATION
  nix eval --json --impure --expr "
    ((builtins.getFlake \"$flake\").lib.mkSandnix {
      system = \"$system\"; declaration = $1;
    }).workloadArgs" | jq -r '.[]'
}
for base in "${bases[@]}"; do
  changed=$(diff <(workload_args "{ base = \"$base\"; }") \
    <(workload_args "{ base = \"$base\"; resources.memoryMiB = 2048; }") | grep '^>' | tr '\n' ' ' || true)
  check "$base: only the memory limit changes" "$changed" '^> --memory=2048m > --memory-swap=2048m $'
done

finish
