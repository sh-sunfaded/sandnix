# Builds the MCP server from a pinned commit, and the supervisor that runs it
# outside the workload container, behind an HTTPS gateway on the host's loopback.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config) build;
  cfg = config.sandnix;
  execAllowed = lib.elem "workload_exec" cfg.mcp.allowedTools;

  rev = "7053c50b90edfdba332f395fd8e241e91018802c3ad69f70b5b6818228564eeb";

  src = pkgs.fetchFromGitHub {
    owner = "sh-sunfaded";
    repo = "sandnix-mcp-server";
    inherit rev;
    hash = "sha256-A4a5MuMv/bB2Dn+YZToFNxyQMsd1BfNEKYDQfZlPW9I=";
  };

  image = "${build.brokerImage.imageName}:${build.brokerImage.imageTag}";

  # Decides on every call. Gets the Oracle Cloud token, and no key of the gateway.
  broker = pkgs.writeShellScript "sandnix-broker" ''
    token=()
    if [ -e "$SANDNIX_SESSION/token.json" ]; then
      token=(${build.tokenArgs "$SANDNIX_SESSION/token.json"})
    fi
    exec "$SANDNIX_DOCKER" run --rm --interactive --pull=never \
      --label="sandnix.session=$SANDNIX_SESSION" \
      ${lib.escapeShellArgs build.brokerArgs} \
      "''${token[@]}" \
      ${lib.optionalString execAllowed ''--volume="$SANDNIX_SESSION/exec:/run/workload:ro" --env=SANDNIX_WORKLOAD_SOCKET=/run/workload/exec.sock''} \
      ${image}
  '';

  # Runs one command in the workload: reads it from stdin until EOF, then writes
  # the output, a newline and the exit code. The command never becomes part of
  # a command line on the host.
  workloadExec = pkgs.writeShellScript "sandnix-workload-exec" ''
    status=0
    # The gateway answers before the workload runs.
    for _ in $(seq 100); do
      workload=$(cat "$SANDNIX_SESSION/workload.cid" 2>/dev/null) || true
      [ "$("$SANDNIX_DOCKER" inspect --format '{{.State.Running}}' "$workload" 2>/dev/null)" != true ] || break
      sleep 0.1
    done
    "$SANDNIX_DOCKER" exec --interactive "$workload" \
      timeout --kill-after=5 ${toString cfg.mcp.execTimeoutSeconds} \
      bash -c 'exec bash -c "$(cat)"' 2>&1 || status=$?
    printf '\n%s' "$status"
  '';

  # Terminates TLS and checks the client's token. Never gets the Oracle Cloud token.
  gateway = pkgs.writeShellScript "sandnix-gateway" ''
    exec "$SANDNIX_DOCKER" run --rm --interactive --pull=never \
      --label="sandnix.session=$SANDNIX_SESSION" \
      ${lib.escapeShellArgs build.gatewayArgs} \
      --volume="$SANDNIX_SESSION/gateway-secrets:/run/secrets:ro" \
      --volume="$SANDNIX_SESSION/gateway:/run/gateway" \
      --env=SANDNIX_TLS_CERT_FILE=/run/secrets/tls.crt \
      --env=SANDNIX_TLS_KEY_FILE=/run/secrets/tls.key \
      --env=SANDNIX_GATEWAY_TOKEN_FILE=/run/secrets/token \
      --env=SANDNIX_GATEWAY_SOCKET=/run/gateway/gateway.sock \
      ${image} gateway
  '';
