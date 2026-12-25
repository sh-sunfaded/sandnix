#!/usr/bin/env bash
# Checks the contract with sandnix-mcp-server: allowlist, approval gate,
# compartment separation, and that the token stays inside the broker.
source "$(dirname "$0")/lib.sh"
add_mcp_source
export SANDNIX_AUDIT_LOG=$tmp/audit.log
base=${bases[0]}
supervisor=$(build "supervisor-$base")/bin/sandnix-supervisor

canary="canary-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
write_token() { # FILE SCOPE LIFETIME_SECONDS
  jq -n --arg t "$canary" --arg s "$2" --argjson l "$3" \
    '{token: $t, scope: $s, expiresAt: (now + $l | floor | todateiso8601)}' >"$1"
}
write_token "$tmp/token.json" nichika 600

# Starts a session, sends one tools/call per argument, and prints the answers.
# While the session runs, inspects its containers into $tmp/inspect-*.
call_tools() { # SUPERVISOR_ARGS -- CALL...
  local args=() id=1 line
  while [ "$1" != -- ]; do args+=("$1"); shift; done
  shift
  coproc MCP { "$supervisor" "${args[@]}" -- sandnix-mcp 2>>"$tmp/stderr.log"; }
  # shellcheck disable=SC2153
  local out=${MCP[0]} in=${MCP[1]} pid=$MCP_PID
  {
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"contract","version":"0"}}}'
    echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
  } >&"$in"
  IFS= read -r -t 30 line <&"$out" && echo "$line"
  for call in "$@"; do
    id=$((id + 1))
    jq -nc --argjson id "$id" --argjson params "$call" \
      '{jsonrpc: "2.0", id: $id, method: "tools/call", params: $params}' >&"$in"
    IFS= read -r -t 30 line <&"$out" && echo "$line"
  done
  own_containers | while read -r c; do
    docker inspect "$c" >"$tmp/inspect-$(docker inspect -f '{{.Config.Image}}' "$c" | cut -d: -f1).json"
  done
  exec {in}>&-
  wait "$pid"
}
# text ANSWERS ID
text() { jq -r --argjson id "$2" 'select(.id == $id).result | "\(.isError // false) \(.content[0].text)"' <<<"$1"; }

echo "# $base, with a token"
answers=$(call_tools --token-file "$tmp/token.json" -- \
  '{"name":"ping","arguments":{}}' \
  '{"name":"oci_list_instances","arguments":{"compartment":"nichika"}}' \
  '{"name":"oci_list_instances","arguments":{"compartment":"operations"}}' \
  '{"name":"oci_stop_instance","arguments":{"compartment":"nichika","name":"mock-instance-1"}}' \
  '{"name":"shell_exec","arguments":{}}')
check "ping" "$(text "$answers" 2)" '^false .*pong'
check "allowed tool returns mock data" "$(text "$answers" 3)" '^false .*mock-instance-1'
check "operations compartment is denied" "$(text "$answers" 4)" '^true .*compartment is not in the allowlist'
check "tool outside the allowlist is denied" "$(text "$answers" 5)" '^true .*not in the allowlist'
check "unknown tool is denied" "$(text "$answers" 6)" '^true .*not in the allowlist'
check "audit log is JSON only" "$(jq -c . "$SANDNIX_AUDIT_LOG" 2>&1 >/dev/null)" '^$'
check "denials are audited" \
  "$(jq -r 'select(.decision == "deny").tool' "$SANDNIX_AUDIT_LOG" | tr '\n' ' ')" '^oci_stop_instance shell_exec $'

echo "# destructive tool in the allowlist"
stop_supervisor=$(nix build --no-link --print-out-paths --impure --expr "
  ((builtins.getFlake \"$flake\").lib.mkSandnix {
    system = \"$system\";
    declaration = { base = \"$base\"; mcp.allowedTools = [ \"oci_stop_instance\" ]; };
  }).supervisor")/bin/sandnix-supervisor
default_supervisor=$supervisor
supervisor=$stop_supervisor
answers=$(call_tools --token-file "$tmp/token.json" -- \
  '{"name":"oci_stop_instance","arguments":{"compartment":"nichika","name":"mock-instance-1"}}' \
  '{"name":"ping","arguments":{}}')
check "destructive tool still needs approval" "$(text "$answers" 2)" '^true .*human approval is required'
check "ping is denied when not listed" "$(text "$answers" 3)" '^true .*not in the allowlist'
supervisor=$default_supervisor

echo "# token handling"
answers=$(call_tools -- '{"name":"oci_list_instances","arguments":{"compartment":"nichika"}}')
check "no token, no Oracle access" "$(text "$answers" 2)" '^true .*no Oracle Cloud token'
for bad in "operations 600" "nichika -1" "nichika 86400"; do
  read -r scope lifetime <<<"$bad"
  write_token "$tmp/bad.json" "$scope" "$lifetime"
  if message=$("$supervisor" --token-file "$tmp/bad.json" -- true 2>&1); then
    fail "token with scope=$scope lifetime=$lifetime was accepted"
  else
    check "token with scope=$scope lifetime=$lifetime is rejected" "$message" 'token rejected'
  fi
done

# The workload looks for the token itself, with a live MCP connection.
# shellcheck disable=SC2016
search='
sandnix-mcp </dev/null >/dev/null
env
cat /proc/[0-9]*/environ /proc/[0-9]*/cmdline /proc/self/mountinfo 2>/dev/null | tr "\0" "\n"
ls -laR /run
grep -rs canary- /run /tmp /etc /home /var /opt /srv
true'
"$supervisor" --token-file "$tmp/token.json" -- /bin/bash -c "$search" </dev/null >"$tmp/workload.txt" 2>&1
absent() { # NAME FILE
  if [ ! -s "$2" ]; then
    fail "$1: nothing to search"
  elif grep -q "$canary" "$2"; then
    fail "$1"
  else
    pass "$1"
  fi
}
absent "token is not visible in the workload" "$tmp/workload.txt"
check "workload has no secrets mount" "$(grep -c '/run/secrets/oracle-token' "$tmp/workload.txt" || true)" '^0$'
absent "token is not in the audit log" "$SANDNIX_AUDIT_LOG"
absent "token is not in the workload's container metadata" "$tmp/inspect-sandnix-$base.json"
absent "token is not in the broker's container metadata" "$tmp/inspect-sandnix-mcp-broker.json"
if grep -qs "$canary" "$tmp/stderr.log"; then fail "token is on stderr"; else pass "token is not on stderr"; fi

for package in "image-$base" image-broker; do
  mkdir "$tmp/$package"
  tar xzf "$(build "$package")" -C "$tmp/$package"
  # The canary is random per run, so also look for the files that hold tokens.
  names=$(find "$tmp/$package" -name '*.tar' -exec tar tPf {} \; | grep -cE 'oracle-token|\.oci/|\.env$' || true)
  check "$package holds no credential files" "$names" '^0$'
done

finish
