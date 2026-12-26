# OCI images: the workload, and the MCP server, which runs as broker and gateway.
{ config, pkgs, ... }:
let
  inherit (config) build;
  cfg = config.sandnix;

  # Kept out of /bin and /lib: they are symlinks in both bases, and a directory
  # in a later layer would replace them.
  workloadFiles = pkgs.runCommand "sandnix-workload-files" { } ''
    mkdir -p $out/etc/sandnix
    ln -s ${
      pkgs.writeText "declaration.json" (
        builtins.toJSON {
          inherit (cfg)
            base
            resources
            network
            runtimes
            aiClis
            ;
        }
      )
    } $out/etc/sandnix/declaration.json
  '';

  # Not in contents: that would replace /bin, too.
  tools = pkgs.buildEnv {
    name = "sandnix-tools";
    paths = build.runtimes ++ build.aiClis;
    pathsToLink = [ "/bin" ];
  };
  toolsPath = pkgs.lib.optionalString (build.runtimes ++ build.aiClis != [ ]) "${tools}/bin:";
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
          "PATH=${toolsPath}/usr/local/bin:/usr/bin:/bin"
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
