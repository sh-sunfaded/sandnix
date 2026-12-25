#!/usr/bin/env bash
# Builds and starts each base, then checks isolation, limits and ping over HTTPS.
# BASES="debian" limits the run to one base.
source "$(dirname "$0")/lib.sh"
export SANDNIX_AUDIT_LOG=$tmp/audit.log
gateway_setup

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

  start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
  check "ping answers over HTTPS" "$(call ping '{}')" '^false .*pong'
  wait_containers 3
  containers=$(own_containers)
  check "workload, broker and gateway are running" "$(wc -l <<<"$containers")" '^3$'

  # SIGTERM must remove the containers, not leave them running unsupervised.
  stop_session
  check "SIGTERM removes the containers" "$(docker ps -aq | grep -F "$containers" || true)" '^$'
  check "SIGTERM removes the session directory" "$(ls "$XDG_RUNTIME_DIR")" '^$'
  if curl -s --noproxy '*' "telnet://127.0.0.1:$port" </dev/null; then
    fail "SIGTERM closes the port"
  else
    pass "SIGTERM closes the port"
  fi
done
finish
