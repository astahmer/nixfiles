{
  config.flake.modules.homeManager.nearfieldFast =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.services.nearfieldFast;
      app = pkgs.callPackage ../packages/nearfield-fast { inherit (cfg) enableHybrid; };
      name = "Nearfield Fast.app";
    in
    {
      options.services.nearfieldFast = {
        enable = lib.mkEnableOption "Nearfield Fast at macOS login";
        enableHybrid = lib.mkEnableOption "continuous Inworld audio with the Nearfield Fast voice gate";
      };

      config =
        lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isAarch64 && pkgs.stdenv.hostPlatform.isDarwin)
          {
            macosAppSources.${name} = "${app}/Applications/${name}";
            # RunAtLoad must not open the bundle before Home Manager copies it.
            home.activation.nearfieldAppReady =
              lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "installMacosApps" ]
                "";
            launchd.agents.nearfield-fast = {
              enable = true;
              config = {
                ProgramArguments = [
                  "/usr/bin/open"
                  "-g"
                  "${config.home.homeDirectory}/Applications/${name}"
                ];
                RunAtLoad = true;
              };
            };
          };
    };
}
