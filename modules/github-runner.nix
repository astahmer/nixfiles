{ ... }:
{
  # Self-hosted GitHub Actions runner as a systemd user service, for hosts on standalone Home Manager (CachyOS is not
  # NixOS, so `services.github-runners` is unavailable). It mirrors that module: the runner registers once from a
  # one-hour registration token, then runs from its own credentials in the state directory. Register (or re-register)
  # by writing a fresh token to `tokenFile` (0600, outside the repo) and restarting the unit:
  #   umask 077; gh api -X POST repos/<owner>/<repo>/actions/runners/registration-token --jq .token > <tokenFile>
  #   rm -f ~/.local/state/github-runner/<name>/.runner; systemctl --user restart github-runner-<name>
  # nodejs is on PATH because pnpm/action-setup runs `node` before any setup-node step.
  # Without `user`, jobs run as the Home Manager user (a user unit; linger keeps it up without a login), so only point
  # repositories you own at it. With `user`, jobs run as that dedicated account through a hardened system unit: the
  # account is not in wheel, cannot gain privileges and sees no other /home. Root installs that unit, so Home Manager
  # only builds it (`~/.config/github-runner/<name>.service`, which also keeps its store paths alive) and ships
  # `github-runner-<name>-install`, which creates the account, registers it with a fresh token and enables the unit
  # through sudo. Rerun the installer whenever a switch reports the installed unit is stale. docs/github-runner.md.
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
      paths =
        name: runner:
        let
          root = if runner.user == null then home else "/home/${runner.user}";
        in
        {
          inherit root;
          stateDir = "${root}/.local/state/github-runner/${name}";
          tokenFile = "${root}/.config/github-runner/${name}.token";
        };
      startScript =
        name: runner:
        let
          inherit (paths name runner) stateDir tokenFile;
        in
        pkgs.writeShellScript "github-runner-${name}-start" ''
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
              --labels ${lib.escapeShellArg (lib.concatStringsSep "," runner.labels)} ${
                lib.optionalString (!runner.defaultLabels) "--no-default-labels"
              } \
              --work "$RUNNER_ROOT/_work" \
              --token "$token"
            # A registration token is single-use and expires within the hour: nothing to keep.
            ${pkgs.coreutils}/bin/rm -f ${lib.escapeShellArg tokenFile}
          fi
          exec ${runner.package}/bin/Runner.Listener run --startuptype service
        '';
      jobPath = runner: "${lib.makeBinPath runner.extraPackages}:/usr/bin:/bin";
      mkService =
        name: runner:
        let
          inherit (paths name runner) stateDir;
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
              "PATH=${jobPath runner}"
              "RUNNER_ROOT=${stateDir}"
            ];
            ExecStart = "${startScript name runner}";
            Restart = "on-failure";
            RestartSec = "30s";
            KillMode = "process";
            KillSignal = "SIGINT";
            TimeoutStopSec = "5min";
          };
          Install.WantedBy = [ "default.target" ];
        };
      unitName = name: "github-runner-${name}.service";
      systemUnit =
        name: runner:
        let
          inherit (paths name runner) root stateDir;
        in
        pkgs.writeText (unitName name) ''
          [Unit]
          Description=GitHub Actions runner ${name} (as ${runner.user})
          After=network-online.target
          Wants=network-online.target

          [Service]
          Type=simple
          User=${runner.user}
          Group=${runner.user}
          WorkingDirectory=${root}
          Environment="PATH=${jobPath runner}"
          Environment=HOME=${root}
          Environment=RUNNER_ROOT=${stateDir}
          ExecStart=${startScript name runner}
          Restart=on-failure
          RestartSec=30s
          KillMode=process
          KillSignal=SIGINT
          TimeoutStopSec=5min
          NoNewPrivileges=yes
          ProtectSystem=strict
          ProtectHome=tmpfs
          BindPaths=${root}
          PrivateTmp=yes
          PrivateDevices=yes
          ProtectKernelTunables=yes
          ProtectKernelModules=yes
          ProtectControlGroups=yes
          RestrictSUIDSGID=yes

          [Install]
          WantedBy=multi-user.target
        '';
      installer =
        name: runner:
        let
          inherit (paths name runner) root stateDir tokenFile;
          repo = lib.removePrefix "https://github.com/" runner.url;
          sudo = "/usr/bin/sudo";
        in
        pkgs.writeShellScriptBin "github-runner-${name}-install" ''
          set -eu
          user=${lib.escapeShellArg runner.user}
          if ! /usr/bin/id "$user" >/dev/null 2>&1; then
            ${sudo} /usr/bin/useradd --create-home --home-dir ${root} --user-group --shell /usr/bin/nologin "$user"
          fi
          ${sudo} /usr/bin/chmod 700 ${root}
          if ! ${sudo} /usr/bin/test -f ${stateDir}/.runner; then
            # The registration token goes from gh (or stdin, e.g. `gh api … | ssh host <this>` from a logged-in machine)
            # straight into the runner's 0600 file; it is never printed.
            if [ -t 0 ]; then
              ${pkgs.gh}/bin/gh api -X POST repos/${repo}/actions/runners/registration-token --jq .token
            else
              ${pkgs.coreutils}/bin/cat
            fi \
              | ${sudo} -u "$user" /bin/sh -c 'umask 077; /usr/bin/mkdir -p "$(/usr/bin/dirname "$1")"; /usr/bin/cat > "$1"' sh ${tokenFile}
          fi
          ${sudo} /usr/bin/install -m 644 ${systemUnit name runner} /etc/systemd/system/${unitName name}
          ${sudo} /usr/bin/systemctl daemon-reload
          ${sudo} /usr/bin/systemctl enable ${unitName name}
          ${sudo} /usr/bin/systemctl restart ${unitName name}
          /usr/bin/systemctl is-active ${unitName name}
        '';
      userRunners = lib.filterAttrs (_: runner: runner.user == null) cfg;
      systemRunners = lib.filterAttrs (_: runner: runner.user != null) cfg;
    in
    {
      options.githubRunner = lib.mkOption {
        default = { };
        description = "Self-hosted GitHub Actions runners, keyed by runner name.";
        type = lib.types.attrsOf (
          lib.types.submodule {
            options = {
              user = lib.mkOption {
                type = lib.types.nullOr lib.types.str;
                default = null;
                description = "Dedicated account the jobs run as, through a root-installed system unit; null runs them as the Home Manager user.";
              };
              url = lib.mkOption {
                type = lib.types.str;
                description = "Repository or organisation URL the runner registers with.";
              };
              labels = lib.mkOption {
                type = lib.types.listOf lib.types.str;
                default = [ ];
                description = "Labels added to the default self-hosted, Linux and X64 ones.";
              };
              defaultLabels = lib.mkOption {
                type = lib.types.bool;
                default = true;
                description = "Also register the generic self-hosted, Linux and X64 labels; turn off so only workflows naming one of `labels` can reach the runner.";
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

      config = {
        systemd.user.services = lib.mapAttrs' mkService userRunners;
        home.packages = lib.mapAttrsToList installer systemRunners;
        home.file = lib.mapAttrs' (
          name: runner:
          lib.nameValuePair ".config/github-runner/${unitName name}" { source = systemUnit name runner; }
        ) systemRunners;
        home.activation = lib.mapAttrs' (
          name: runner:
          lib.nameValuePair "githubRunner-${name}" (
            lib.hm.dag.entryAfter [ "writeBoundary" ] ''
              if ! ${pkgs.diffutils}/bin/cmp -s ${systemUnit name runner} /etc/systemd/system/${unitName name}; then
                echo "github-runner-${name}: the installed system unit is missing or stale; run github-runner-${name}-install" >&2
              fi
            ''
          )
        ) systemRunners;
      };
    };
}
