# Userland of the workload image. Containers share the host's Linux kernel, so
# only the userland differs between the RHEL and Debian families.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) system;

  bases = {
    debian = {
      imageName = "debian";
      finalImageTag = "13-slim";
      imageDigest = "sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979";
      hashes = {
        x86_64-linux = "sha256-YvKCQcOzzr6eYiImsKJIJ3Fpv4DZb4cj+MxXeDZm9RM=";
        aarch64-linux = "sha256-wxKnm4EEKSxMv1CF5qnI2I9k9RZqn6E/pO58g8njRIM=";
      };
    };
    # AlmaLinux is binary compatible with RHEL and needs no subscription.
    rhel = {
      imageName = "almalinux";
      finalImageTag = "10-minimal";
      imageDigest = "sha256:61a5d87b6ef31f1db8ac1a6f24fe99bc90e93ecc1234c56a61fc5caf980d8a3b";
      hashes = {
        x86_64-linux = "sha256-N7ef0a5xj+qUl2LrBap07TjV8tyXJjaSFsiP7yA9bFw=";
        aarch64-linux = "sha256-yRJTHFlW1uwbU6cmH6z0JTys7LE3fwm2TrG4p4oJQPE=";
      };
    };
  };
  base = bases.${config.sandnix.base};
in
{
  build.baseImage = pkgs.dockerTools.pullImage (
    removeAttrs base [ "hashes" ] // { hash = base.hashes.${system}; }
  );
}
