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
      executorScopeDir = executorDir;
      localAgentsSrc = lib.cleanSource ../assets/.agents;
      activationLib = import ../lib/activation.nix { inherit pkgs; };
      # The Mac profile supplies the Bitwarden-backed secret command.
      starboardEnabled = pkgs.stdenv.hostPlatform.isDarwin;
      starboardUrl = "https://stars.astahmer.dev/mcp";
      starboardToken = ''
        set -euo pipefail
        cd "$HOME"
        export PATH="${pkgs.coreutils}/bin:/usr/bin:/bin"
        if ! STARBOARD_API_TOKEN="$(
          "$HOME/.nix-profile/bin/secret" get --config "$HOME/.config/secret/config.json" starboard-api-token |
            ${pkgs.gawk}/bin/awk '/^sb_live_[A-Za-z0-9_-]{43}$/ { token=$0; count++ } END { if (count != 1) exit 1; print token }'
        )"; then
          echo "Starboard: unlock Bitwarden with secret unlock --store and check STARBOARD_API_TOKEN." >&2
          exit 1
        fi
      '';
      starboardMcp = pkgs.writeShellScript "starboard-mcp" ''
        ${starboardToken}
        export API_ACCESS_TOKEN="$STARBOARD_API_TOKEN"
        exec ${pkgs.mcp-proxy}/bin/mcp-proxy --transport streamablehttp --log-level ERROR ${starboardUrl}
      '';
      # Claude Code speaks Streamable HTTP itself: a headers helper instead of a
      # stdio bridge saves one mcp-proxy python per Claude session.
      starboardHeaders = pkgs.writeShellScript "starboard-mcp-headers" ''
        ${starboardToken}
        printf '{"Authorization":"Bearer %s"}\n' "$STARBOARD_API_TOKEN"
      '';
      starboardClaudeJson = builtins.toJSON {
        type = "http";
        url = starboardUrl;
        headersHelper = "${config.home.homeDirectory}/.local/libexec/starboard-mcp-headers";
      };

      # Base = the pinned astahmer/AGENTS repo (global contract + portable
      # skills); overlay = the Nix-local assets/.agents tree (machine-specific
      # skills and preferences), then the emilint lint rule sources. The
      # upstream repo owns the portable skill catalog; the overlay only adds
      # machine-specific skills.
      agentsWithSkillOverlays = pkgs.runCommandLocal "agents-with-overlays" { } ''
        mkdir -p "$out/skills"
        cp --no-preserve=mode "${inputs.agents}/AGENTS.md" "$out/AGENTS.md"
        ${lib.optionalString starboardEnabled ''
          cat >> "$out/AGENTS.md" <<'STARS'

          ## GitHub stars

          When looking for libraries or reference implementations, search the owner's
          GitHub stars with Starboard's `search_entries` tool. Try a short keyword per
          query. Use `list_providers` for the GitHub provider ID and `get_entry` for details.
          On the NOTREcode gateway, use `tools.call` with operation
          `mcp.starboard.search_entries` and input `{"query":"local-first"}`.
          STARS
        ''}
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
      home.file.".local/libexec/starboard-mcp" = lib.mkIf starboardEnabled {
        source = starboardMcp;
      };
      home.file.".local/libexec/starboard-mcp-headers" = lib.mkIf starboardEnabled {
        source = starboardHeaders;
      };
      home.activation.starboardMcp = lib.mkIf starboardEnabled (
        lib.hm.dag.entryAfter [ "linkGeneration" "codexConfig" "secretGlobalConfig" ] ''
          if [ "''${DRY_RUN:-0}" != 1 ]; then
            (
              . ${activationLib}
              cd "$HOME"
              bin="$HOME/.nix-profile/bin"
              launcher="$HOME/.local/libexec/starboard-mcp"
              for profile in "$HOME" "''${CLAUDE_CONFIG_DIR:-}" \
                "$HOME"/.dsh/plugins/ai-accounts/homes/claude_* \
                "''${NOTRECODE_HOME:-$HOME/.notrecode}"/ai-accounts/profiles/claude/*; do
                [ -d "$profile" ] || continue
                [ "$profile" != "''${NOTRECODE_HOME:-$HOME/.notrecode}/ai-accounts/profiles/claude/backups" ] || continue
                claude_config="$profile/.claude.json"
                if ! ${pkgs.jq}/bin/jq -e --argjson want '${starboardClaudeJson}' \
                  '.mcpServers.starboard | (.type == $want.type and .url == $want.url and .headersHelper == $want.headersHelper)' \
                  "$claude_config" >/dev/null 2>&1; then
                  (
                    if [ "$profile" = "$HOME" ]; then
                      unset CLAUDE_CONFIG_DIR
                    else
                      export CLAUDE_CONFIG_DIR="$profile"
                    fi
                    if ${pkgs.jq}/bin/jq -e '.mcpServers.starboard' "$claude_config" >/dev/null 2>&1; then
                      nixfiles_step starboard claude-remove 20s "$bin/claude" mcp remove --scope user starboard
                    fi
                    nixfiles_step starboard claude 20s "$bin/claude" mcp add-json --scope user starboard '${starboardClaudeJson}'
                  )
                fi
              done
              nixfiles_step starboard codex 20s "$bin/codex" mcp add starboard -- "$launcher"
              if [ -x "$bin/notre" ]; then
                notre_flags=(--json)
                if [ -f "''${NOTRECODE_HOME:-$HOME/.notrecode}/servers/served.json" ]; then
                  notre_flags+=(--remote)
                fi
                if ! nixfiles_step starboard inspect 60s "$bin/notre" mcp servers config "''${notre_flags[@]}" |
                  ${pkgs.jq}/bin/jq -e --arg launcher "$launcher" 'any(.[]; .server.name == "starboard" and .server.transport.command == $launcher)' >/dev/null; then
                  nixfiles_step starboard notre 60s "$bin/notre" mcp add starboard --replace "''${notre_flags[@]}" -- "$launcher" |
                    ${pkgs.jq}/bin/jq -r '"starboard: NOTREcode \(.state), \(.operations | length) tools"'
                fi
              fi
            )
          fi
        ''
      );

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
