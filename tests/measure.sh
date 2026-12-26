#!/usr/bin/env bash
# Measures image size, start time and idle memory. Prints a table and checks
# nothing. Run it while the host is otherwise idle.
source "$(dirname "$0")/lib.sh"
gateway_setup
export SANDNIX_AUDIT_LOG=$tmp/audit.jsonl
runs=${RUNS:-5}

now() { date +%s%3N; }
median() { sort -n | sed -n "$(((runs + 1) / 2))p"; }
memory() { # of each container of the session
  own_containers | xargs docker stats --no-stream --format '{{.Container}} {{.MemUsage}}' |
    while read -r id used _; do echo "$(docker inspect -f '{{.Config.Image}} {{.Path}} {{json .Args}}' "$id" | cut -c1-60) $used"; done
}

for base in "${bases[@]}"; do
  supervisor=$(build "supervisor-$base")/bin/sandnix-supervisor
  "$supervisor" -- /bin/true </dev/null 2>/dev/null # loads the image
  echo "$base image, compressed MB: $(($(stat -Lc %s "$(build "image-$base")") / 1000000))"
  echo "$base command, ms: $(for _ in $(seq "$runs"); do
    t=$(now)
    "$supervisor" -- /bin/true </dev/null 2>/dev/null
    echo $(($(now) - t))
  done | median)"
  echo "$base gateway ready, ms: $(for _ in $(seq "$runs"); do
    t=$(now)
    start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
    echo $(($(now) - t))
    stop_session
  done | median)"
  start_session "$supervisor" "${gateway_args[@]}" -- sleep 300
  wait_containers 3
  call ping '{}' >/dev/null
  sleep 5
  memory
  stop_session
done
echo "broker image, compressed MB: $(($(stat -Lc %s "$(build image-broker)") / 1000000))"
