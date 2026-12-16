{ config, inputs, ... }:
let
  executorEnabled = config.nixfiles.executor.enable;
in
{
  config.flake.modules.homeManager.agents =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      executorDir = "${config.home.homeDirectory}/.executor";
      packages = inputs.self.packages.${pkgs.stdenv.hostPlatform.system};
      executorScopeDir = executorDir;
      localAgentsSrc = lib.cleanSource ../assets/.agents;

      # Owner rules for scoped checks and one-pass landing until they are in
      # the pinned agents input. The assertions make a pin refresh that moves
      # either anchored paragraph fail loudly instead of silently dropping them.
      pinnedContract = builtins.readFile "${inputs.agents}/AGENTS.md";
      scopedChecksRule = "6. Run `pnpm test`, `pnpm lint`, `pnpm typecheck`, `pnpm fmt` once before the final summary, not after each change.";
      fleetChecksRule = "6. Run only the narrowest scoped checks; never run full suites on the local orchestrator machine, and run checks on remote fleet hosts when the project provides a remote runner.";
      oneLandAnchor = "5. After a rebase, check `jj log -r 'conflicts()'`. Resolve conflicts on the target line.";
      oneLandRule = "6. Land all ready work in one queue pass: green lines land, fix every red together in one pass and requeue, and rely on the land lock instead of polling for \"no land running\". Agents may land themselves.";
      globalContract =
        assert lib.assertMsg (lib.hasInfix scopedChecksRule pinnedContract)
          "modules/agents.nix: the scoped-checks paragraph moved in the pinned agents input; update the owner rule overlay";
        assert lib.assertMsg (lib.hasInfix oneLandAnchor pinnedContract)
          "modules/agents.nix: the Version control tail moved in the pinned agents input; update the owner rule overlay";
        builtins.replaceStrings
          [ scopedChecksRule oneLandAnchor ]
          [ fleetChecksRule (oneLandAnchor + "\n" + oneLandRule) ]
          pinnedContract;
      globalContractFile = pkgs.writeText "global-AGENTS.md" globalContract;

      # Base = the pinned astahmer/AGENTS repo (global contract + portable
      # skills); overlay = the Nix-local assets/.agents tree (machine-specific
      # skills and preferences), then the emilint lint rule sources. The
      # upstream repo owns the portable skill catalog; the overlay only adds
      # machine-specific skills.
      agentsWithSkillOverlays = pkgs.runCommandLocal "agents-with-overlays" { } ''
        mkdir -p "$out/skills"
        cp "${globalContractFile}" "$out/AGENTS.md"
        cp -R --no-preserve=mode "${inputs.agents}/.agents/skills/." "$out/skills/"

        # emilint owns executable lint assets and their companion guidance. The
        # Effect profile is part of `antislop` (see its EFFECT.md) instead of a
        # second catalog entry.
        mkdir -p "$out/skills/antislop/effect"
        cp -R --no-preserve=mode "${inputs.emilint}/ast-grep" "$out/skills/antislop/"
        cp -R --no-preserve=mode "${inputs.emilint}/oxlint" "$out/skills/antislop/"
        cp -R --no-preserve=mode "${inputs.emilint}/tests" "$out/skills/antislop/"
        cp -R --no-preserve=mode "${inputs.emilint}/profiles/effect/ast-grep" "$out/skills/antislop/effect/"
        cp -R --no-preserve=mode "${inputs.emilint}/profiles/effect/oxlint" "$out/skills/antislop/effect/"
        cp -R --no-preserve=mode "${inputs.emilint}/profiles/effect/tests" "$out/skills/antislop/effect/"
        cp "${inputs.emilint}/sgconfig.yml" "$out/skills/antislop/"
        cp "${inputs.emilint}/oxlint.test.config.json" "$out/skills/antislop/"
        cp "${inputs.emilint}/profiles/effect/sgconfig.yml" "$out/skills/antislop/effect/"
        cp "${inputs.emilint}/profiles/effect/oxlint.test.config.json" "$out/skills/antislop/effect/"

        # --no-preserve=mode: the appended section below needs a writable file.
        cp --no-preserve=mode "${inputs.emilint}/skills/antislop/SKILL.md" "$out/skills/antislop/"
        cp "${inputs.emilint}/CATALOG.md" "$out/skills/antislop/"
        cat >> "$out/skills/antislop/SKILL.md" <<'EFFECT_SECTION'

## Effect profile

The Effect rules are no longer a separately selectable skill: they live in
[EFFECT.md](EFFECT.md), with executable rules and fixtures under `effect/`.
EFFECT_SECTION

        # Machine-specific overlays win over the shared base; copied last so
        # the curated `antislop/EFFECT.md` survives. The upstream catalog now
        # ships `jj-linearize` and `verification-skill` itself, so the overlay
        # no longer duplicates or removes them.
        cp -R --no-preserve=mode "${localAgentsSrc}/." "$out/"
      '';

      cursorMcpBase = builtins.fromJSON (builtins.readFile ../assets/.cursor/mcp.json);
      cursorMcp = cursorMcpBase // {
        mcpServers =
          if executorEnabled then
            lib.mapAttrs (
              _: server:
              server
              // {
                env = (server.env or { }) // {
                  EXECUTOR_SCOPE_DIR = executorScopeDir;
                };
              }
            ) cursorMcpBase.mcpServers
          else
            builtins.removeAttrs cursorMcpBase.mcpServers [ "executor" ];
      };

      vscodeMcpBase = builtins.fromJSON (builtins.readFile ../assets/vscode/mcp.json);
      vscodeMcp = vscodeMcpBase // {
        servers =
          if executorEnabled then
            lib.mapAttrs (
              _: server:
              server
              // {
                env = (server.env or { }) // {
                  EXECUTOR_SCOPE_DIR = executorScopeDir;
                };
              }
            ) vscodeMcpBase.servers
          else
            builtins.removeAttrs vscodeMcpBase.servers [ "executor" ];
      };

      opencodeBase = builtins.fromJSON (builtins.readFile ../assets/.config/opencode/opencode.json);
      opencodeConfig = opencodeBase // {
        mcp =
          if executorEnabled then
            lib.mapAttrs (
              _: server:
              server
              // {
                env = (server.env or { }) // {
                  EXECUTOR_SCOPE_DIR = executorScopeDir;
                };
              }
            ) opencodeBase.mcp
          else
            builtins.removeAttrs opencodeBase.mcp [ "executor" ];
      };
      opencodeConfigJson = builtins.toJSON opencodeConfig;
    in
    {
      home.file.".agents".source = agentsWithSkillOverlays;
      # Codex discovers global instructions from CODEX_HOME/AGENTS.md.
      # Keep the source in the global agent tree while exposing the same
      # content through Codex's machine-local default home.
      home.sessionVariables.CODEX_HOME = "${config.home.homeDirectory}/.codex";
      home.file.".codex/AGENTS.md".source = "${agentsWithSkillOverlays}/AGENTS.md";
      home.file.".cursor/rules".source = ../assets/.cursor/rules;
      home.file.".claude/settings.json".source = ../assets/.claude/settings.json;

      home.file.".executor/executor.jsonc".source = ../assets/executor/executor.jsonc;
      home.file.".executor/setup.ts" = {
        source = ../assets/executor/setup.ts;
        executable = true;
      };

      home.file.".cursor/mcp.json".text = builtins.toJSON cursorMcp;
      home.file.".vscode/mcp.json".text = builtins.toJSON vscodeMcp;
      home.file."Library/Application Support/Code/User/mcp.json".text = builtins.toJSON vscodeMcp;

      # opencode config: use activation script to preserve user edits from app updates
      home.activation.opencodeConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
                config_file="${config.home.homeDirectory}/.config/opencode/opencode.json"
                candidate_config="$config_file.next.$$"
                current_sorted="$config_file.current.sorted"
                candidate_sorted="$candidate_config.sorted"

                # /usr/bin last: macOS find lacks -printf, which home-manager's
                # own activation steps rely on.
                export PATH="${pkgs.coreutils}/bin:${pkgs.diffutils}/bin:${pkgs.jq}/bin:$PATH:/usr/bin:/bin"
                ${pkgs.coreutils}/bin/mkdir -p "${config.home.homeDirectory}/.config/opencode"

                # Write the nix-managed config to a candidate file
                ${pkgs.coreutils}/bin/cat > "$candidate_config" <<'OPENCODE_CONFIG_EOF'
                ${opencodeConfigJson}
        OPENCODE_CONFIG_EOF

                # Only write if config doesn't exist or has changed
                config_changed=0
                if [ ! -f "$config_file" ]; then
                  config_changed=1
                else
                  ${pkgs.jq}/bin/jq -S . "$config_file" > "$current_sorted" 2>/dev/null || config_changed=1
                  ${pkgs.jq}/bin/jq -S . "$candidate_config" > "$candidate_sorted" 2>/dev/null || config_changed=1
                  if [ "$config_changed" -eq 0 ] && ! ${pkgs.diffutils}/bin/cmp -s "$current_sorted" "$candidate_sorted"; then
                    config_changed=1
                  fi
                fi

                if [ "$config_changed" -eq 1 ]; then
                  ${pkgs.coreutils}/bin/cp "$candidate_config" "$config_file"
                  ${pkgs.coreutils}/bin/chmod 600 "$config_file"
                  echo "opencode: initialized or updated $config_file" >&2
                fi

                ${pkgs.coreutils}/bin/rm -f "$candidate_config" "$current_sorted" "$candidate_sorted"
      '';

      home.file.".copilot/instructions/copilot.instructions.md".source =
        "${agentsWithSkillOverlays}/AGENTS.md";
      # Same global contract, wired into every harness that reads a
      # machine-local instructions file.
      home.file.".claude/CLAUDE.md".source = "${agentsWithSkillOverlays}/AGENTS.md";
      home.file.".config/opencode/AGENTS.md".source = "${agentsWithSkillOverlays}/AGENTS.md";

      home.file.".local/bin/cursor" = {
        text = ''
          #!/usr/bin/env bash
          set -euo pipefail
          exec "$HOME/.local/bin/cursor-agent" "$@"
        '';
        executable = true;
      };

      home.file.".copilot/skills".source =
        config.lib.file.mkOutOfStoreSymlink "${config.home.homeDirectory}/.agents/skills";
    };
}
