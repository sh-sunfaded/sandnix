#!/usr/bin/env bash
# Checks the contract with sandnix-mcp-server: TLS and authentication of the
# gateway, allowlist, compartment separation, commands in the workload, that
# the workload cannot reach MCP, and that secrets stay where they belong.
source "$(dirname "$0")/lib.sh"
export SANDNIX_AUDIT_LOG=$tmp/audit.log
base=${bases[0]}
supervisor=$(build "supervisor-$base")/bin/sandnix-supervisor
gateway_setup

canary="canary-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
write_token() { # FILE SCOPE LIFETIME_SECONDS
  jq -n --arg t "$canary" --arg s "$2" --argjson l "$3" \
    '{token: $t, scope: $s, expiresAt: (now + $l | floor | todateiso8601)}' >"$1"
}
write_token "$tmp/token.json" nichika 600

echo "# $base, gateway"
# The workload looks for MCP and for secrets while the gateway runs.
# shellcheck disable=SC2016
search='
while [ ! -e /tmp/go ]; do sleep 0.1; done
echo "shim=$(command -v sandnix-mcp || echo absent)"
echo "run=$(ls -d /run/sandnix /run/gateway /run/secrets 2>/dev/null || echo absent)"
echo "sockets=$(find / -path /proc -prune -o -type s -print 2>/dev/null | wc -l) $(tail -n +2 /proc/net/unix | wc -l)"
(exec 3<>/dev/tcp/127.0.0.1/PORT) 2>/dev/null && echo "gateway=open" || echo "gateway=blocked"
env
cat /proc/[0-9]*/environ /proc/[0-9]*/cmdline /proc/self/mountinfo 2>/dev/null | tr "\0" "\n"
ls -laR /run
grep -rsE "canary-|gateway-|BEGI[N] .*PRIVATE KEY" /run /tmp /etc/sandnix /home /var /opt /srv
echo "search=done"
sleep 300'
start_session "$supervisor" "${gateway_args[@]}" --token-file "$tmp/token.json" -- /bin/bash -c "${search/PORT/$port}"

status() { request --output /dev/null --write-out '%{http_code}' "$@"; }
ping_call='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"ping","arguments":{}}}'
authorization="Authorization: Bearer $gateway_token"
check "no token is refused" "$(status --data "$ping_call")" '^401$'
check "wrong token is refused" "$(status --header "Authorization: Bearer ${gateway_token}x" --data "$ping_call")" '^401$'
check "another site's page is refused" \
  "$(status --header "$authorization" --header 'Origin: https://evil.example' --data "$ping_call")" '^403$'
check "plain HTTP is refused" "$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' \
  --header "$authorization" --data "$ping_call" "http://127.0.0.1:$port/mcp")" '^400$'
check "TLS 1.1 is refused" "$(openssl s_client -connect "127.0.0.1:$port" -tls1_1 -cipher 'ALL:@SECLEVEL=0' </dev/null 2>&1 || true)" 'alert protocol version'
check "certificate is verified" "$(curl -sS --noproxy '*' "https://127.0.0.1:$port/mcp" 2>&1 || true)" 'certificate'
check "port is bound to loopback only" "$(awk -v port="$(printf ':%04X' "$port")" \
  '$4 == "0A" && substr($2, length($2) - 4) == port { print $2 }' /proc/net/tcp /proc/net/tcp6)" \
  "^0100007F:$(printf %04X "$port")$"
check "initialize succeeds" "$(rpc initialize \
  '{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"contract","version":"0"}}' |
  jq -r '.result | "\(.serverInfo.name) \(.capabilities | keys)"')" '^sandnix-mcp-gateway \["tools"\]$'

echo "# tools"
check "only allowed tools are listed, with their kind" \
  "$(rpc tools/list '{}' | jq -c '[.result.tools[] | [.name, .annotations.readOnlyHint]] | sort')" \
  '^\[\["oci_list_instances",true\],\["ping",true\],\["workload_exec",false\]\]$'
