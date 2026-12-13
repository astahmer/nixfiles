{ ... }:
{
  # notrecode's `test:remote` worker script serializes its dependency cache and its run slots with flock(1). Linux
  # hosts get it from util-linux; macOS ships none, so a Mac worker exits with "Missing worker tools" before it joins.
  config.flake.modules.homeManager.testRemoteWorker =
    { lib, pkgs, ... }:
    {
      home.packages = lib.optionals pkgs.stdenv.hostPlatform.isDarwin [ pkgs.flock ];
    };
}
