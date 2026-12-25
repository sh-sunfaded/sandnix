# OCI images: the workload, and the broker that holds the MCP server.
{ config, pkgs, ... }:
let
  inherit (config) build;
  cfg = config.sandnix;

  # Kept out of /bin and /lib: they are symlinks in both bases, and a directory
  # in a later layer would replace them.
  workloadFiles = pkgs.runCommand "sandnix-workload-files" { } ''
    mkdir -p $out/usr/local/bin $out/etc/sandnix
    ln -s ${build.mcpClientShim} $out/usr/local/bin/sandnix-mcp
    ln -s ${
      pkgs.writeText "declaration.json" (builtins.toJSON { inherit (cfg) base resources network; })
    } $out/etc/sandnix/declaration.json
  '';
in
{
  build = {
    workloadImage = pkgs.dockerTools.buildLayeredImage {
      name = "sandnix-${cfg.base}";
      fromImage = build.baseImage;
      contents = [ workloadFiles ];
      config = {
        User = build.workloadUser;
        WorkingDir = "/home/nichika";
        Env = [
          "PATH=/usr/local/bin:/usr/bin:/bin"
          "HOME=/home/nichika"
          "LANG=C.UTF-8"
        ];
        Cmd = [ "/bin/bash" ];
      };
    };

    brokerImage = pkgs.dockerTools.buildLayeredImage {
      name = "sandnix-mcp-broker";
      config = {
        User = build.brokerUser;
        Entrypoint = [ (pkgs.lib.getExe build.mcpServer) ];
        Env = [ "SANDNIX_POLICY_FILE=${build.policyFile}" ];
      };
    };
  };
}
