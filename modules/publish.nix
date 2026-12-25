# Starts a supervisor and publishes its MCP gateway for Vibe Work with Tailscale
# Funnel, until it is stopped. Funnel forwards TCP, so TLS ends at the gateway.
{ pkgs, supervisor }:
pkgs.writeShellApplication {
  name = "sandnix-publish";
  runtimeInputs = with pkgs; [
    coreutils
    curl
    jq
    openssl
  ];
  text = ''
    # Tailscale comes from the host.
    tailscale=''${SANDNIX_TAILSCALE:-tailscale}
    secrets=''${SANDNIX_SECRETS:-$HOME/.config/sandnix}
    port=''${SANDNIX_GATEWAY_PORT:-8443}

    host=$("$tailscale" status --json | jq -r '.Self.DNSName // "" | rtrimstr(".")')
    if [ -z "$host" ]; then
      echo "sandnix: log in to Tailscale first: tailscale up" >&2
      exit 1
    fi

    umask 077
    mkdir -p "$secrets"
    if [ ! -s "$secrets/gateway-token" ]; then
      openssl rand -hex 32 >"$secrets/gateway-token"
    fi
    # Renews the certificate if needed.
    "$tailscale" cert --cert-file "$secrets/fullchain.pem" --key-file "$secrets/privkey.pem" "$host" >&2

    pids=()
    cleanup() {
      trap - EXIT
      if [ ''${#pids[@]} -gt 0 ]; then
        kill "''${pids[@]}" 2>/dev/null || true
        wait "''${pids[@]}" 2>/dev/null || true
      fi
    }
    trap cleanup EXIT
    trap 'exit 143' INT TERM HUP

    if [ $# -eq 0 ]; then set -- sleep infinity; fi
    ${pkgs.lib.getExe supervisor} --gateway-port "$port" --gateway-token-file "$secrets/gateway-token" \
      --tls-cert "$secrets/fullchain.pem" --tls-key "$secrets/privkey.pem" -- "$@" &
    pids+=($!)
    # Publish only a gateway that asks for the token.
    ready=
    for _ in $(seq 600); do
      kill -0 "''${pids[0]}" 2>/dev/null || exit 1
      status=$(curl --silent --output /dev/null --write-out '%{http_code}' --noproxy '*' \
        --insecure "https://127.0.0.1:$port/mcp" || true)
      if [ "$status" = 401 ]; then
        ready=1
        break
      fi
      sleep 0.2
    done
    [ -n "$ready" ] || { echo "sandnix: the gateway does not answer" >&2; exit 1; }

    "$tailscale" funnel --yes --tcp=443 "tcp://localhost:$port" >&2 &
    pids+=($!)
    cat >&2 <<EOF

    Register this in Vibe Work (Connectors > Add Connector > Custom MCP Connector):
      Server URL:   https://$host/mcp
      Bearer token: the content of $secrets/gateway-token
    Anyone with the token can run commands in the workload. Ctrl+C ends the publication.
    EOF
    # If either ends, so does the other.
    wait -n "''${pids[@]}"
  '';
}
