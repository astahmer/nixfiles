{ ... }:
{
  config.flake.modules.homeManager.oldViews =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.nixfiles.oldViews;
      script = "${cfg.archive}/weekly.py";

      # The macbook profile is shared by several Macs; only the one that holds the repository packs it.
      pack = pkgs.writeShellApplication {
        name = "nixfiles-old-views";
        text = ''
          if [ "$(/usr/sbin/scutil --get LocalHostName 2>/dev/null)" != ${lib.escapeShellArg cfg.onlyLocalHostName} ]; then
            exit 0
          fi
          if [ ! -f ${lib.escapeShellArg script} ]; then
            echo "old-views FAILED: ${script} is missing" >&2
            exit 1
          fi
          exec /usr/bin/python3 -I ${lib.escapeShellArg script} --repo ${lib.escapeShellArg cfg.repo} --archive ${lib.escapeShellArg cfg.archive} --copy-to ${lib.escapeShellArg cfg.copyTo}
        '';
      };
    in
    {
      options.nixfiles.oldViews = {
        enable = lib.mkEnableOption "the weekly packing of old jj operation views into an archive";
        repo = lib.mkOption {
          type = lib.types.str;
          description = "jj repository whose old views are packed.";
        };
        archive = lib.mkOption {
          type = lib.types.str;
          description = "Folder of the archives; it also holds weekly.py.";
        };
        copyTo = lib.mkOption {
          type = lib.types.str;
          description = "ssh target and folder that get a second copy of each archive.";
        };
        onlyLocalHostName = lib.mkOption {
          type = lib.types.str;
          description = "LocalHostName of the Mac that holds the repository.";
        };
      };

      config = lib.mkIf (cfg.enable && pkgs.stdenv.hostPlatform.isDarwin) {
        launchd.agents.notrecode-old-views = {
          enable = true;
          config = {
            ProgramArguments = [ "${pack}/bin/nixfiles-old-views" ];
            EnvironmentVariables.PATH = "${config.home.profileDirectory}/bin:/usr/bin:/bin";
            StartCalendarInterval = [
              {
                Weekday = 0;
                Hour = 5;
                Minute = 0;
              }
            ];
            ProcessType = "Background";
            Nice = 10;
            StandardOutPath = "${config.xdg.stateHome}/nixfiles/old-views.log";
            StandardErrorPath = "${config.xdg.stateHome}/nixfiles/old-views.log";
          };
        };
      };
    };
}
