{ inputs, ... }:
{
  config.flake.modules.homeManager.shellInteractive =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      pnpmHome = "${config.home.homeDirectory}/.local/share/pnpm";
      pnpmBin = "${pnpmHome}/bin";
      # The pnpm-managed global bin dir also holds pnpm's own shims, so a
      # self-installed pnpm there shadows the pinned release (mao doctor reads
      # the first pnpm on PATH). The pinned release goes first.
      pnpmNixBin = "${inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pnpm}/bin";

      nixProfileBins = [
        "${config.home.profileDirectory}/bin"
        "/nix/var/nix/profiles/default/bin"
      ];

      nixPathSetup = ''
        export PATH="${lib.concatStringsSep ":" nixProfileBins}:${config.home.homeDirectory}/.local/bin:$PATH"
      '';

      jjPackage =
        if config.programs.jujutsu.package != null then config.programs.jujutsu.package else pkgs.jujutsu;

      misePackage = config.programs.mise.package;

      jjCompletionBash = pkgs.runCommand "jj-completion-bash" { } ''
        ${lib.getExe jjPackage} util completion bash > "$out"
      '';

      jjCompletionZsh =
        pkgs.runCommand "jj-completion-zsh"
          {
            nativeBuildInputs = [ pkgs.zsh ];
          }
          ''
            mkdir -p "$out/share/zsh/site-functions"
            ${lib.getExe jjPackage} util completion zsh > "$out/share/zsh/site-functions/_jj"
            zsh -fc 'zcompile "$1"' zcompile "$out/share/zsh/site-functions/_jj"
          '';

      starshipInitBash =
        pkgs.runCommand "starship-init-bash"
          {
            nativeBuildInputs = [ pkgs.starship ];
          }
          ''
            starship init bash --print-full-init > "$out"
          '';

      starshipInitZsh =
        pkgs.runCommand "starship-init-zsh"
          {
            nativeBuildInputs = [ pkgs.starship ];
          }
          ''
            starship init zsh > "$out"
          '';

      direnvHookBash =
        pkgs.runCommand "direnv-hook-bash"
          {
            nativeBuildInputs = [ pkgs.direnv ];
          }
          ''
            direnv hook bash > "$out"
          '';

      direnvHookZsh =
        pkgs.runCommand "direnv-hook-zsh"
          {
            nativeBuildInputs = [ pkgs.direnv ];
          }
          ''
            direnv hook zsh > "$out"
          '';

      miseInitBash =
        pkgs.runCommand "mise-init-bash"
          {
            nativeBuildInputs = [ misePackage ];
          }
          ''
            mise activate bash | sed '/^export PATH=/d' > "$out"
          '';

      miseInitZsh =
        pkgs.runCommand "mise-init-zsh"
          {
            nativeBuildInputs = [ misePackage ];
          }
          ''
            mise activate zsh | sed '/^export PATH=/d' > "$out"
          '';

      shellAliasNames = builtins.attrNames config.home.shellAliases;
      shellAliasPattern = lib.concatStringsSep "|" (map lib.escapeRegex shellAliasNames);

      shellAliasesFunction = ''
        aliases() {
          alias | sed -E 's/^alias //' | grep -E '^(${shellAliasPattern})='
        }
      '';

      approveFunction = ''
        approve() {
          if [[ $# -lt 1 ]]; then
            echo "Usage: approve <pull-request> [gh pr review flags]" >&2
            return 2
          fi

          local token
          token="$(command secret get global/gh-vincent-approve-najar)" || return 1
          if [[ -z "$token" ]]; then
            echo "approve: secret returned an empty token" >&2
            return 1
          fi

          GITHUB_TOKEN="$token" command gh pr review --approve "$@"
        }
      '';

      jjsearchFunction = ''
                jjsearch() {
                  local mode="fixed"
                  local search_mode="present"
                  local from="main@origin"
                  local to="@"
                  local pattern

                  while [[ $# -gt 0 ]]; do
                    case "$1" in
                      -r|--regex)
                        mode="regex"
                        shift
                        ;;
                      --history)
                        search_mode="history"
                        shift
                        ;;
                      -f|--from)
                        if [[ $# -lt 2 ]]; then
                          echo "jjsearch: missing value for $1" >&2
                          return 2
                        fi

                        from="$2"
                        shift 2
                        ;;
                      -t|--to)
                        if [[ $# -lt 2 ]]; then
                          echo "jjsearch: missing value for $1" >&2
                          return 2
                        fi

                        to="$2"
                        shift 2
                        ;;
                      -h|--help)
                        cat <<'EOF'
        Usage: jjsearch [--history] [--regex] [--from REVSET] [--to REVSET] PATTERN

        Defaults: --from main@origin --to @
        Default search mode: only lines still present in --to
        Use --history to search each commit in the range
        EOF
                        return 0
                        ;;
                      --)
                        shift
                        break
                        ;;
                      -*)
                        echo "jjsearch: unknown option: $1" >&2
                        return 2
                        ;;
                      *)
                        break
                        ;;
                    esac
                  done

                  pattern="$*"

                  if [[ -z "$pattern" ]]; then
                    echo "jjsearch: missing search pattern" >&2
                    return 2
                  fi

                  if [[ "$search_mode" == "history" ]]; then
                    jj log -G -r "changes($from, $to)" -p --git | awk -v pattern="$pattern" -v mode="$mode" -v search_mode="$search_mode" '
                    function matches(line) {
                      if (mode == "regex") {
                        return line ~ pattern
                      }

                      return index(line, pattern)
                    }

                    function column(line) {
                      if (mode == "regex") {
                        match(line, pattern)
                        return RSTART
                      }

                      return index(line, pattern)
                    }

                    function hunk_start(header,   range, parts) {
                      if (match(header, /\+[0-9]+(,[0-9]+)?/)) {
                        range = substr(header, RSTART + 1, RLENGTH - 1)
                        split(range, parts, ",")

                        return parts[1]
                      }

                      return 0
                    }

                    function emit_location(col) {
                      if (search_mode == "history") {
                        printf "%s %s:%d:%d\n", rev, file, new_line, col
                        return
                      }

                      printf "%s:%d:%d\n", file, new_line, col
                    }

                    search_mode == "history" && NF >= 5 && $3 ~ /^[0-9]{4}-[0-9]{2}-[0-9]{2}/ {
                      rev = $1
                      file = ""
                      in_hunk = 0
                      next
                    }

                    $1 == "diff" && $2 == "--git" {
                      file = $4
                      sub(/^b\//, "", file)
                      in_hunk = 0
                      next
                    }

                    /^@@ / {
                      new_line = hunk_start($0)
                      in_hunk = 1
                      next
                    }

                    in_hunk && substr($0, 1, 1) == "-" {
                      next
                    }

                    in_hunk && substr($0, 1, 1) == " " {
                      new_line++
                      next
                    }

                    in_hunk && substr($0, 1, 1) == "+" {
                      line = substr($0, 2)

                      if (matches(line)) {
                        col = column(line)

                        if (col < 1) {
                          col = 1
                        }

                        emit_location(col)
                        print "+" line
                      }

                      new_line++
                    }
                  '
                  else
                    jj diff --from "$from" --to "$to" --git | awk -v pattern="$pattern" -v mode="$mode" -v search_mode="$search_mode" '
                    function matches(line) {
                      if (mode == "regex") {
                        return line ~ pattern
                      }

                      return index(line, pattern)
                    }

                    function column(line) {
                      if (mode == "regex") {
                        match(line, pattern)
                        return RSTART
                      }

                      return index(line, pattern)
                    }

                    function hunk_start(header,   range, parts) {
                      if (match(header, /\+[0-9]+(,[0-9]+)?/)) {
                        range = substr(header, RSTART + 1, RLENGTH - 1)
                        split(range, parts, ",")

                        return parts[1]
                      }

                      return 0
                    }

                    function emit_location(col) {
                      printf "%s:%d:%d\n", file, new_line, col
                    }

                    $1 == "diff" && $2 == "--git" {
                      file = $4
                      sub(/^b\//, "", file)
                      in_hunk = 0
                      next
                    }

                    /^@@ / {
                      new_line = hunk_start($0)
                      in_hunk = 1
                      next
                    }

                    in_hunk && substr($0, 1, 1) == "-" {
                      next
                    }

                    in_hunk && substr($0, 1, 1) == " " {
                      new_line++
                      next
                    }

                    in_hunk && substr($0, 1, 1) == "+" {
                      line = substr($0, 2)

                      if (matches(line)) {
                        col = column(line)

                        if (col < 1) {
                          col = 1
                        }

                        emit_location(col)
                        print "+" line
                      }

                      new_line++
                    }
                  '
                  fi
                }
      '';

      jjEvolveFunction = ''
        jje() {
          local base="$1"
          if [[ -z "$base" ]]; then
            echo "Usage: jje <base>" >&2
            return 1
          fi
          jj duplicate "$base"::@ && jj squash -f "$base"::@ -u
        }
      '';

      jjCleanFunction = ''
        jjc() {
          local dry_run=""
          if [[ "$1" == "-n" || "$1" == "--dry-run" ]]; then
            dry_run=1
            shift
          fi
          if [[ $# -gt 1 ]]; then
            echo "Usage: jjc [-n|--dry-run] [REV]" >&2
            echo "  jjc         abandon empty commits below @ (ancestors of @)" >&2
            echo "  jjc REV     abandon empty commits above REV (strict descendants, every depth)" >&2
            return 1
          fi

          local range
          if [[ -n "$1" ]]; then
            range="$1:: ~ $1"
          else
            range="::@"
          fi

          # live working copies keep their revision and description; bookmark targets stay,
          # since plain abandon deletes bookmarks and --retain-bookmarks conflicts on merges
          local revset="($range) & empty() & ~working_copies() & ~bookmarks() & mutable()"

          local found
          if ! found="$(jj log -r "$revset" --no-graph -T 'change_id.shortest(8) ++ "\n"' 2>&1)"; then
            echo "jjc: $found" >&2
            return 1
          fi
          if [[ -z "$found" ]]; then
            echo "jjc: no empty commits to clean"
            return 0
          fi
          if [[ -n "$dry_run" ]]; then
            printf '%s\n' "$found"
            return 0
          fi
          jj abandon -r "$revset"
        }
      '';

      initagentFunction = ''
        initagent() {
          local src_dir="''${HOME}/.agents"
          local codex_home="''${CODEX_HOME:-$HOME/.codex}"
          local source_file="$codex_home/AGENTS.md"
          if [[ ! -f "$source_file" ]]; then
            source_file="$src_dir/AGENTS.md"
          fi
          if [[ ! -f "$source_file" ]]; then
            echo "initagent: global AGENTS.md not found (run nixapply first)" >&2
            return 1
          fi
          if [[ -e "$PWD/AGENTS.md" ]]; then
            echo "initagent: $PWD/AGENTS.md already exists; refusing to overwrite" >&2
            return 1
          fi
          cp "$source_file" "$PWD/AGENTS.md"
          echo "Copied global AGENTS.md from $source_file to $PWD/AGENTS.md"
          echo "Shared skills remain available at $src_dir/skills"
        }
      '';

      nixfilesHereFunction = ''
        nixfiles-here() {
          local target="''${XDG_CONFIG_HOME:-$HOME/.config}/nixfiles"
          local src
          src="$(pwd)"
          if [[ ! -f "$src/flake.nix" ]]; then
            echo "nixfiles-here: no flake.nix in $src" >&2
            return 1
          fi
          mkdir -p "$(dirname "$target")"
          ln -sfn "$src" "$target"
          echo "Linked $target -> $src"
        }
      '';
    in
    {
      programs.bash.initExtra = lib.mkAfter ''
        ${nixPathSetup}
        export PNPM_HOME="${pnpmHome}"
        export PNPM_STORE_DIR="${pnpmHome}/store"
        export PATH="${pnpmNixBin}:${pnpmBin}:$PATH"

        shopt -s histappend
        PROMPT_COMMAND="''${PROMPT_COMMAND:+$PROMPT_COMMAND; }history -a; history -n"

        ${jjsearchFunction}
        ${jjEvolveFunction}
        ${jjCleanFunction}
        ${initagentFunction}
        ${nixfilesHereFunction}
        ${approveFunction}
          ${shellAliasesFunction}
          source ${jjCompletionBash}
          source ${direnvHookBash}
          source ${miseInitBash}
          source ${starshipInitBash}
      '';

      programs.zsh.completionInit = ''
        fpath+=("${jjCompletionZsh}/share/zsh/site-functions")
        autoload -U compinit && compinit -C
        autoload -Uz _jj && compdef _jj jj
      '';

      programs.zsh.initContent = lib.mkMerge [
        (lib.mkBefore ''
          ${nixPathSetup}
          export PNPM_HOME="${pnpmHome}"
          export PNPM_STORE_DIR="${pnpmHome}/store"
          export PATH="${pnpmNixBin}:${pnpmBin}:$PATH"

          setopt APPEND_HISTORY
          setopt INC_APPEND_HISTORY
          setopt SHARE_HISTORY

          bindkey -e

          kill-port() {
            local port="$1"

            if [[ -z "$port" ]]; then
              echo "Usage: kill-port <port>"
              return 1
            fi

            lsof -ti:$port | xargs kill -9 2>/dev/null && echo "Killed process on port $port" || echo "No process found on port $port"
          }

          ${jjsearchFunction}
          ${jjEvolveFunction}
          ${jjCleanFunction}
          ${initagentFunction}
          ${nixfilesHereFunction}
          ${approveFunction}
          ${shellAliasesFunction}
        '')

        (lib.mkAfter ''
          source ${miseInitZsh}
          source ${starshipInitZsh}
          source ${direnvHookZsh}
        '')
      ];

      home.shellAliases = {
        # Uses NH_FLAKE (~/.config/nixfiles → clone). No need to cd into the repo.
        nixapply = "nixfiles-configure-nix-cache && nixfiles-absolute-worktrees && nh home switch -c macbook -b hm-backup";
        nixswitch = "nixfiles-configure-nix-cache && nixfiles-absolute-worktrees && nh home switch -c macbook -b hm-backup";
        nixupdate = "nixfiles-configure-nix-cache && nixfiles-absolute-worktrees && nh home switch -c macbook -b hm-backup -u";
        nixupdateall = "nixfiles-update-all";
        nixbootstrap = "nixfiles-bootstrap";
        nixlint = "nixfiles-check";
        nixcheck = "nixfiles-check";
        nixdoctor = "nixfiles-doctor";
        #
        zshconfig = "code ~/.config/zsh/.zshrc";
        jjconfig = "code $(jj config path --user)";
        jjaliases = "jj config list aliases --user | sed -E 's/^aliases\\.//'";
        jjpush = "jj push";
        gitaliases = "git config --global --get-regexp '^alias\\.' | sed -E 's/^alias\\.//'";
        opencodeconfig = "code ~/.config/opencode/opencode.json";
        npmrc = "code ~/.npmrc";
        gitconfig = "code ~/.gitconfig";
        gitignore = "code ~/.gitignore";
        sauce = "source ~/.config/zsh/.zshrc";
        #
        ppnm = "pnpm";
        pn = "pnpm";
        pnp = "pnpm";
        realpnpm = "${lib.getExe inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pnpm}";
        pkit = "pik";
        pkil = "pik";
        pdev = "pnpm run dev";
        pnpmi = "pnpm i";
        # https://github.com/oxidecomputer/skepsis
        sk = "${lib.getExe pkgs.nodejs_24} ${config.home.homeDirectory}/dev/deps/skepsis/cli.ts";
        ts = ", tsgo --noEmit";
        ai = "gh copilot suggest -t shell";
        plan = "plannotator";
        nts = "node --no-warnings=ExperimentalWarning --experimental-strip-types --experimental-transform-types --env-file-if-exists=.env";
      };
    };
}
