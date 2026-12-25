# Access policy for the MCP server, and short-lived token injection.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.sandnix;
  tokenPath = "/run/secrets/oracle-token.json";
in
{
  build = {
    policyFile = pkgs.writeText "sandnix-policy.json" (
      builtins.toJSON {
        version = 1;
        inherit (cfg.mcp) allowedTools approvalTimeoutSeconds;
        allowedCompartments = cfg.oracle.nichikaCompartments;
      }
    );

    # Usage: inject-token SOURCE DESTINATION
    # Copies a token file after checking its scope and lifetime. Never prints
    # the token. DESTINATION must be in a directory only the caller can enter.
    injectToken = pkgs.writeShellApplication {
      name = "sandnix-inject-token";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.jq
      ];
      text = ''
        if ! jq -e --argjson max ${toString cfg.oracle.tokenMaxLifetimeSeconds} '
          (.token | type == "string" and length > 0)
          and .scope == "nichika"
          and ((.expiresAt | fromdateiso8601) - now | . > 0 and . <= $max)
        ' "$1" >/dev/null 2>&1; then
          echo "sandnix: token rejected: it needs scope nichika and must expire within ${toString cfg.oracle.tokenMaxLifetimeSeconds}s" >&2
          exit 1
        fi
        # World-readable for the broker's user; the parent directory is private.
        install -m 0444 "$1" "$2"
      '';
    };

    # Arguments that hand the injected token to the broker, and only to it.
    tokenArgs =
      source:
      lib.concatStringsSep " " [
        "--volume=${source}:${tokenPath}:ro"
        "--env=SANDNIX_TOKEN_FILE=${tokenPath}"
      ];
  };
}
