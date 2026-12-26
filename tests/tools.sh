#!/usr/bin/env bash
# Checks the opt-in language runtimes and AI command-line tools: absent by
# default, working when declared, and without API keys or network access.
source "$(dirname "$0")/lib.sh"

canary="canary-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
commands='java scala python3 node codex gemini'

# Runs inside the workload; prints KEY=VALUE lines.
# shellcheck disable=SC2016
probe='
cd /tmp
cat >Probe.java <<"EOF"
class Probe { public static void main(String[] a) {
  System.out.println("java-ok " + Runtime.version().feature() + " " + (Runtime.getRuntime().maxMemory() >> 20)); } }
EOF
echo "java=$(java Probe.java 2>&1 | tail -n 1)"
echo "@main def probe() = println(List(1, 2, 3).sum)" >Probe.scala
echo "scala=$(scala Probe.scala 2>&1 | tail -n 1)"
echo "python=$(python3 -c "import ssl, sqlite3; print(sum([1, 2, 3]))" 2>&1 | tail -n 1)"
echo "node=$(node -e "console.log([1, 2, 3].length)" 2>&1 | tail -n 1)"
echo "codex=$(codex --version 2>&1 | tail -n 1)"
echo "gemini=$(gemini --version 2>&1 | tail -n 1)"
echo "uid=$(id -u)"
(exec 3<>/dev/tcp/1.1.1.1/443) 2>/dev/null && echo "egress=open" || echo "egress=blocked"
echo "keys=$(cat /proc/[0-9]*/environ 2>/dev/null | tr "\0" "\n" | grep -cE "API_KEY|canary-")"
'

for base in "${bases[@]}"; do
  echo "# $base, default"
  supervisor=$(build "supervisor-$base")/bin/sandnix-supervisor
  # shellcheck disable=SC2016
  check "has no runtimes and no AI tools" \
    "$("$supervisor" -- /bin/bash -c 'for c in $0; do command -v $c; done; echo end' "$commands" </dev/null)" '^end$'

  echo "# $base, with all runtimes and AI tools"
  supervisor=$(nix build --no-link --print-out-paths --impure --expr "
    ((builtins.getFlake \"$flake\").lib.mkSandnix {
      system = \"$system\";
      declaration = {
        base = \"$base\";
        runtimes = [ \"java\" \"scala\" \"python\" \"nodejs\" ];
        aiClis = [ \"codex\" \"gemini\" ];
      };
    }).supervisor")/bin/sandnix-supervisor
  # Keys in the caller's environment must stay there.
  out=$(OPENAI_API_KEY=$canary GEMINI_API_KEY=$canary "$supervisor" -- /bin/bash -c "$probe" </dev/null)
  get() { sed -n "s/^$1=//p" <<<"$out"; }
  check "Java runs, with a heap within the memory limit" "$(get java)" '^java-ok 21 (9[0-9]{2}|10[0-9]{2})$'
  check "Scala runs" "$(get scala)" '^6$'
  check "Python runs" "$(get python)" '^6$'
  check "Node.js runs" "$(get node)" '^3$'
  check "Codex CLI starts" "$(get codex)" '^codex-cli [0-9.]+$'
  check "Gemini CLI starts" "$(get gemini)" '^[0-9.]+$'
  check "still runs as a non-root user" "$(get uid)" '^65532$'
  check "outbound connection still fails" "$(get egress)" '^blocked$'
  check "no API key reaches the workload" "$(get keys)" '^0$'
done
finish
