# Isolation and resource limits, as container runtime arguments.
{ config, pkgs, ... }:
let
  cfg = config.sandnix;

  # Applies to every container, including the broker.
  common = [
    # Without it the runtime warns on a mismatch, and the broker's warnings
    # would end up in the audit log.
    "--platform=linux/${pkgs.stdenv.hostPlatform.go.GOARCH}"
    "--read-only"
    "--cap-drop=ALL"
    "--security-opt=no-new-privileges"
  ];
  limits =
    {
      cpus,
      memoryMiB,
      pids,
    }:
    [
      "--cpus=${toString cpus}"
      "--memory=${toString memoryMiB}m"
      # Equal to --memory, so no swap can be used on top of it.
      "--memory-swap=${toString memoryMiB}m"
      "--pids-limit=${toString pids}"
    ];
in
{
  build = {
    workloadUser = "65532:65532";
    brokerUser = "65533:65533";

    workloadArgs =
      common
      ++ limits cfg.resources
      ++ [
        "--init"
        "--user=${config.build.workloadUser}"
        "--network=${cfg.network}"
        "--tmpfs=/tmp:rw,nosuid,nodev,size=256m,mode=1777"
        "--tmpfs=/home/nichika:rw,nosuid,nodev,size=256m,mode=0700,uid=65532,gid=65532"
      ];

    brokerArgs =
      common
      ++ limits {
        cpus = 1;
        memoryMiB = 256;
        pids = 64;
      }
      ++ [
        "--user=${config.build.brokerUser}"
        # The Oracle Cloud adapter is a mock. A real one needs a route to the
        # nichika side only.
        "--network=none"
        # MCP messages must not be copied into the runtime's log files.
        "--log-driver=none"
      ];
  };
}
