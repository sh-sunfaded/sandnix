# Builds the MCP server from a pinned commit, and the supervisor that runs it
# outside the workload container.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config) build;

  rev = "e50af2d5a40529a7d5f49310fe8bc31c83a48851c2019e0203ef9388a7963bf5";

  # sandnix-mcp-server is a private repository, so the build cannot download
  # it. The content hash pins the source wherever it comes from.
  src = pkgs.requireFile {
    name = "sandnix-mcp-server-source";
    hashMode = "recursive";
    hash = "sha256-tTs7fM6/eNSD6c8GFsNqlOqN02RkcZFicbxHcOh08Io=";
    message = ''
      The source of sandnix-mcp-server is not in the Nix store. Add it with:

        dir=$(mktemp -d)/sandnix-mcp-server-source && mkdir "$dir"
        git -C <sandnix-mcp-server checkout> archive ${rev} | tar x -C "$dir"
        nix-store --add-fixed --recursive sha256 "$dir"
    '';
  };

  # Runs one MCP server container on stdin and stdout.
  broker = pkgs.writeShellScript "sandnix-broker" ''
    token=()
    if [ -e "$SANDNIX_SESSION/token.json" ]; then
      token=(${build.tokenArgs "$SANDNIX_SESSION/token.json"})
    fi
    exec "$SANDNIX_DOCKER" run --rm --interactive --pull=never \
      --label="sandnix.session=$SANDNIX_SESSION" \
      ${lib.escapeShellArgs build.brokerArgs} \
      "''${token[@]}" \
      ${build.approvalArgs "$SANDNIX_SESSION/approvals"} \
      ${build.brokerImage.imageName}:${build.brokerImage.imageTag}
  '';
in
{
  build = {
    mcpRev = rev;

    mcpServer = (pkgs.buildGoModule.override { go = pkgs.go_1_25; }) {
      pname = "sandnix-mcp-server";
      version = "0.3.0-${lib.substring 0 12 rev}";
      inherit src;
      vendorHash = "sha256-c/GwMk0biLP+wvLZIEvJvolhJ0DN33mAySPwAd5p73I=";
      env.CGO_ENABLED = 0;
      meta.mainProgram = "sandnix-mcp-server";
    };

    # The agent starts this as its stdio MCP server. It only reaches the
    # supervisor's socket; the server itself runs in another container.
    mcpClientShim = pkgs.writeShellScript "sandnix-mcp" ''
      exec ${lib.getExe pkgs.socat} -t 10 STDIO UNIX-CONNECT:/run/sandnix/mcp.sock
    '';

    supervisor = pkgs.writeShellApplication {
      name = "sandnix-supervisor";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.findutils
        pkgs.socat
      ];
      text = ''
        usage="usage: sandnix-supervisor [--token-file FILE] [-- COMMAND...]"
        token_file=
        while [ $# -gt 0 ]; do
          case $1 in
            --token-file) token_file=''${2:?$usage}; shift 2 ;;
            --) shift; break ;;
            *) echo "$usage" >&2; exit 2 ;;
          esac
        done

        # Docker comes from the host.
        export SANDNIX_DOCKER=''${SANDNIX_DOCKER:-docker}
        audit_log=''${SANDNIX_AUDIT_LOG:-''${XDG_STATE_HOME:-$HOME/.local/state}/sandnix/audit.log}

        umask 077
        mkdir -p "$(dirname "$audit_log")"
        SANDNIX_SESSION=$(mktemp -d "''${XDG_RUNTIME_DIR:-/tmp}/sandnix.XXXXXXXX")
        export SANDNIX_SESSION
        listener=

        cleanup() {
          if [ -n "$listener" ]; then kill "$listener" 2>/dev/null || true; fi
          # Only containers of this session carry this label.
          "$SANDNIX_DOCKER" ps --all --quiet --filter "label=sandnix.session=$SANDNIX_SESSION" |
            xargs --no-run-if-empty "$SANDNIX_DOCKER" rm --force >/dev/null || true
          rm -rf "$SANDNIX_SESSION"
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

        # The broker runs as another user, so its directory is open to all. The
        # session directory above keeps other users out.
        install -d -m 0755 "$SANDNIX_SESSION/approvals" "$SANDNIX_SESSION/approvals/decisions"
        install -d -m 0777 "$SANDNIX_SESSION/approvals/requests"

        # Only this subdirectory is mounted into the workload.
        install -d -m 0755 "$SANDNIX_SESSION/mcp"
        socket=$SANDNIX_SESSION/mcp/mcp.sock
        # -d0: the log holds the broker's JSON lines, not socat's warnings.
        socat -d0 -t 10 "UNIX-LISTEN:$socket,fork,max-children=4,mode=0666" EXEC:${broker} 2>>"$audit_log" &
        listener=$!
        for _ in $(seq 50); do
          [ -S "$socket" ] && break
          sleep 0.1
        done
        [ -S "$socket" ] || { echo "sandnix: MCP socket did not appear" >&2; exit 1; }

        tty=()
        if [ -t 0 ] && [ -t 1 ]; then tty=(--tty); fi
        "$SANDNIX_DOCKER" run --rm --interactive "''${tty[@]}" --pull=never \
          --label="sandnix.session=$SANDNIX_SESSION" \
          ${lib.escapeShellArgs build.workloadArgs} \
          --volume="$SANDNIX_SESSION/mcp:/run/sandnix:ro" \
          "$workload" "$@" <&0 &
        # wait, unlike a foreground command, lets a signal run the cleanup.
        wait $!
      '';
    };
  };
}
