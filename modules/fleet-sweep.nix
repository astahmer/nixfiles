{ ... }:
{
  config.flake.modules.homeManager.fleetSweep =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.nixfiles.fleetSweep;
      script = "${cfg.checkout}/tooling/fleet-lead/sweep-hosts.ts";

      # The macbook profile is shared by several Macs; only the lead sweeps the fleet.
      sweep = pkgs.writeShellApplication {
        name = "nixfiles-fleet-sweep";
        runtimeInputs = [
          config.nixfiles.node
        ];
        text = ''
          if [ "$(/usr/sbin/scutil --get LocalHostName 2>/dev/null)" != ${lib.escapeShellArg cfg.onlyLocalHostName} ]; then
            exit 0
          fi
          if [ ! -f ${lib.escapeShellArg script} ]; then
            echo "fleet-sweep FAILED: ${script} is missing" >&2
            exit 1
          fi
          exec node ${lib.escapeShellArg script} ${
            lib.concatMapStringsSep " " (host: "--host ${lib.escapeShellArg host}") cfg.hosts
          }
        '';
      };
    in
    {
      options.nixfiles.fleetSweep = {
        enable = lib.mkEnableOption "the lead's periodic sweep of every fleet host";
        checkout = lib.mkOption {
          type = lib.types.str;
          description = "Main checkout that holds tooling/fleet-lead/sweep-hosts.ts.";
        };
        hosts = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          description = "ssh targets swept on each pass.";
        };
        onlyLocalHostName = lib.mkOption {
          type = lib.types.str;
          description = "LocalHostName of the Mac that leads the fleet.";
        };
        intervalSeconds = lib.mkOption {
          type = lib.types.ints.positive;
          default = 1800;
        };
      };

      config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isDarwin) {
        launchd.agents.nixfiles-fleet-sweep = {
          enable = true;
          config = {
            ProgramArguments = [ "${sweep}/bin/nixfiles-fleet-sweep" ];
            StartInterval = cfg.intervalSeconds;
            RunAtLoad = true;
            ProcessType = "Background";
            StandardOutPath = "${config.xdg.stateHome}/nixfiles/fleet-sweep.log";
            StandardErrorPath = "${config.xdg.stateHome}/nixfiles/fleet-sweep.log";
          };
        };
      };
    };
}
