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

# Creates a throwaway certificate and client token, and picks a port.
# Sets gateway_args for the supervisor.
gateway_setup() {
  openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -days 1 \
    -subj /CN=sandnix.test -addext subjectAltName=DNS:sandnix.test \
    -keyout "$tmp/tls.key" -out "$tmp/tls.crt" 2>/dev/null
  gateway_token=gateway-$(od -An -N24 -tx1 /dev/urandom | tr -d ' \n')
  echo "$gateway_token" >"$tmp/gateway-token"
  port=$((20000 + RANDOM % 10000))
  gateway_args=(--tls-cert "$tmp/tls.crt" --tls-key "$tmp/tls.key"
    --gateway-token-file "$tmp/gateway-token" --gateway-port "$port")
}

# start_session SUPERVISOR ARGS... [-- COMMAND...]: runs it in the background
# until its gateway answers. stop_session ends it.
start_session() {
  : >"$tmp/session.log"
  "$@" </dev/null >"$tmp/session.out" 2>"$tmp/session.log" &
  session_pid=$!
  for _ in $(seq 300); do
    if grep -q 'MCP gateway at' "$tmp/session.log"; then return; fi
    kill -0 "$session_pid" 2>/dev/null || break
    sleep 0.1
  done
  cat "$tmp/session.log" >&2
  return 1
}
# wait_containers COUNT: the workload starts after the gateway answers.
wait_containers() {
  for _ in $(seq 100); do
    [ "$(own_containers | wc -l)" -ge "$1" ] && return
    sleep 0.1
  done
}
stop_session() {
  kill "$session_pid" 2>/dev/null || true
  wait "$session_pid" || true
}

# request [CURL_OPTIONS...]: like a client that reaches the gateway by name.
request() {
  curl --silent --show-error --max-time 30 --noproxy '*' --cacert "$tmp/tls.crt" \
    --resolve "sandnix.test:$port:127.0.0.1" \
    --header 'Content-Type: application/json' \
    --header 'Accept: application/json, text/event-stream' \
    "$@" "https://sandnix.test:$port/mcp"
}
# rpc METHOD PARAMS: an authorized JSON-RPC request. Prints the response.
rpc() {
  request --header "Authorization: Bearer $gateway_token" --data "$(jq -nc --arg m "$1" --argjson p "$2" \
    '{jsonrpc: "2.0", id: 1, method: $m, params: $p}')"
}
# call TOOL ARGUMENTS: prints "IS_ERROR TEXT".
call() {
  rpc tools/call "{\"name\":\"$1\",\"arguments\":$2}" |
    jq -r 'if .result then .result | "\(.isError // false) \(.content[0].text)" else "rpc error: \(.error.message)" end'
}
