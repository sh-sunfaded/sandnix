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

echo "# human approval"
approve=$(build approve)/bin/sandnix-approve
# with_policy TIMEOUT: a supervisor that allows only the destructive tool.
with_policy() {
  nix build --no-link --print-out-paths --impure --expr "
    ((builtins.getFlake \"$flake\").lib.mkSandnix {
      system = \"$system\";
      declaration = {
        base = \"$base\";
        mcp = { allowedTools = [ \"oci_stop_instance\" ]; approvalTimeoutSeconds = $1; };
      };
    }).supervisor" 2>/dev/null
}
default_supervisor=$supervisor
supervisor=$(with_policy 300)/bin/sandnix-supervisor
stop='{"name":"oci_stop_instance","arguments":{"compartment":"nichika","name":"mock-instance-1"}}'
# Hides the end of the line, reverses text, and clears the screen, if printed raw.
disguised='{"name":"oci_stop_instance","arguments":{"compartment":"nichika","name":"x\u001b[2J\u009b2J\u202e\u007f\r"}}'

# Waits for a request and prints its ID.
pending_id() {
  local id
  for _ in $(seq 200); do
    id=$("$approve" | jq -r '.[0]')
    if [ -n "$id" ]; then echo "$id"; return; fi
    sleep 0.1
  done
  return 1
}
# human ANSWER: answers the next request at a terminal; the screen goes to $tmp/screen.
human() {
  local id
  id=$(pending_id)
  # Without a terminal, even the right answer must not count.
  "$approve" "$id" <<<approve >"$tmp/no-tty" 2>&1 || true
  script -qec "$approve $id" /dev/null <<<"$1" >"$tmp/screen"
}
last_audit() { jq -r --arg m "$1" 'select(.msg == $m) | "\(.decision) \(.by) \(.arguments.name)"' "$SANDNIX_AUDIT_LOG" | tail -n 1; }

human approve &
answers=$(call_tools --token-file "$tmp/token.json" -- "$stop" '{"name":"ping","arguments":{}}')
wait $!
check "approved call runs" "$(text "$answers" 2)" '^false .*"stopped":"mock-instance-1"'
check "the human sees the arguments" "$(cat "$tmp/screen")" '"name": "mock-instance-1"'
check "approval without a terminal is refused" "$(cat "$tmp/no-tty")" 'must answer at a terminal'
check "approval is audited" "$(last_audit approval_result)" "^approve $(id -un) mock-instance-1$"
check "ping is denied when not listed" "$(text "$answers" 3)" '^true .*not in the allowlist'

human deny &
answers=$(call_tools --token-file "$tmp/token.json" -- "$disguised")
wait $!
check "denied call does not run" "$(text "$answers" 2)" '^true .*a human denied the request'
check "the human sees disguised text escaped" \
  "$(grep -cF 'x\u001b[2J\u009b2J\u202e\u007f\r' "$tmp/screen" || true)" '^1$'
check "no raw control characters reach the terminal" "$(LC_ALL=C grep -acP '[\x80-\xff\x7f]|\x1b\[2J' "$tmp/screen" || true)" '^0$'
check "denial is audited" "$(last_audit approval_result)" '^deny '

answers=$(call_tools --token-file "$tmp/token.json" -- \
  '{"name":"oci_stop_instance","arguments":{"compartment":"operations","name":"x"}}')
check "operations compartment is denied without asking" "$(text "$answers" 2)" '^true .*compartment is not in the allowlist'

# The agent looks for the approval channel while its own request is pending.
# shellcheck disable=SC2016
attack='
{
  echo "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"attack\",\"version\":\"0\"}}}"
  echo "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"
  echo "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/call\",\"params\":{\"name\":\"oci_stop_instance\",\"arguments\":{\"compartment\":\"nichika\",\"name\":\"x\"}}}"
  sleep 4
} | sandnix-mcp >/tmp/answers &
sleep 3
ls -R /run/sandnix
grep -i approval /proc/self/mountinfo
find / -xdev -name "*approv*" 2>/dev/null
touch /run/sandnix/probe
true'
"$supervisor" --token-file "$tmp/token.json" -- /bin/bash -c "$attack" </dev/null >"$tmp/attack.txt" 2>&1 &
attack_pid=$!
attack_id=$(pending_id)
wait "$attack_pid"
check "request was pending during the search" "$attack_id" '^[0-9a-f]{16}$'
check "workload sees only the MCP socket" "$(grep -v 'touch:' "$tmp/attack.txt" | tr '\n' ' ')" '^/run/sandnix: mcp.sock $'
check "workload cannot write next to the socket" "$(grep 'touch:' "$tmp/attack.txt")" 'Read-only file system'
check "request is withdrawn with the session" "$("$approve")" '^$'

supervisor=$(with_policy 5)/bin/sandnix-supervisor
answers=$(call_tools --token-file "$tmp/token.json" -- "$stop")
check "unanswered call times out" "$(text "$answers" 2)" '^true .*timed out'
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
