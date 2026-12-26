# The declaration that an AI agent edits. Unknown options and out-of-range
# values fail evaluation, so an invalid declaration never produces an image.
{ config, lib, ... }:
let
  inherit (lib) mkOption types;
  cfg = config.sandnix;
in
{
  options = {
    sandnix = {
      base = mkOption {
        type = types.enum [
          "debian"
          "rhel"
        ];
        description = "Userland family of the workload image.";
      };

      runtimes = mkOption {
        type = types.listOf (
          types.enum [
            "java"
            "scala"
            "python"
            "nodejs"
          ]
        );
        default = [ ];
        description = "Language runtimes to add to the workload image.";
      };

      aiClis = mkOption {
        type = types.listOf (
          types.enum [
            "codex"
            "gemini"
          ]
        );
        default = [ ];
        description = ''
          AI command-line tools to add to the workload image. They cannot reach
          their services while `network` is `none`, and get no API key.
        '';
      };

      resources = {
        cpus = mkOption {
          type = types.ints.between 1 4;
          default = 2;
          description = "CPU limit of the workload container.";
        };
        memoryMiB = mkOption {
          type = types.ints.between 256 5120;
          default = 4096;
          description = "Memory limit of the workload container. The target host has 6 GiB.";
        };
        pids = mkOption {
          type = types.ints.between 16 4096;
          default = 512;
          description = "Process limit of the workload container.";
        };
      };

      network = mkOption {
        type = types.enum [ "none" ];
        default = "none";
        description = "External connectivity of the workload. Only `none` is implemented.";
      };

      mcp.allowedTools = mkOption {
        type = types.listOf (
          types.enum [
            "ping"
            "oci_list_instances"
            "oci_stop_instance"
            "workload_exec"
          ]
        );
        default = [
          "ping"
          "oci_list_instances"
        ];
        description = ''
          Tools the MCP server may run; everything else is denied. Before listing
          oci_stop_instance, keep it on manual approval in Vibe Work: sandnix
          cannot tell whether a human approved a call. workload_exec runs any
          command in the workload, within its isolation and limits.
        '';
      };

      mcp.execTimeoutSeconds = mkOption {
        # The gateway answers within 120 seconds.
        type = types.ints.between 1 90;
        default = 60;
        description = "How long one workload_exec command may run.";
      };

      oracle = {
        nichikaCompartments = mkOption {
          type = types.listOf types.str;
          default = [ "nichika" ];
          description = "Oracle Cloud compartments the MCP server may use.";
        };
        operationsCompartments = mkOption {
          type = types.listOf types.str;
          default = [ "operations" ];
          description = "Compartments reserved for normal operations. Never passed to a container.";
        };
        tokenMaxLifetimeSeconds = mkOption {
          type = types.ints.between 60 3600;
          default = 3600;
          description = "Longest remaining lifetime of a token the supervisor accepts.";
        };
      };
    };

    assertions = mkOption {
      type = types.listOf types.attrs;
      default = [ ];
      internal = true;
    };
    build = mkOption {
      type = types.lazyAttrsOf types.raw;
      default = { };
      internal = true;
    };
  };

  config.assertions = [
    {
      assertion =
        lib.intersectLists cfg.oracle.nichikaCompartments cfg.oracle.operationsCompartments == [ ];
      message = "oracle.nichikaCompartments and oracle.operationsCompartments must not overlap";
    }
    {
      assertion =
        lib.any (lib.hasPrefix "oci_") cfg.mcp.allowedTools -> cfg.oracle.nichikaCompartments != [ ];
      message = "oci_* tools need at least one entry in oracle.nichikaCompartments";
    }
  ];
}
