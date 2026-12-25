{
  inputs,
  ...
}:
{
  # The `secret` command and its shell files, nothing else: no SSH key, agent
  # socket, session variable or activation step. hm.bitwarden builds the full setup on top.
  config.flake.modules.homeManager.secretCli =
    {
      pkgs,
      lib,
      ...
    }:
    let
      secretPackage = inputs.self.packages.${pkgs.stdenv.hostPlatform.system}.secret;
      secretBin = "${secretPackage}/bin/secret";
      secretWrapper = pkgs.writeShellApplication {
        name = "secret";
        runtimeInputs = [
          pkgs.bitwarden-cli
          pkgs._1password-cli
          pkgs.coreutils
        ];
        text = ''
          # Unlock must never inherit a (possibly stale) session: it would
          # corrupt bw's protected auto-unlock key. The CLI also strips it.
          if [ -z "''${BW_SESSION:-}" ] && [ "''${1:-}" != "unlock" ]; then
            stored=""
            if [ "$(uname -s)" = "Darwin" ]; then
              stored="$(security find-generic-password -a bitwarden-session -s secret-cli -w 2>/dev/null || true)"
            fi
            if [ -z "$stored" ] && [ -r "''${SECRET_SESSION_FILE:-$HOME/.config/secret/session}" ]; then
              stored="$(cat "''${SECRET_SESSION_FILE:-$HOME/.config/secret/session}")"
            fi
            if [ -n "$stored" ]; then
              export BW_SESSION="$stored"
            fi
          fi
          exec ${secretBin} "$@"
        '';
      };
      # The wrapper is what lands on PATH, so its store path must also carry
      # the man page: `man secret` reads the profile's share/man, not a
      # dependency's.
      secret = pkgs.runCommand "secret" { } ''
        mkdir -p $out/bin $out/share/man/man1
        ln -s ${secretWrapper}/bin/secret $out/bin/secret
        # Looked up while building: builtins.pathExists would have to build the
        # package during evaluation, which `nix flake check --no-build` refuses.
        if [ -e ${secretPackage}/share/man/man1/secret.1.gz ]; then
          install -m644 ${secretPackage}/share/man/man1/secret.1.gz $out/share/man/man1/secret.1.gz
        fi
      '';
    in
    {
      options.secretCli.package = lib.mkOption {
        type = lib.types.package;
        readOnly = true;
        internal = true;
        default = secret;
        description = "The wrapped `secret` command, for modules that call it.";
      };

      config.home.packages = [ secret ];

      # The shell module sources these in every shell, so they come with the command.
      config.home.file.".config/secret/secret-completion.zsh".source =
        ../assets/bitwarden/secret-completion.zsh;
      config.home.file.".config/secret/secret-completion.bash".source =
        ../assets/bitwarden/secret-completion.bash;
      config.home.file.".config/secret/secret-shell.zsh".source = ../assets/bitwarden/secret-shell.zsh;
    };
}
