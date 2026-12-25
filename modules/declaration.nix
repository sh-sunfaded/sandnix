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

      mcp.approvalTimeoutSeconds = mkOption {
        type = types.ints.between 5 3600;
        default = 300;
        description = "How long a destructive call waits for a human before it is denied.";
      };

      mcp.allowedTools = mkOption {
        type = types.listOf (
          types.enum [
            "ping"
            "oci_list_instances"
            "oci_stop_instance"
          ]
        );
        default = [
          "ping"
          "oci_list_instances"
        ];
        description = ''
          Tools the MCP server may run; everything else is denied. Listing a
          destructive tool does not waive the human approval it needs.
        '';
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