check "ping" "$(call ping '{}')" '^false .*pong'
check "allowed tool returns mock data" "$(call oci_list_instances '{"compartment":"nichika"}')" '^false .*mock-instance-1'
check "operations compartment is denied" "$(call oci_list_instances '{"compartment":"operations"}')" '^true .*compartment is not in the allowlist'
stop_arguments='{"compartment":"nichika","name":"mock-instance-1"}'
check "destructive tool is denied by default" "$(call oci_stop_instance "$stop_arguments")" '^true .*not in the allowlist'
check "unknown tool is denied" "$(call shell_exec '{}')" '^true .*not in the allowlist'

echo "# isolation"
wait_containers 3
for container in $(own_containers); do
  docker inspect "$container" >"$tmp/inspect.json"
  case $(jq -r '.[0].Config | "\(.Image) \(.Cmd // [] | join(" "))"' "$tmp/inspect.json") in
    sandnix-mcp-broker:*" gateway") mv "$tmp/inspect.json" "$tmp/inspect-gateway.json" ;;
    sandnix-mcp-broker:*) mv "$tmp/inspect.json" "$tmp/inspect-broker.json" ;;
    *) mv "$tmp/inspect.json" "$tmp/inspect-workload.json"; docker exec "$container" touch /tmp/go ;;
  esac
done
mounts() { jq -r '[.[0].Mounts[].Destination] | sort | join(" ")' "$tmp/inspect-$1.json"; }
check "workload mounts nothing from the host" "$(mounts workload)" '^$'
check "broker mounts only its token and the command socket" "$(mounts broker)" '^/run/secrets/oracle-token.json /run/workload$'
check "gateway mounts only its secrets and socket" "$(mounts gateway)" '^/run/gateway /run/secrets$'
for name in broker gateway; do
  check "$name is confined" "$(jq -r '.[0] | "\(.Config.User) \(.HostConfig | "\(.NetworkMode) \(.ReadonlyRootfs) \(.CapDrop) \(.SecurityOpt) \(.Memory) \(.PidsLimit)")"' \
    "$tmp/inspect-$name.json")" '^6553[13]:6553[13] none true \["ALL"\] \["no-new-privileges"\] 268435456 64$'
done
echo "# commands in the workload"
# run COMMAND: prints "EXIT_CODE TRUNCATED OUTPUT".
run() {
  rpc tools/call "$(jq -nc --arg c "$1" '{name: "workload_exec", arguments: {command: $c}}')" |
    jq -r '.result | if .isError then "error \(.content[0].text)" else .structuredContent | "\(.exitCode) \(.truncated) \(.output)" end'
}
# shellcheck disable=SC2016
check "runs in the workload, as its user" "$(run '. /etc/os-release; echo "$ID $(id -u) $HOME"')" "^0 false (debian|almalinux) 65532 /home/nichika$"
check "returns stderr and the exit code" "$(run 'echo oops >&2; exit 7')" '^7 false oops$'
check "files stay between commands" "$(run 'echo kept >~/file')$(run 'cat ~/file')" '^0 false 0 false kept$'
check "standard input is empty" "$(run 'cat; echo end')" '^0 false end$'
check "quotes and newlines are kept" "$(run $'printf "%s|" "a \'b\' \\"c\\"" \'$HOME\'\necho \'`x`\'')" "^0 false a 'b' \"c\"\|\\\$HOME\|\`x\`$"
check "long output is cut" "$(run 'head -c 200000 /dev/zero | tr "\0" a' | tr -d a)" '^0 true $'
check "rootfs stays read-only" "$(run 'touch /etc/x')" '^1 false .*Read-only file system'
check "has no network" "$(run '(exec 3<>/dev/tcp/1.1.1.1/443) 2>/dev/null || echo blocked')" '^0 false blocked$'
check "has no capabilities" "$(run 'grep -E "CapEff|NoNewPrivs" /proc/self/status | tr -d "\n\t"')" '^0 false CapEff:0+NoNewPrivs:1$'
check "obeys the memory limit of the workload" \
  "$(run 'cat /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes 2>/dev/null')" '^[0-9]+ false 4294967296$'
for _ in $(seq 100); do
  grep -q '^search=done' "$tmp/session.out" && break
  sleep 0.1
done
found() { sed -n "s/^$1=//p" "$tmp/session.out"; }
check "workload finished its search" "$(found search)" '^done$'
check "workload has no MCP command" "$(found shim)" '^absent$'
check "workload has no MCP directories" "$(found run)" '^absent$'
check "workload sees no sockets" "$(found sockets)" '^0 0$'
check "workload cannot reach the gateway" "$(found gateway)" '^blocked$'
stop_session
cp "$tmp/session.out" "$tmp/workload.txt"

