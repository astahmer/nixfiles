{ inputs, ... }:
{
  # The zsh a new terminal opens: no plugin, no prompt program, nothing started before the first prompt.
  # `nice` typed alone replaces it with the full setup of shell.nix and shell-interactive.nix, which stays whole below
  # the early return in .zshrc. `nixfiles.bareShell.enable = false` brings the full setup back everywhere.
  config.flake.modules.homeManager.shellBare =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.nixfiles;
      pnpmHome = "${config.home.homeDirectory}/.local/share/pnpm";
      pnpmNixBin = "${inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.pnpm}/bin";
      mise = lib.getExe config.programs.mise.package;

      # The same entries in the same order as the full setup.
      path = [
        pnpmNixBin
        "${pnpmHome}/bin"
        "${config.home.profileDirectory}/bin"
        "/nix/var/nix/profiles/default/bin"
        "${config.home.homeDirectory}/.local/bin"
      ];

      aliases = lib.concatStrings (
        lib.mapAttrsToList (
          name: value: "alias -- ${lib.escapeShellArg name}=${lib.escapeShellArg value}\n"
        ) config.programs.zsh.shellAliases
      );

      bareZshrc = pkgs.writeText "bare.zshrc" ''
        typeset -U path fpath
        path=(${lib.escapeShellArgs path} $path)
        export PNPM_HOME="${pnpmHome}" PNPM_STORE_DIR="${pnpmHome}/store"

        # True when a file matching one of the patterns is in this folder or above it. Builtins only.
        _bare_up() {
          local dir=$PWD pattern
          local -a found
          while :; do
            for pattern; do
              found=($dir/$~pattern(N))
              (( $#found )) && return 0
            done
            [[ $dir == / ]] && return 1
            dir=''${dir:h}
          done
        }

        # mise runs only on entering or leaving a folder that has its config, never at a plain start or prompt.
        _bare_mise() {
          _bare_up '(.|)mise(|.*).toml' '.config/mise(|.*).toml' '(.|)mise/config(|.*).toml' '.config/mise/(config|mise)(|.*).toml' .tool-versions ||
            [[ -n ''${__MISE_DIFF-} ]] || return 0
          eval "$(${mise} hook-env -s zsh)"
        }
        chpwd_functions+=(_bare_mise)
        _bare_mise

        # Same as Home Manager's lazygit wrapper: leaving lazygit follows the folder it was in.
        lg() {
          export LAZYGIT_NEW_DIR_FILE=~/.lazygit/newdir
          command lazygit "$@"
          if [[ -f $LAZYGIT_NEW_DIR_FILE ]]; then
            cd "$(<$LAZYGIT_NEW_DIR_FILE)"
            rm -f $LAZYGIT_NEW_DIR_FILE
          fi
        }

        ${cfg.zshFunctions}
        ${aliases}
        [[ -o zle ]] || return 0

        HISTFILE="${config.programs.zsh.history.path}"
        HISTSIZE=${toString config.programs.zsh.history.size}
        SAVEHIST=${toString config.programs.zsh.history.save}
        setopt SHARE_HISTORY HIST_FCNTL_LOCK HIST_IGNORE_DUPS HIST_IGNORE_SPACE INTERACTIVE_COMMENTS
        bindkey -e
        PROMPT='%(?..%F{red}%?%f )%1~ %# '

        # `nice` alone opens the full setup. With a command it is the real nice.
        nice() {
          if (( $# )) || [[ ! -t 0 || ! -t 1 ]]; then
            command nice "$@"
          else
            NIXFILES_FULL_SHELL=1 exec zsh
          fi
        }

        # direnv, the same way as mise.
        _bare_direnv() {
          _bare_up .envrc || [[ -n ''${DIRENV_DIFF-} ]] || return 0
          eval "$(${lib.getExe config.programs.direnv.package} export zsh)"
        }
        chpwd_functions+=(_bare_direnv)
        _bare_direnv

        # Completion loads on the first Tab.
        _bare_first_tab() {
          # The widget stays defined: deleting it while it runs crashes zsh now and then.
          bindkey '^I' expand-or-complete
          ${config.programs.zsh.completionInit}
          ${cfg.zshCompletions}
          zle expand-or-complete
        }
        zle -N _bare_first_tab
        bindkey '^I' _bare_first_tab

        # Ghostty opens new tabs in the current folder, as in the full setup.
        if [[ -r "''${GHOSTTY_RESOURCES_DIR-}/shell-integration/zsh/ghostty-integration" ]]; then
          source "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration"
        fi
      '';
    in
    {
      options.nixfiles = {
        bareShell.enable = lib.mkEnableOption "a bare zsh by default, with the full setup behind `nice`";
        zshFunctions = lib.mkOption {
          type = lib.types.lines;
          default = "";
          description = "zsh functions both the bare and the full shell define. Definitions only: nothing here may start a program.";
        };
        zshCompletions = lib.mkOption {
          type = lib.types.lines;
          default = "";
          description = "zsh completions registered after compinit: at start in the full shell, on the first Tab in the bare one.";
        };
      };

      config.programs.zsh.initContent = lib.mkMerge [
        (lib.mkIf cfg.bareShell.enable (
          lib.mkOrder 100 ''
            if [[ -z ''${NIXFILES_FULL_SHELL-} ]]; then
              source ${bareZshrc}
              return
            fi
            # Not exported: a shell or an agent started from here is bare again.
            typeset +x NIXFILES_FULL_SHELL
          ''
        ))
        (lib.mkBefore cfg.zshFunctions)
        (lib.mkAfter cfg.zshCompletions)
      ];
    };
}
