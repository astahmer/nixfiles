{ inputs, config, ... }:
let
  hm = config.flake.modules.homeManager;
  username = config.nixfiles.username;
in
{
  config.flake.homeConfigurations.${config.nixfiles.macHomeName} =
    inputs.home-manager.lib.homeManagerConfiguration
      {
        pkgs = import inputs.nixpkgs {
          system = config.nixfiles.macSystem;
          config = {
            allowUnfree = true;
            # Beekeeper Studio 6.1.4 bundles EOL Electron 39.8.10 with known CVEs;
            # permit only this exact version until it ships a supported runtime.
            permittedInsecurePackages = [ "beekeeper-studio-6.1.4" ];
          };
        };

        extraSpecialArgs = { inherit inputs; };

        modules = [
          inputs.nix-index-database.homeModules.default
          hm.base
          hm.terminal
          hm.shell
          {
            nixfiles.homeName = config.nixfiles.macHomeName;
            nixfiles.node = inputs.nixpkgs-node.legacyPackages.${config.nixfiles.macSystem}.nodejs_24;
            # New terminals open a bare zsh; `nice` opens the full one. Set to false for the full one everywhere.
            # m1 builds from this profile too: false here switches both Macs. For one Mac only, override it for that Mac.
            nixfiles.bareShell.enable = true;
          }
          hm.bitwarden
          hm.herdrRemote
          hm.ssh
          hm.git
          hm.jujutsu
          hm.ryu
          hm.drydock
          hm.codexConfig
          hm.t3code
          hm.dsh
          hm.coding
          hm.zed
          hm.vscode
          hm.agents
          hm.pi
          hm.tools
          hm.reclaim
          hm.cliTools
          hm.work
          hm.iris
          hm.testRemoteWorker
          (
            { pkgs, ... }:
            {
              home.packages = [ pkgs."karabiner-elements" ];

              home.file.".config/karabiner/karabiner.json".source = ./karabiner.json;
            }
          )
          (
            { pkgs, ... }:
            {
              # Tokitoki is gone (2026-12-24), but its two jobs were installed by its own activation script, so Home
              # Manager does not know them: stop them and drop their generated plists. Its data stays. Delete this
              # entry once the Mac and m1 have applied it.
              home.activation.tokitokiJobsGone = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                . ${import ../../lib/activation.nix { inherit pkgs; }}
                for label in org.nix-community.home.tokitoki org.nix-community.home.tokitoki-sync; do
                  plist="$HOME/Library/LaunchAgents/$label.plist"
                  if [ -e "$plist" ]; then
                    nixfiles_launch_agent_bootout "$label"
                    ${pkgs.coreutils}/bin/rm -f "$plist"
                    echo "tokitoki: stopped and removed $label" >&2
                  fi
                done
              '';
            }
          )
          (
            { ... }:
            {
              # m1-perso is the landing gate host: on AC it must never idle-sleep (battery and display sleep stay as
              # they are). This config also runs on the owner's Mac, so it acts only on m1's LocalHostName. pmset
              # writes root's settings: the activation uses `sudo -n` and only prints the command when sudo asks.
              home.activation.landerAcNoSleep = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                if [ "$(/usr/sbin/scutil --get LocalHostName 2>/dev/null)" = "Alexandres-MacBook-Pro" ]; then
                  ac="$(/usr/bin/pmset -g custom | /usr/bin/sed -n '/^AC Power:/,$p')"
                  if ! printf '%s\n' "$ac" | /usr/bin/grep -qE '^ sleep +0$' \
                    || ! printf '%s\n' "$ac" | /usr/bin/grep -qE '^ disksleep +0$'; then
                    /usr/bin/sudo -n /usr/bin/pmset -c sleep 0 disksleep 0 2>/dev/null \
                      || echo "lander-ac-no-sleep: run 'sudo pmset -c sleep 0 disksleep 0' so m1 never sleeps on AC" >&2
                  fi
                fi
              '';
            }
          )
          # shiftshift is parked for now (owner, 2026-11-28). The module and its
          # pinned package stay in the tree; add `hm.shiftshift` back here to
          # restore the app copy, the `shift` CLI and the LaunchAgent.
          hm.macosApps
          hm.nearfieldFast
          hm.raycastLocalExtensions
          hm.devClis
          hm.notreFleetWorker
          hm.fleetSweep
          hm.oldViews

          (
            { ... }:
            {
              home.homeDirectory = "/Users/${username}";
              home.username = username;

              # macosApps owns explicit copies in ~/Applications; keep the
              # native copier disabled because GUI packages stay out of the
              # profile to avoid duplicate app discovery.
              targets.darwin.copyApps.enable = false;
              services.nearfieldFast = {
                enable = true;
                enableHybrid = true;
              };

              # m1 joins the fleet the M4's `notre serve` coordinates; the M4 itself is the coordinator, not a worker.
              # Two slots: measured 2026-12-21 at 66% memory free, one unit shard ~0.5-1 GB.
              notreFleetWorker = {
                enable = true;
                coordinator = "ws://m4-work:7350";
                workerId = "m1-perso";
                slots = 2;
                onlyLocalHostName = "Alexandres-MacBook-Pro";
              };

              # The lead sweeps every fleet host from the landing consumer's main checkout (replaces fleetloop's ssh passes).
              nixfiles.fleetSweep = {
                enable = true;
                checkout = "/Users/${username}/dev/maocode-threads/landq-main";
                hosts = [
                  "m1-perso"
                  "astahmer@cachyos-x8664-alex"
                  "emi-wsl"
                ];
                onlyLocalHostName = "MacBook-Pro-de-Alexandre-2";
              };

              # Sundays: old jj operation views of the busiest repository go into an archive; the last 7 days stay.
              nixfiles.oldViews = {
                enable = true;
                repo = "/Users/${username}/dev/maocode";
                archive = "/Users/${username}/dev/maocode-old-views";
                copyTo = "m1-perso:maocode-old-views";
                onlyLocalHostName = "MacBook-Pro-de-Alexandre-2";
              };

              # dshfiles telemetry reaches the in-DSH Traces panel in-process; set this only to export elsewhere.
              dsh.otelExport.enable = false;

              # `notre` (NOTREcode) follows main@origin from a workspace nobody edits; `notre-update` moves it.
              devClis.notre = {
                checkout = "~/dev/maocode-main";
                repo = "~/dev/maocode";
                track = "main@origin";
                entry = "apps/cli/src/main.ts";
                # A serve that nears its heap limit writes up to two snapshots before it dies, so an OOM names its retainer.
                nodeArgs = [
                  "--heapsnapshot-near-heap-limit=2"
                  "--diagnostic-dir=/Users/${username}/.notrecode/diagnostics"
                ];
                # About 65 % fewer instructions per call than the sources.
                bundle = {
                  entry = "apps/cli/dist/notre.mjs";
                  stamp = "apps/cli/dist/.source-commit";
                  build = "node apps/cli/build.ts --no-binaries";
                  # `serve --hot` rebuilds apps/web/src into apps/web/dist; the bundle serves its embedded UI and cannot reach those sources.
                  sourceFlags = [ "--hot" ];
                };
                completions = [
                  "completions"
                  "zsh"
                ];
              };
            }
          )
        ];
      };
}