in
{
  build = {
    mcpRev = rev;

    mcpServer = (pkgs.buildGoModule.override { go = pkgs.go_1_25; }) {
      pname = "sandnix-mcp-server";
      version = "0.5.1-${lib.substring 0 12 rev}";
      inherit src;
      vendorHash = "sha256-c/GwMk0biLP+wvLZIEvJvolhJ0DN33mAySPwAd5p73I=";
      env.CGO_ENABLED = 0;
      meta.mainProgram = "sandnix-mcp-server";
    };

    supervisor = pkgs.writeShellApplication {
      name = "sandnix-supervisor";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.findutils
        pkgs.socat
      ];
      text = ''
        usage="usage: sandnix-supervisor [OPTIONS] [-- COMMAND...]
          --tls-cert FILE            certificate chain of the MCP gateway (PEM)
          --tls-key FILE             its private key (PEM)
          --gateway-token-file FILE  bearer token that MCP clients must send
          --gateway-port PORT        loopback port of the gateway (default 8443)
          --token-file FILE          short-lived Oracle Cloud token for the broker
        Without the first three options, no MCP server runs."
        tls_cert=
        tls_key=
        gateway_token=
        token_file=
        port=8443
        while [ $# -gt 0 ]; do
          case $1 in
            --tls-cert) tls_cert=''${2:?$usage}; shift 2 ;;
            --tls-key) tls_key=''${2:?$usage}; shift 2 ;;
            --gateway-token-file) gateway_token=''${2:?$usage}; shift 2 ;;
            --gateway-port) port=''${2:?$usage}; shift 2 ;;
            --token-file) token_file=''${2:?$usage}; shift 2 ;;
            --) shift; break ;;
            *) echo "$usage" >&2; exit 2 ;;
          esac
        done
        mcp=
        if [ -n "$tls_cert$tls_key$gateway_token$token_file" ]; then
          mcp=1
          if [ -z "$tls_cert" ] || [ -z "$tls_key" ] || [ -z "$gateway_token" ]; then
            echo "sandnix: the MCP gateway needs --tls-cert, --tls-key and --gateway-token-file" >&2
            exit 2
          fi
        fi
        [[ $port =~ ^[1-9][0-9]{0,4}$ ]] || { echo "$usage" >&2; exit 2; }

        # Docker comes from the host.
        export SANDNIX_DOCKER=''${SANDNIX_DOCKER:-docker}
        audit_log=''${SANDNIX_AUDIT_LOG:-''${XDG_STATE_HOME:-$HOME/.local/state}/sandnix/audit.log}

        umask 077
        mkdir -p "$(dirname "$audit_log")"
        SANDNIX_SESSION=$(mktemp -d "''${XDG_RUNTIME_DIR:-/tmp}/sandnix.XXXXXXXX")
        export SANDNIX_SESSION
        pids=()

        cleanup() {
          # A second signal would end the cleanup and leave the secrets behind.
          trap ''' INT TERM HUP
          if [ ''${#pids[@]} -gt 0 ]; then kill "''${pids[@]}" 2>/dev/null || true; fi
          # Only containers of this session carry this label. Docker may still be
          # creating or removing them, so repeat until they are gone. The clients
          # that start them end with them: killing a client earlier would hide a
          # container that is still being created.
          for _ in $(seq 100); do
            containers=$("$SANDNIX_DOCKER" ps --all --quiet --filter "label=sandnix.session=$SANDNIX_SESSION") || true
            if [ -z "$containers$(jobs -pr)" ]; then break; fi
            xargs --no-run-if-empty "$SANDNIX_DOCKER" rm --force <<<"$containers" >/dev/null 2>&1 || true
            sleep 0.1
          done
          jobs -pr | xargs --no-run-if-empty kill 2>/dev/null || true
          rm -rf "$SANDNIX_SESSION"
          if [ -n "$containers" ]; then echo "sandnix: containers remain: $containers" >&2; fi
        }
        trap cleanup EXIT
        trap 'exit 143' INT TERM HUP

        if [ -n "$token_file" ]; then
          ${lib.getExe build.injectToken} "$token_file" "$SANDNIX_SESSION/token.json"
        fi

        load() {
          "$SANDNIX_DOCKER" image inspect "$1" >/dev/null 2>&1 ||
            "$SANDNIX_DOCKER" load --quiet --input "$2" >&2
        }
        workload=${build.workloadImage.imageName}:${build.workloadImage.imageTag}
        load "$workload" ${build.workloadImage}
        load ${build.brokerImage.imageName}:${build.brokerImage.imageTag} ${build.brokerImage}

        if [ -n "$mcp" ]; then
          # The gateway runs as another user, so its files are open to all. The
          # session directory above keeps other users out.
          install -d -m 0755 "$SANDNIX_SESSION/gateway-secrets"
          install -m 0444 "$tls_cert" "$SANDNIX_SESSION/gateway-secrets/tls.crt"
          install -m 0444 "$tls_key" "$SANDNIX_SESSION/gateway-secrets/tls.key"
          install -m 0444 "$gateway_token" "$SANDNIX_SESSION/gateway-secrets/token"
          install -d -m 0777 "$SANDNIX_SESSION/gateway"
          socket=$SANDNIX_SESSION/gateway/gateway.sock

          ${lib.optionalString execAllowed ''
            install -d -m 0755 "$SANDNIX_SESSION/exec"
            # -t: how long a command may run after the broker has sent it.
            socat -d0 -t 120 "UNIX-LISTEN:$SANDNIX_SESSION/exec/exec.sock,fork,max-children=8,mode=0666" \
              EXEC:${workloadExec} &
            pids+=($!)
          ''}
          # Connects their stdin and stdout.
          # -d0: the log holds JSON lines, not socat's warnings.
          socat -d0 -t 10 EXEC:${broker} EXEC:${gateway} 2>>"$audit_log" &
          mcp_pid=$!
          for _ in $(seq 100); do
            if [ -S "$socket" ] || ! kill -0 "$mcp_pid" 2>/dev/null; then break; fi
            sleep 0.1
          done
          [ -S "$socket" ] || { echo "sandnix: the MCP gateway did not start, see $audit_log" >&2; exit 1; }

          # Loopback only: the gateway is never published outside this host.
          socat -d0 -t 10 "TCP-LISTEN:$port,bind=127.0.0.1,reuseaddr,fork,max-children=32" "UNIX-CONNECT:$socket" &
          relay_pid=$!
          pids+=("$relay_pid")
          sleep 0.3
          kill -0 "$relay_pid" 2>/dev/null || { echo "sandnix: cannot listen on 127.0.0.1:$port" >&2; exit 1; }
          echo "sandnix: MCP gateway at https://127.0.0.1:$port/mcp" >&2
        fi

        # Nothing of the session is mounted here: the workload has no MCP access.
        # Commands reach it only from outside, through the container runtime.
        tty=()
        if [ -t 0 ] && [ -t 1 ]; then tty=(--tty); fi
        "$SANDNIX_DOCKER" run --rm --interactive "''${tty[@]}" --pull=never \
          --label="sandnix.session=$SANDNIX_SESSION" \
          --cidfile="$SANDNIX_SESSION/workload.cid" \
          ${lib.escapeShellArgs build.workloadArgs} \
          "$workload" "$@" <&0 &
        # wait, unlike a foreground command, lets a signal run the cleanup.
        wait $!
      '';
    };
  };
}