echo "# destructive tool, when declared"
default_supervisor=$supervisor
supervisor=$(nix build --no-link --print-out-paths --impure --expr "
  ((builtins.getFlake \"$flake\").lib.mkSandnix {
    system = \"$system\";
    declaration = { base = \"$base\"; mcp = { allowedTools = [ \"oci_stop_instance\" \"workload_exec\" ]; execTimeoutSeconds = 2; }; };
  }).supervisor" 2>/dev/null)/bin/sandnix-supervisor
start_session "$supervisor" "${gateway_args[@]}" --token-file "$tmp/token.json" -- sleep 300
check "it is marked destructive for the client" \
  "$(rpc tools/list '{}' | jq -c '[.result.tools[] | [.name, .annotations.readOnlyHint, .annotations.destructiveHint]] | sort')" \
  '^\[\["oci_stop_instance",false,true\],\["workload_exec",false,true\]\]$'
check "operations compartment is denied" "$(call oci_stop_instance '{"compartment":"operations","name":"x"}')" '^true .*compartment is not in the allowlist'
check "it runs in the nichika compartment" "$(call oci_stop_instance "$stop_arguments")" '^false .*"stopped":"mock-instance-1"'
check "a command is stopped at the time limit" "$(run 'echo start; sleep 61')" '^124 false start$'
check "a stopped command leaves no process" "$(run 'grep -lsz "^61$" /proc/[0-9]*/cmdline | wc -l')" '^0 false 0$'
check "ping is denied when not listed" "$(call ping '{}')" '^true .*not in the allowlist'
stop_session
supervisor=$default_supervisor

echo "# defaults"
supervisor=$(nix build --no-link --print-out-paths --impure --expr "
  ((builtins.getFlake \"$flake\").lib.mkSandnix {
    system = \"$system\"; declaration.base = \"$base\";
  }).supervisor" 2>/dev/null)/bin/sandnix-supervisor
start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
check "commands are denied unless declared" "$(run 'id')" '^error .*not in the allowlist'
check "without them, the broker has no command socket" "$(ls -d "$XDG_RUNTIME_DIR"/sandnix.*/exec 2>&1)" 'No such file'
stop_session
supervisor=$default_supervisor

echo "# token handling"
start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
check "no token, no Oracle access" "$(call oci_list_instances '{"compartment":"nichika"}')" '^true .*no Oracle Cloud token'
check "a used port is reported" "$("$supervisor" "${gateway_args[@]}" -- true 2>&1 </dev/null || true)" "cannot listen on 127.0.0.1:$port"
stop_session
for bad in "operations 600" "nichika -1" "nichika 86400"; do
  read -r scope lifetime <<<"$bad"
  write_token "$tmp/bad.json" "$scope" "$lifetime"
  if message=$("$supervisor" "${gateway_args[@]}" --token-file "$tmp/bad.json" -- true 2>&1 </dev/null); then
    fail "token with scope=$scope lifetime=$lifetime was accepted"
  else
    check "token with scope=$scope lifetime=$lifetime is rejected" "$message" 'token rejected'
  fi
done
refused() { # NAME EXPECTED_REGEX SUPERVISOR_ARGS...
  local name=$1 expected=$2 message
  shift 2
  if message=$("$supervisor" "$@" -- echo started 2>&1 </dev/null); then fail "$name: it started"; else check "$name" "$message" "$expected"; fi
}
refused "no gateway without a certificate" 'gateway needs' --gateway-token-file "$tmp/gateway-token"
refused "no gateway without a client token" 'gateway needs' --tls-cert "$tmp/tls.crt" --tls-key "$tmp/tls.key"
echo short >"$tmp/short"
refused "a short client token is rejected" 'gateway did not start' "${gateway_args[@]}" --gateway-token-file "$tmp/short"
check "without gateway options, no MCP server runs" \
  "$("$supervisor" -- echo started 2>&1 </dev/null)" '^started$'

echo "# stopping"
start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
wait_containers 3
copies=$(find "$XDG_RUNTIME_DIR" -name tls.key | wc -l)
kill "$session_pid"
repeats=0
while sleep 0.05 && kill "$session_pid" 2>/dev/null; do repeats=$((repeats + 1)); done
wait "$session_pid" || true
check "further signals arrive while it stops" "$repeats" '^[1-9]'
check "they leave no container and no copy of the secrets" \
  "$copies $(docker ps -aq --filter "label=sandnix.session" | xargs -r docker inspect -f '{{index .Config.Labels "sandnix.session"}}' | grep -c "^$XDG_RUNTIME_DIR/") $(find "$XDG_RUNTIME_DIR" -mindepth 1 | wc -l)" '^1 0 0$'

echo "# a slow container runtime"
# It starts the workload late, and removes containers after rm has failed.
cat >"$tmp/slow-docker" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  run*--cidfile=*)
    # Docker may finish starting a container whose client has been killed.
    if [ -n "${DETACH_START:-}" ]; then
      for arg; do
        shift
        case $arg in --cidfile=*) ;; *) set -- "$@" "$arg" ;; esac
      done
      (sleep 0.5; exec docker "$@") &
      wait
      exit
    fi
    sleep 2
    ;;
  rm*)
    (sleep 1; exec docker "$@") >/dev/null 2>&1 &
    echo "removal is already in progress" >&2
    exit 1
    ;;
