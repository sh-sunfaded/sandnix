#!/usr/bin/env bash
# Builds and starts each base, then checks isolation, limits and ping.
# BASES="debian" limits the run to one base.
source "$(dirname "$0")/lib.sh"
add_mcp_source
export SANDNIX_AUDIT_LOG=$tmp/audit.log

# Runs inside the workload; prints KEY=VALUE lines.
# shellcheck disable=SC2016
probe='
. /etc/os-release; echo "os=$ID"
echo "arch=$(uname -m)"
echo "uid=$(id -u)"
echo "rootfs=$(touch /probe 2>&1 || true)"
echo "etc=$(touch /etc/probe 2>&1 || true)"
touch /tmp/probe "$HOME/probe" && echo "tmpfs=writable"
while read -r key value; do
  case $key in CapEff:|CapBnd:|NoNewPrivs:|Seccomp:) echo "$key$value" ;; esac
done </proc/self/status
echo "interfaces=$(tail -n +3 /proc/net/dev | cut -d: -f1 | tr -d " \n")"
(exec 3<>/dev/tcp/1.1.1.1/443) 2>/dev/null && echo "egress=open" || echo "egress=blocked"
read_first() { cat "$@" 2>/dev/null | head -n 1; }
echo "memory=$(read_first /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes)"
echo "cpu=$(read_first /sys/fs/cgroup/cpu.max /sys/fs/cgroup/cpu/cpu.cfs_quota_us)"
echo "pids=$(read_first /sys/fs/cgroup/pids.max /sys/fs/cgroup/pids/pids.max)"
echo "docker=$(ls /var/run/docker.sock 2>/dev/null || echo absent)"
'

for base in "${bases[@]}"; do
  echo "# $base"
  supervisor=$(build "supervisor-$base")/bin/sandnix-supervisor
  out=$("$supervisor" -- /bin/bash -c "$probe" </dev/null)
  get() { sed -n "s/^$1[=:]//p" <<<"$out"; }

  case $base in debian) id=debian ;; rhel) id=almalinux ;; esac
  check "userland is $id" "$(get os)" "^$id$"
  check "architecture is ${system%-linux}" "$(get arch)" "^${system%-linux}$"
  check "runs as a non-root user" "$(get uid)" '^65532$'
  check "rootfs is read-only" "$(get rootfs)" 'Read-only file system'
  check "/etc is read-only" "$(get etc)" 'Read-only file system'
  check "/tmp and HOME are writable" "$(get tmpfs)" '^writable$'
  check "no effective capabilities" "$(get CapEff)" '^0+$'
  check "no bounding capabilities" "$(get CapBnd)" '^0+$'
  check "no_new_privs is set" "$(get NoNewPrivs)" '^1$'
  check "seccomp filter is active" "$(get Seccomp)" '^2$'
  check "only loopback exists" "$(get interfaces)" '^lo$'
  check "outbound connection fails" "$(get egress)" '^blocked$'
  check "memory limit is 4 GiB" "$(get memory)" '^4294967296$'
  check "CPU limit is 2" "$(get cpu)" '^200000( 100000)?$'
  check "process limit is 512" "$(get pids)" '^512$'
  check "no container runtime socket" "$(get docker)" '^absent$'

  # Keeps stdin open until the answer has arrived.
  answer=$tmp/answer-$base
  : >"$answer"
  # shellcheck disable=SC2094
  {
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"smoke","version":"0"}}}'
    echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    echo '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"ping","arguments":{}}}'
    for _ in $(seq 300); do
      grep -q '"id":2' "$answer" && break
      sleep 0.1
    done
  } | "$supervisor" -- sandnix-mcp >"$answer"
  check "ping answers over stdio" \
    "$(jq -r 'select(.id == 2).result.structuredContent.pong' "$answer")" '^pong$'

  # SIGTERM must remove the containers, not leave them running unsupervised.
  "$supervisor" -- sleep 300 </dev/null &
  pid=$!
  for _ in $(seq 50); do
    containers=$(own_containers)
    [ -n "$containers" ] && break
    sleep 0.1
  done
  check "workload is running" "$containers" '^[0-9a-f]+$'
  kill "$pid"
  wait "$pid" || true
  check "SIGTERM removes the workload" "$(docker ps -aq --no-trunc | grep -F "$containers" || true)" '^$'
  check "SIGTERM removes the session directory" "$(ls "$XDG_RUNTIME_DIR")" '^$'
done
finish
