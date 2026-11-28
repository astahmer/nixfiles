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
          hm.bitwarden
          hm.herdrRemote
          hm.ssh
          hm.git
          hm.jujutsu
          hm.ryu
          hm.drydock
          hm.codexConfig
          hm.tokitoki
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
          (
            { pkgs, ... }:
            {
              home.packages = [ pkgs."karabiner-elements" ];

              home.file.".config/karabiner/karabiner.json".source = ./karabiner.json;
            }
          )
          # shiftshift is parked for now (owner, 2026-11-28). The module and its
          # pinned package stay in the tree; add `hm.shiftshift` back here to
          # restore the app copy, the `shift` CLI and the LaunchAgent.
          hm.macosApps
          hm.raycastLocalExtensions
          hm.devClis

          (
            { ... }:
            {
              home.homeDirectory = "/Users/${username}";
              home.username = username;

              # macosApps owns explicit copies in ~/Applications; keep the
              # native copier disabled because GUI packages stay out of the
              # profile to avoid duplicate app discovery.
              targets.darwin.copyApps.enable = false;

              # dshfiles telemetry reaches the in-DSH Traces panel in-process; set this only to export elsewhere.
              dsh.otelExport.enable = false;

              # `mao` follows main@origin from a workspace nobody edits; `mao-update` moves it.
              devClis.mao = {
                checkout = "~/dev/maocode-main";
                repo = "~/dev/maocode";
                track = "main@origin";
                entry = "apps/cli/src/main.ts";
                # About 65 % fewer instructions per call than the sources.
                bundle = {
                  entry = "apps/cli/dist/mao.mjs";
                  stamp = "apps/cli/dist/.source-commit";
                  build = "node apps/cli/build.ts --no-binaries";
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
