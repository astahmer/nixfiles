{ ... }:
{
  # Keeps this machine joined to the NOTREcode fleet coordinator the M4's `notre serve` hosts, so its work shows in the
  # coordinator's Fleet panel and remote threads. The first join needs an enrollment token (`notre fleet enroll
  # --worker-id <id>` on the coordinator, then `notre worker join <url> --token <token> --id <id>` once by hand); it
  # leaves a rejoin credential in the worker home, which every later start uses. Without it the service fails with
  # EX_CONFIG and retries every minute, so it rejoins by itself once the credential is back; it says so once per loss.
  config.flake.modules.homeManager.notreFleetWorker =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.notreFleetWorker;
      profileBin = "${config.home.profileDirectory}/bin";
      workerHome = "${config.home.homeDirectory}/.notrecode/workers/${cfg.workerId}";
      credential = "${workerHome}/join-credential.json";
      missingMark = "${workerHome}/.credential-missing";
      retrySeconds = 60;
      starter = pkgs.writeShellScript "notre-fleet-worker" ''
        ${lib.optionalString (cfg.onlyLocalHostName != null) ''
          if [ "$(/usr/sbin/scutil --get LocalHostName 2>/dev/null)" != ${lib.escapeShellArg cfg.onlyLocalHostName} ]; then
            exit 0
          fi
        ''}
        # `notre worker` is a command of the fleet built-in, which ships off.
        ${profileBin}/notre plugins enable fleet >/dev/null
        if [ ! -f ${lib.escapeShellArg credential} ]; then
          if [ ! -e ${lib.escapeShellArg missingMark} ]; then
            echo "notre-fleet-worker: no rejoin credential yet; run 'notre worker join ${cfg.coordinator} --token <token> --id ${cfg.workerId}' once" >&2
            mkdir -p ${lib.escapeShellArg workerHome} && touch ${lib.escapeShellArg missingMark}
          fi
          exit 78
        fi
        rm -f ${lib.escapeShellArg missingMark}
        exec ${profileBin}/notre worker join ${lib.escapeShellArg cfg.coordinator} --id ${lib.escapeShellArg cfg.workerId} --slots ${toString cfg.slots}
      '';
      path = "${profileBin}:/run/current-system/sw/bin:/usr/local/bin:/usr/bin:/bin";
    in
    {
      options.notreFleetWorker = {
        enable = lib.mkEnableOption "a NOTREcode fleet worker that rejoins the coordinator on login";
        coordinator = lib.mkOption {
          type = lib.types.str;
          description = "The coordinator URL workers dial, as `notre fleet enroll` prints it.";
        };
        workerId = lib.mkOption {
          type = lib.types.str;
          description = "The id this machine joins as; its home and rejoin credential live under it.";
        };
        slots = lib.mkOption {
          type = lib.types.ints.positive;
          default = 1;
        };
        onlyLocalHostName = lib.mkOption {
          type = lib.types.nullOr lib.types.str;
          default = null;
          description = "macOS: run only on the machine with this LocalHostName, for a profile several Macs share.";
        };
      };

      config = lib.mkIf cfg.enable (
        lib.mkMerge [
          (lib.mkIf pkgs.stdenv.hostPlatform.isDarwin {
            launchd.agents.notre-fleet-worker = {
              enable = true;
              config = {
                ProgramArguments = [ "${starter}" ];
                EnvironmentVariables.PATH = path;
                RunAtLoad = true;
                KeepAlive.SuccessfulExit = false;
                ThrottleInterval = retrySeconds;
                StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/notre-fleet-worker.log";
              };
            };
          })
          (lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
            systemd.user.services.notre-fleet-worker = {
              Unit = {
                Description = "NOTREcode fleet worker";
                After = [ "network-online.target" ];
              };
              Service = {
                ExecStart = "${starter}";
                Environment = [ "PATH=${path}" ];
                Restart = "on-failure";
                RestartSec = retrySeconds;
              };
              Install.WantedBy = [ "default.target" ];
            };
          })
        ]
      );
    };
}
