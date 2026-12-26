# Opt-in language runtimes for the workload image.
{ config, pkgs, ... }:
let
  packages = {
    java = pkgs.jdk21_headless;
    # Brings its own JDK, but no java command.
    scala = pkgs.scala_3;
    python = pkgs.python3;
    # Without npm: the workload has no network to install packages from.
    nodejs = pkgs.nodejs-slim;
  };
in
{
  build.runtimes = map (name: packages.${name}) config.sandnix.runtimes;
}