esac
exec docker "$@"
EOF
chmod +x "$tmp/slow-docker"
export SANDNIX_DOCKER=$tmp/slow-docker
start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
early=$(own_containers | wc -l)
check "a command waits for the workload to start" "$early $(run 'echo early')" '^2 0 false early$'
wait_containers 3
remaining() {
  docker ps -aq --filter "label=sandnix.session" | xargs -r docker inspect -f '{{index .Config.Labels "sandnix.session"}}' 2>/dev/null | grep -c "^$XDG_RUNTIME_DIR/"
}
stop_session
check "stopping waits until the containers are gone" "$(remaining)" '^0$'
DETACH_START=1 start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
stop_session
sleep 1
check "stopping during the start leaves no workload" "$(remaining)" '^0$'
unset SANDNIX_DOCKER

echo "# audit log and secrets"
check "audit log is JSON only" "$(jq -c . "$SANDNIX_AUDIT_LOG" 2>&1 >/dev/null)" '^$'
check "denials are audited" \
  "$(jq -r 'select(.decision == "deny").tool' "$SANDNIX_AUDIT_LOG" | tr '\n' ' ')" '^oci_stop_instance shell_exec ping workload_exec $'
check "destructive calls are audited with arguments" \
  "$(jq -r 'select(.msg == "destructive_call").arguments | "\(.compartment) \(.name)"' "$SANDNIX_AUDIT_LOG")" '^nichika mock-instance-1$'
check "commands are audited by digest" \
  "$(jq -r 'select(.msg == "workload_exec").commandSha256' "$SANDNIX_AUDIT_LOG" | grep -c "^[0-9a-f]\{64\}$")" '^1[0-9]$'
check "failed logins are audited" "$(jq -r 'select(.msg == "auth_failed").component' "$SANDNIX_AUDIT_LOG" | sort -u)" '^gateway$'
absent() { # NAME FILE
  if [ ! -s "$2" ]; then
    fail "$1: nothing to search"
  elif grep -qE "$canary|$gateway_token|BEGIN .*PRIVATE KEY" "$2" || grep -qF "$(sed -n 2p "$tmp/tls.key")" "$2"; then
    fail "$1"
  else
    pass "$1"
  fi
}
absent "no secret is visible in the workload" "$tmp/workload.txt"
absent "no secret is in the audit log" "$SANDNIX_AUDIT_LOG"
for name in workload broker gateway; do
  absent "no secret is in the $name's container metadata" "$tmp/inspect-$name.json"
done

for package in "image-$base" image-broker; do
  mkdir "$tmp/$package"
  tar xzf "$(build "$package")" -C "$tmp/$package"
  # The secrets are random per run, so also look for the files that hold them.
  names=$(find "$tmp/$package" -name '*.tar' -exec tar tPf {} \; | grep -cE 'oracle-token|\.oci/|\.env$|run/secrets|tls\.key' || true)
  check "$package holds no credential files" "$names" '^0$'
done

finish
