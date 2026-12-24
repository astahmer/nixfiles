{
  inputs,
  config,
  ...
}:
let
  hm = config.flake.modules.homeManager;
  username = config.nixfiles.username;
in
{
  # Standalone Home Manager profile for CachyOS/Arch. CachyOS is not a NixOS
  # host, so this reuses the portable Home Manager modules and enables the
  # generic-Linux target; system packages (Steam, Bottles, Sunshine, Docker,
  # Tailscale) stay managed by pacman/flatpak.
  config.flake.homeConfigurations.${config.nixfiles.linuxHomeName} =
    inputs.home-manager.lib.homeManagerConfiguration
      {
        pkgs = import inputs.nixpkgs {
          system = config.nixfiles.linuxSystem;
          config.allowUnfree = true;
        };

        extraSpecialArgs = { inherit inputs; };

        modules = [
          inputs.nix-index-database.homeModules.default
          hm.base
          hm.terminal
          hm.shell
          { nixfiles.homeName = config.nixfiles.linuxHomeName; }
          { nixfiles.node = inputs.nixpkgs-node.legacyPackages.${config.nixfiles.linuxSystem}.nodejs_24; }
          # hm.bitwarden is macOS-only here: the `secret` Swift CLI relies on
          # macOS posix_spawn/Keychain APIs and does not compile on Linux.
          # Use the Bitwarden desktop/flatpak client on this machine instead.
          hm.ssh
          hm.git
          hm.jujutsu
          hm.ryu
          hm.coding
          hm.zed
          hm.vscode
          hm.agents
          hm.tools
          hm.linuxApps
          hm.launcher
          hm.cliTools
          hm.codexConfig
          hm.iris
          hm.work
          hm.dshRuntime
          hm.githubRunner
          hm.devClis
          hm.notreFleetWorker

          # The fleet's notre build compiles the bun binary (`apps/cli/build.ts`); hm.coding ships bun on Darwin only.
          ({ pkgs, ... }: { home.packages = [ pkgs.bun ]; })

          {
            # cachyos joins the fleet the M4's `notre serve` coordinates, next to its land-queue lander role.
            # One slot: measured 2026-12-21 at 1.6-3.8 GB free RAM with swap full and the worker OOM-killed;
            # one typecheck already peaks ~2 GB (tsrs 1.9 GB), so a second slot does not fit.
            notreFleetWorker = {
              enable = true;
              coordinator = "ws://m4-work:7350";
              workerId = "cachyos";
              slots = 1;
            };

            # The land queue pins this lander to the probated build with `notre-update --rev <sha>`.
            devClis.notre = {
              checkout = "~/dev/maocode-main";
              repo = "~/dev/maocode";
              track = "main@origin";
              entry = "apps/cli/src/main.ts";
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

          (
            { config, ... }:
            let
              home = config.home.homeDirectory;
              serveHome = "${home}/.notrecode-serve";
              profileBin = "${config.home.profileDirectory}/bin";
            in
            {
              # The server this Mac pairs with, on the tailnet address. It replaces the hand-written
              # maocode-serve.service, which ran a copied pre-rename `mao` binary whose data file today's build does
              # not open. It serves ~/dev as its default project: notre refuses $HOME and its own home as one. Its home
              # is under ~/.notrecode*, which the busy-inhibit watcher counts as a persistent server, so an idle server
              # never keeps the box awake. Name, NOTRECODE_SERVE_UNIT and NotifyAccess match what `notre serve install`
              # writes, so `notre serve restart` and a takeover after `notre-update` stay inside this unit.
              systemd.user.services.notrecode-serve = {
                Unit = {
                  Description = "NOTREcode server (notre serve on 100.117.188.61:7340)";
                  After = [ "network-online.target" ];
                };
                Service = {
                  WorkingDirectory = "${home}/dev";
                  Environment = [
                    "NO_COLOR=1"
                    "NOTRECODE_HOME=${serveHome}"
                    "NOTRECODE_PROJECT=${home}/dev"
                    "NOTRECODE_SERVE_UNIT=notrecode-serve.service"
                    "PATH=${profileBin}:/usr/local/bin:/usr/bin:/bin"
                  ];
                  NotifyAccess = "all";
                  ExecStartPre = "/usr/bin/mkdir -p ${serveHome}";
                  ExecStart = "${profileBin}/notre serve --host 100.117.188.61 --port 7340";
                  Restart = "on-failure";
                  RestartSec = 5;
                  # A restart must not kill the detached process supervisor (or the dev servers it runs): they live in
                  # this unit's cgroup, and the default KillMode=control-group sends SIGTERM to every one of them.
                  KillMode = "process";
                };
                Install.WantedBy = [ "default.target" ];
              };
            }
          )

          (
            { pkgs, ... }:
            let
              # KPackage rejects a plasmoid whose package files are symlinks, so
              # the applet is built as a store directory and copied into place by
              # the activation script below instead of being linked by home.file.
              sleepBlockApplet = pkgs.runCommand "org.astahmer.sleepblock" { } ''
                mkdir -p $out/contents/ui
                cat >$out/metadata.json <<'JSON'
                {
                  "KPackageStructure": "Plasma/Applet",
                  "KPlugin": {
                    "Category": "System Information",
                    "Description": "Toggle manual sleep and screen-lock inhibition",
                    "Icon": "system-suspend-uninhibited",
                    "Id": "org.astahmer.sleepblock",
                    "License": "MIT",
                    "Name": "Sleep Block",
                    "Version": "1.0"
                  },
                  "X-Plasma-API-Minimum-Version": "6.0"
                }
                JSON
                cat >$out/contents/ui/main.qml <<'QML'
                import QtQuick
                import QtQuick.Layouts
                import org.kde.plasma.plasmoid
                import org.kde.kirigami as Kirigami
                import org.kde.plasma.plasma5support as P5Support

                PlasmoidItem {
                    id: root

                    property bool blocked: false

                    readonly property string toggleCommand: "/home/${username}/.local/bin/sleep-block-toggle"
                    readonly property string stateCommand: "/home/${username}/.local/bin/sleep-block-state"

                    switchWidth: Kirigami.Units.gridUnit * 10
                    switchHeight: Kirigami.Units.gridUnit * 8

                    toolTipMainText: "Sleep"
                    toolTipSubText: root.blocked ? "Blocked" : "Allowed"

                    P5Support.DataSource {
                        id: runner
                        engine: "executable"
                        connectedSources: []

                        onNewData: function (source, data) {
                            if (source === root.stateCommand) {
                                const value = String(data.stdout || "").trim()
                                if (value === "on" || value === "off") {
                                    root.blocked = value === "on"
                                }
                            }
                            runner.disconnectSource(source)
                        }
                    }

                    function refresh() {
                        runner.connectSource(root.stateCommand)
                    }

                    function toggle() {
                        runner.connectSource(root.toggleCommand)
                        refreshTimer.restart()
                    }

                    Timer {
                        interval: 5000
                        running: true
                        repeat: true
                        triggeredOnStart: true
                        onTriggered: root.refresh()
                    }

                    Timer {
                        id: refreshTimer
                        interval: 500
                        onTriggered: root.refresh()
                    }

                    compactRepresentation: MouseArea {
                        id: mouseArea

                        implicitWidth: Kirigami.Units.iconSizes.smallMedium
                        implicitHeight: Kirigami.Units.iconSizes.smallMedium
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton

                        onClicked: root.toggle()

                        Kirigami.Icon {
                            anchors.fill: parent
                            source: root.blocked ? "system-suspend-inhibited" : "system-suspend-uninhibited"
                            active: mouseArea.containsMouse
                        }
                    }

                    fullRepresentation: Item {
                        Layout.preferredWidth: Kirigami.Units.gridUnit * 12
                        Layout.preferredHeight: Kirigami.Units.gridUnit * 7

                        Column {
                            anchors.centerIn: parent
                            spacing: Kirigami.Units.smallSpacing

                            Kirigami.Icon {
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: Kirigami.Units.iconSizes.medium
                                height: Kirigami.Units.iconSizes.medium
                                source: root.blocked ? "system-suspend-inhibited" : "system-suspend-uninhibited"
                            }

                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: root.blocked ? "Sleep blocked" : "Sleep allowed"
                                color: Kirigami.Theme.textColor
                            }
                        }
                    }
                }
                QML
              '';
            in
            {
              home.homeDirectory = "/home/${username}";
              home.username = username;
              targets.genericLinux.enable = true;
              # maocode's CLI releases build here since GitHub-hosted jobs are refused for billing (2026-12-02). Only
              # release-cli.yml names `maocode-release` (RELEASE_RUNNER); its jobs run as maocode-runner, which has no
              # sudo and cannot see /home/astahmer, the fleet keys or mao-writer. docs/github-runner.md.
              githubRunner.cachyos-maocode-release = {
                url = "https://github.com/astahmer/maocode";
                user = "maocode-runner";
                labels = [ "maocode-release" ];
                defaultLabels = false;
              };
              # `ssh cachyos codex` runs bash with sshd's PATH (/usr/local/sbin:/usr/local/bin:/usr/bin) and reads no
              # startup file: Arch builds bash without SSH_SOURCE_BASHRC. Fleet tools call codex that way, so link the
              # profile's codex into /usr/local/bin; the link follows every generation. /usr is root's: `sudo -n`, warn on refusal.
              home.activation.codexOnSshPath = inputs.home-manager.lib.hm.dag.entryAfter [ "linkGeneration" ] ''
                if [ "$(/usr/bin/readlink /usr/local/bin/codex 2>/dev/null)" != "$HOME/.nix-profile/bin/codex" ]; then
                  /usr/bin/sudo -n /usr/bin/ln -sfn "$HOME/.nix-profile/bin/codex" /usr/local/bin/codex \
                    || echo "codex-on-ssh-path: run sudo ln -sfn $HOME/.nix-profile/bin/codex /usr/local/bin/codex" >&2
                fi
              '';
              home.file.".config/autostart/tailscale-systray.desktop".text = ''
                [Desktop Entry]
                Type=Application
                Name=Tailscale
                Exec=/usr/bin/tailscale systray
                Icon=tailscale
                Terminal=false
                X-GNOME-Autostart-enabled=true
              '';

              home.file.".local/bin/vicinae-toggle" = {
                executable = true;
                text = ''
                  #!/bin/sh
                  exec runuser -u ${username} -- env HOME=/home/${username} XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=wayland-1 DISPLAY=:0 /home/${username}/.nix-profile/bin/vicinae toggle
                '';
              };

              # Vicinae's portal shortcut registration never binds on
              # Plasma/Wayland, so KWin owns Alt+Space and forwards it to
              # Vicinae's StatusNotifierItem.
              home.file.".local/share/kwin/scripts/vicinae-hotkey/metadata.json" = {
                force = true;
                text = builtins.toJSON {
                  KPackageStructure = "KWin/Script";
                  KPlugin = {
                    Id = "vicinae-hotkey";
                    Name = "Vicinae Hotkey";
                    Description = "Alt+Space toggles Vicinae";
                    Icon = "input-keyboard";
                    Version = "1.0";
                    License = "MIT";
                  };
                  "X-Plasma-API" = "javascript";
                  "X-Plasma-MainScript" = "code/main.js";
                };
              };

              home.file.".local/share/kwin/scripts/vicinae-hotkey/contents/code/main.js" = {
                force = true;
                text = ''
                  registerShortcut("VicinaeToggle", "Vicinae: Toggle", "Alt+Space", function () {
                      callDBus(
                          "org.vicinae.WindowTracker",
                          "/StatusNotifierItem",
                          "org.kde.StatusNotifierItem",
                          "Activate",
                          0,
                          0
                      );
                  });
                '';
              };

              home.activation.vicinaeKwinShortcut =
                inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ]
                  ''
                    ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 --file kwinrc --group Plugins --key vicinae-hotkeyEnabled true || true
                    ${pkgs.kdePackages.kconfig}/bin/kwriteconfig6 --file kglobalshortcutsrc --group kwin --key VicinaeToggle "Alt+Space,none,Vicinae: Toggle" || true
                    /usr/bin/qdbus6 org.kde.KWin /KWin reconfigure || true
                  '';

              # Spectacle's Print shortcut opens the GUI. keyd intercepts the
              # single Print key (its chords are unreliable) and captures the
              # whole desktop straight to the clipboard as the logged-in user.
              home.file.".local/bin/screenshot-clipboard" = {
                force = true;
                executable = true;
                text = ''
                  #!/bin/sh
                  exec runuser -u ${username} -- env HOME=/home/${username} \
                    XDG_RUNTIME_DIR=/run/user/1000 \
                    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
                    WAYLAND_DISPLAY=wayland-1 \
                    XDG_CURRENT_DESKTOP=KDE \
                    /usr/bin/spectacle -f -b -c -n
                '';
              };

              # Caffeine-style switch: inhibits PowerDevil sleep and the KDE
              # screen locker until toggled off. A D-Bus inhibition dies with
              # the client that requested it, so the inhibition is held by a
              # live kde-inhibit process instead of a one-shot qdbus call.
              # State lives in the runtime dir so it disappears with the session.
              home.file.".local/bin/sleep-block-toggle" = {
                force = true;
                executable = true;
                text = ''
                  #!/bin/sh
                  set -eu

                  state="''${XDG_RUNTIME_DIR:-/run/user/1000}/sleep-block"

                  notify() {
                    /usr/bin/notify-send -a "Sleep Block" -i system-suspend "$1"
                  }

                  if [ -f "$state" ]; then
                    # shellcheck disable=SC1090
                    . "$state"
                    kill "$pid" 2>/dev/null || true
                    rm -f "$state"
                    notify "Sleep and screen locking allowed"
                  else
                    nohup /usr/bin/kde-inhibit --power --screenSaver sleep infinity >/dev/null 2>&1 &
                    printf 'pid=%s\n' "$!" >"$state"
                    notify "Sleep and screen locking blocked"
                  fi
                '';
              };

              home.file.".local/bin/sleep-block-state" = {
                force = true;
                executable = true;
                text = ''
                  #!/bin/sh
                  state="''${XDG_RUNTIME_DIR:-/run/user/1000}/sleep-block"
                  if [ -f "$state" ]; then
                    # shellcheck disable=SC1090
                    . "$state"
                    if kill -0 "$pid" 2>/dev/null; then
                      echo on
                      exit 0
                    fi
                  fi
                  echo off
                '';
              };

              # KPackage refuses symlinked package metadata, so the applet is
              # copied out of the store as real files. The copy is skipped when
              # the installed tree already matches, so switches leave the live
              # applet untouched. The widget is only added when the panel has no
              # entry yet.
              home.activation.sleepBlockWidget = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                plasmoid="$HOME/.local/share/plasma/plasmoids/org.astahmer.sleepblock"
                if ! diff -r ${sleepBlockApplet} "$plasmoid" >/dev/null 2>&1; then
                  rm -rf "$plasmoid"
                  mkdir -p "$(dirname "$plasmoid")"
                  cp -r ${sleepBlockApplet} "$plasmoid"
                  chmod -R u+w "$plasmoid"
                fi
                if ! grep -q "plugin=org.astahmer.sleepblock" "$HOME/.config/plasma-org.kde.plasma.desktop-appletsrc" 2>/dev/null; then
                  /usr/bin/qdbus6 org.kde.plasmashell /PlasmaShell org.kde.PlasmaShell.evaluateScript 'panels()[0].addWidget("org.astahmer.sleepblock")' || true
                fi
              '';

              # Baloo's content indexer took ~70% CPU, 0.9 GB RAM and a 2.4 GB index on this build/agent box. With
              # Indexing-Enabled=false its autostart condition stays false after a reboot; Dolphin and file dialogs
              # keep working, only full-text desktop search goes. KDE owns the file, so the key is set in place.
              home.activation.balooOff = inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                if command -v balooctl6 >/dev/null 2>&1 && ! grep -q '^Indexing-Enabled=false' "$HOME/.config/baloofilerc" 2>/dev/null; then
                  balooctl6 disable >/dev/null 2>&1 || true
                  balooctl6 purge >/dev/null 2>&1 || true
                fi
              '';

              # Idle suspend stays on (PowerDevil, 15 min on AC); work keeps the box awake by holding logind's sleep:idle
              # block inhibitor while it runs: landq gates, remote-test runs, maocode's keep-awake. Polkit treats SSH
              # sessions as non-local, where inhibit-block-sleep needs an admin, so this rule grants it to the login
              # user. /etc is root's: the activation installs it through `sudo -n` and only warns when sudo asks.
              home.activation.maocodeInhibitPolkit =
                let
                  rule = pkgs.writeText "50-maocode-inhibit.rules" ''
                    // nixfiles hosts/cachyos: let astahmer hold logind sleep/idle block inhibitors from SSH sessions (polkit treats them as
                    // non-local, where inhibit-block-sleep needs an admin). maocode landers, remote test runs and maocode servers keep the box
                    // awake only while they work; PowerDevil honours a sleep block and may still suspend once it is released.
                    polkit.addRule(function (action, subject) {
                      if ((action.id == "org.freedesktop.login1.inhibit-block-sleep" || action.id == "org.freedesktop.login1.inhibit-block-idle") && subject.user == "astahmer") {
                        return polkit.Result.YES;
                      }
                    });
                  '';
                  dest = "/etc/polkit-1/rules.d/50-maocode-inhibit.rules";
                in
                inputs.home-manager.lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                  if ! /usr/bin/sudo -n /usr/bin/cmp -s ${rule} ${dest} 2>/dev/null; then
                    /usr/bin/sudo -n /usr/bin/install -m 644 -o root -g root ${rule} ${dest} \
                      || echo "maocode-inhibit: install ${rule} as ${dest} with sudo so SSH work can block idle suspend" >&2
                  fi
                '';

              # 2026-12-12 03:24 the box suspended under a helper's plain-ssh scratch `mao serve` + headless Chromium:
              # only tools that wrap themselves in systemd-inhibit kept it awake. This watcher holds one logind sleep
              # block while the box is in use (a live SSH session, recent work under a scratch/CI/verify dir, a recent
              # vitest/playwright/scratch `notre serve`, or load > 2) and drops it when idle, so idle suspend still
              # happens. PowerDevil maps a logind `sleep` block to "interrupt session" and an `idle` block to "keep the
              # screen on", so only `sleep` is taken. Processes older than NOTRECODE_BUSY_MAX_AGE are ignored so orphans
              # cannot pin the box awake forever; persistent servers (including pre-rename homes) never count.
              systemd.user.services.maocode-busy-inhibit =
                let
                  watcher = pkgs.writeShellScript "maocode-busy-inhibit" ''
                    set -u
                    interval="''${NOTRECODE_BUSY_INTERVAL:-''${MAOCODE_BUSY_INTERVAL:-60}}"
                    max_age="''${NOTRECODE_BUSY_MAX_AGE:-''${MAOCODE_BUSY_MAX_AGE:-21600}}"
                    state="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/maocode-busy"
                    holder=""

                    release() {
                      if [ -n "$holder" ]; then
                        kill "$holder" 2>/dev/null
                        wait "$holder" 2>/dev/null
                        holder=""
                      fi
                    }
                    trap 'release; rm -f "$state"; exit 0' TERM INT

                    # A session counts only when it runs something besides sshd itself: DSH on the Mac keeps an
                    # `ssh -N -L` tunnel to dsh-runtime open all day, and that alone must not keep the box awake.
                    ssh_session() {
                      local id rest service status scope pid comm
                      while read -r id rest; do
                        service=$(/usr/bin/loginctl show-session "$id" -p Service --value 2>/dev/null)
                        status=$(/usr/bin/loginctl show-session "$id" -p State --value 2>/dev/null)
                        [ "$service" = sshd ] && [ "$status" != closing ] || continue
                        scope=$(/usr/bin/loginctl show-session "$id" -p Scope --value 2>/dev/null)
                        while read -r pid; do
                          comm=$(cat "/proc/$pid/comm" 2>/dev/null) || continue
                          case "$comm" in
                            sshd*) ;;
                            *)
                              echo "ssh session $id ($comm)"
                              return 0
                              ;;
                          esac
                        done 2>/dev/null <"/sys/fs/cgroup/user.slice/user-$(id -u).slice/$scope/cgroup.procs"
                      done < <(/usr/bin/loginctl list-sessions --no-legend 2>/dev/null)
                      return 1
                    }

                    persistent_home() {
                      case "$1" in
                        "" | "$HOME"/.notrecode* | "$HOME"/.maocode*) return 0 ;;
                        "$HOME"/fleet/mao-live-home* | "$HOME"/fleet/mao-coord-home*) return 0 ;;
                      esac
                      return 1
                    }

                    work_process() {
                      local pid age args cwd home
                      while read -r pid age args; do
                        [ "$age" -le "$max_age" ] || continue
                        cwd=$(readlink "/proc/$pid/cwd" 2>/dev/null) || continue
                        cwd="''${cwd% (deleted)}"
                        case "$cwd" in
                          "$HOME"/scratch* | "$HOME"/fleet/ci* | /tmp/notrecode-verify-* | /tmp/maocode-verify-*)
                            echo "pid $pid in $cwd"
                            return 0
                            ;;
                        esac
                        case "$args" in
                          *vitest* | *playwright*)
                            echo "pid $pid: ''${args:0:80}"
                            return 0
                            ;;
                          *"mao serve"* | *"notre serve"*)
                            home=$(tr '\0' '\n' 2>/dev/null <"/proc/$pid/environ" | /usr/bin/awk '
                              sub(/^MAOCODE_HOME=/, "") { old = $0; next }
                              sub(/^NOTRECODE_HOME=/, "") { current = $0 }
                              END { print current != "" ? current : old }
                            ')
                            if ! persistent_home "$home"; then
                              echo "pid $pid: notre serve $home"
                              return 0
                            fi
                            ;;
                        esac
                      done < <(/usr/bin/ps -u "$(id -u)" -o pid=,etimes=,args=)
                      return 1
                    }

                    high_load() {
                      local one
                      read -r one _ </proc/loadavg
                      if /usr/bin/awk -v l="$one" 'BEGIN { exit !(l > 2) }'; then
                        echo "load $one"
                        return 0
                      fi
                      return 1
                    }

                    while :; do
                      if reason=$(ssh_session || work_process || high_load); then
                        if [ -z "$holder" ] || ! kill -0 "$holder" 2>/dev/null; then
                          /usr/bin/systemd-inhibit --what=sleep --mode=block --who=maocode-busy \
                            --why="box in use: $reason" sleep infinity &
                          holder=$!
                          echo "holding sleep block: $reason"
                        fi
                        printf 'busy %s\n' "$reason" >"$state"
                      else
                        if [ -n "$holder" ]; then
                          echo "idle, releasing sleep block"
                        fi
                        release
                        printf 'idle\n' >"$state"
                      fi
                      sleep "$interval" &
                      wait $!
                    done
                  '';
                in
                {
                  Unit.Description = "Hold a logind sleep block while cachyos is in use (SSH, scratch work, tests, load)";
                  Service = {
                    Type = "simple";
                    ExecStart = "${pkgs.bash}/bin/bash ${watcher}";
                    Environment = [ "PATH=${pkgs.coreutils}/bin:${pkgs.gnused}/bin:/usr/bin" ];
                    Restart = "always";
                    RestartSec = "10s";
                    KillMode = "control-group";
                  };
                  Install.WantedBy = [ "default.target" ];
                };
            }
          )
        ];
      };
}
