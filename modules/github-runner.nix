{ ... }:
{
  # Self-hosted GitHub Actions runner as a systemd user service, for hosts on standalone Home Manager (CachyOS is not
  # NixOS, so `services.github-runners` is unavailable). It mirrors that module: the runner registers once from a
  # one-hour registration token, then runs from its own credentials in the state directory. Register (or re-register)
  # by writing a fresh token to `tokenFile` (0600, outside the repo) and restarting the unit:
  #   umask 077; gh api -X POST repos/<owner>/<repo>/actions/runners/registration-token --jq .token > <tokenFile>
  #   rm -f ~/.local/state/github-runner/<name>/.runner; systemctl --user restart github-runner-<name>
  # nodejs is on PATH because pnpm/action-setup runs `node` before any setup-node step.
  # Jobs run as this user, so only point repositories you own at it. Linger keeps the unit up without a login.
  config.flake.modules.homeManager.githubRunner =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.githubRunner;
      home = config.home.homeDirectory;
      mkService =
        name: runner:
        let
          stateDir = "${home}/.local/state/github-runner/${name}";
          tokenFile = "${home}/.config/github-runner/${name}.token";
          start = pkgs.writeShellScript "github-runner-${name}-start" ''
            set -eu
            export RUNNER_ROOT=${lib.escapeShellArg stateDir}
            ${pkgs.coreutils}/bin/mkdir -p "$RUNNER_ROOT/_work"
            if [ ! -f "$RUNNER_ROOT/.runner" ]; then
              if [ ! -s ${lib.escapeShellArg tokenFile} ]; then
                echo "github-runner-${name}: not registered; write a registration token to ${tokenFile} and restart" >&2
                exit 1
              fi
              token=$(${pkgs.coreutils}/bin/cat ${lib.escapeShellArg tokenFile})
              ${runner.package}/bin/Runner.Listener configure --unattended --disableupdate --replace \
                --url ${lib.escapeShellArg runner.url} \
                --name ${lib.escapeShellArg name} \
                --labels ${lib.escapeShellArg (lib.concatStringsSep "," runner.labels)} \
                --work "$RUNNER_ROOT/_work" \
                --token "$token"
              # A registration token is single-use and expires within the hour: nothing to keep.
              ${pkgs.coreutils}/bin/rm -f ${lib.escapeShellArg tokenFile}
            fi
            exec ${runner.package}/bin/Runner.Listener run --startuptype service
          '';
        in
        lib.nameValuePair "github-runner-${name}" {
          Unit = {
            Description = "GitHub Actions runner ${name}";
            After = [ "network-online.target" ];
          };
          Service = {
            Type = "simple";
            WorkingDirectory = home;
            Environment = [
              "PATH=${lib.makeBinPath runner.extraPackages}:/usr/bin:/bin"
              "RUNNER_ROOT=${stateDir}"
            ];
            ExecStart = "${start}";
            Restart = "on-failure";
            RestartSec = "30s";
            KillMode = "process";
            KillSignal = "SIGINT";
            TimeoutStopSec = "5min";
          };
          Install.WantedBy = [ "default.target" ];
        };
    in
    {
      options.githubRunner = lib.mkOption {
        default = { };
        description = "Self-hosted GitHub Actions runners, keyed by runner name.";
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              url = lib.mkOption {
                type = lib.types.str;
                description = "Repository or organisation URL the runner registers with.";
              };
              labels = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Labels added to the default self-hosted, Linux and X64 ones.";
              };
              package = lib.mkOption {
                type = lib.types.package;
                default = pkgs.github-runner;
                description = "Runner package.";
              };
              extraPackages = lib.mkOption {
                type = lib.types.listOf lib.types.package;
                default = with pkgs; [
                  bashInteractive
                  coreutils
                  findutils
                  gnugrep
                  gnused
                  gawk
                  gnutar
                  gzip
                  xz
                  unzip
                  which
                  curl
                  git
                  jq
                  gh
                  awscli2
                  nodejs
                ];
                description = "Tools on the jobs' PATH ahead of the host's /usr/bin.";
              };
            };
          }
        );
      };

      config.systemd.user.services = lib.mapAttrs' mkService cfg;
    };
}
