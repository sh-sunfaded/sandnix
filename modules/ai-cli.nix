# Opt-in AI command-line tools for the workload image. No API key is accepted
# here or passed to the workload: a declaration ends up in the Nix store, which
# every user of the host can read. See docs/gpu-offload.md for Colab.
{ config, pkgs, ... }:
let
  # Free licenses only, so that images can be redistributed.
  packages = {
    codex = pkgs.codex;
    gemini = pkgs.gemini-cli;
  };
in
{
  build.aiClis = map (name: packages.${name}) config.sandnix.aiClis;
}
