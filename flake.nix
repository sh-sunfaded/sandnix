{
  description = "sandnix: Linux container images for AI agents";

  # 26.05 is the last NixOS release that ships Go 1.25, which the MCP server
  # requires. The channel URL locks to an immutable releases.nixos.org tarball.
  inputs.nixpkgs.url = "https://channels.nixos.org/nixos-26.05/nixexprs.tar.xz";

  outputs =
    { self, nixpkgs }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = lib.genAttrs systems;

      # Evaluates a declaration. Returns the build outputs, or fails with every
      # violated assertion.
      mkSandnix =
        { system, declaration }:
        let
          inherit
            (lib.evalModules {
              modules = [
                { _module.args.pkgs = nixpkgs.legacyPackages.${system}; }
                ./modules/declaration.nix
                ./modules/base.nix
                ./modules/security.nix
                ./modules/oracle-access.nix
                ./modules/mcp.nix
                ./image/container.nix
                { sandnix = declaration; }
              ];
            })
            config
            ;
          failed = map (a: a.message) (lib.filter (a: !a.assertion) config.assertions);
        in
        if failed == [ ] then
          config.build
        else
          throw "sandnix: invalid declaration:\n- ${lib.concatStringsSep "\n- " failed}";

      # Vibe Work uses the container through workload_exec.
      mcp.allowedTools = [
        "ping"
        "oci_list_instances"
        "workload_exec"
      ];
      declarations = {
        debian = {
          base = "debian";
          inherit mcp;
        };
        rhel = {
          base = "rhel";
          inherit mcp;
        };
      };
    in
    {
      lib = { inherit mkSandnix; };

      packages = forAllSystems (
        system:
        let
          builds = lib.mapAttrs (_: declaration: mkSandnix { inherit system declaration; }) declarations;
          publish =
            supervisor:
            import ./modules/publish.nix {
              pkgs = nixpkgs.legacyPackages.${system};
              inherit supervisor;
            };
        in
        {
          default = builds.debian.supervisor;
          supervisor-debian = builds.debian.supervisor;
          supervisor-rhel = builds.rhel.supervisor;
          publish-debian = publish builds.debian.supervisor;
          publish-rhel = publish builds.rhel.supervisor;
          image-debian = builds.debian.workloadImage;
          image-rhel = builds.rhel.workloadImage;
          # These do not depend on the base.
          image-broker = builds.debian.brokerImage;
          mcp-server = builds.debian.mcpServer;
        }
      );

      checks = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          accepts =
            declaration:
            (builtins.tryEval (mkSandnix { inherit system declaration; }).supervisor.drvPath).success;
          invalid = {
            unknownBase.base = "arch";
            unknownOption.typo = true;
            unknownTool.mcp.allowedTools = [ "shell_exec" ];
            tooMuchMemory.resources.memoryMiB = 65536;
            zeroCpus.resources.cpus = 0;
            endlessExec.mcp.execTimeoutSeconds = 3600;
            removedApproval.mcp.approvalTimeoutSeconds = 300;
            openNetwork.network = "bridge";
            sharedCompartment.oracle = {
              nichikaCompartments = [ "shared" ];
              operationsCompartments = [ "shared" ];
            };
            oracleToolWithoutCompartment = {
              mcp.allowedTools = [ "oci_list_instances" ];
              oracle.nichikaCompartments = [ ];
            };
          };
          wronglyAccepted = lib.attrNames (lib.filterAttrs (_: accepts) invalid);
          wronglyRejected = lib.attrNames (lib.filterAttrs (_: d: !accepts d) declarations);
        in
        {
          declaration =
            assert lib.assertMsg (wronglyAccepted == [ ]) "accepted: ${toString wronglyAccepted}";
            assert lib.assertMsg (wronglyRejected == [ ]) "rejected: ${toString wronglyRejected}";
            pkgs.runCommand "sandnix-declaration-check" { } "touch $out";
        }
      );
    };
}
