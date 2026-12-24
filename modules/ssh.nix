{ ... }:
{
  config.flake.modules.homeManager.ssh =
    {
      config,
      pkgs,
      lib,
      ...
    }:
    let
      # Commands to these hosts use connections that are already open. The helper
      # says which one, or none: a tunnel, a terminal and anything unusual connect
      # as they always did. `SSH_SHARE=off ssh ...` leaves it out for one command.
      sharedHosts = "cachyos-x8664-alex,m1-perso";
      shareHelper = pkgs.writeText "ssh-share.pl" (builtins.readFile ../assets/ssh/share.pl);
      sharedConnections = ''
        Match host ${sharedHosts} exec "exec ${pkgs.perl}/bin/perl ${shareHelper} %n 2>/dev/null"
          ControlPath ~/.ssh/share/%n-1
          Tag shared
      ''
      + lib.concatMapStrings (n: ''

        Match host ${sharedHosts} !tagged shared exec "test -e ~/.ssh/share/pick/$PPID-${toString n}"
          ControlPath ~/.ssh/share/%n-${toString n}
          Tag shared
      '') (lib.range 2 8);
    in
    {
      # Owns ~/.ssh/config: connection policy and peer aliases only — private
      # key materialization lives in the bitwarden module's activation step,
      # which is macOS-only (its `secret` CLI does not build on Linux). So the
      # default account key is named only on Darwin: on Linux the file would
      # not exist, and ssh would warn `no such identity` on every connection.
      #
      # Peer aliases resolve through Tailscale MagicDNS's search domain, so no
      # FQDNs are committed (repo is public). Entries ship to every machine
      # sharing this profile, making them reachable from each other:
      # `herdr --remote <alias>` works in both directions.
      home.file.".ssh/config".text = ''
        Include ~/.orbstack/ssh/config

        Host *
          ${lib.optionalString pkgs.stdenv.isDarwin "IdentityFile ~/.ssh/id_ed25519"}
          UserKnownHostsFile ~/.ssh/known_hosts ~/.ssh/known_hosts.github
          AddKeysToAgent yes
          ${lib.optionalString pkgs.stdenv.isDarwin "UseKeychain yes"}

        Host emi-wsl
          # Tailnet IPv4: the LAN name resolves to IPv6 that the WSL port forward does not serve.
          HostName 100.118.78.54
          User emi
          Port 2222

        Host cachyos-x8664-alex
          ServerAliveInterval 30
          ServerAliveCountMax 10

        Host m1-perso
          User ${config.home.username}
          ServerAliveInterval 30
          ServerAliveCountMax 3

        Host m4-pro
          User ${config.home.username}
          ServerAliveInterval 30
          ServerAliveCountMax 3
      ''
      # maocode is private and this Linux machine has no account key, so it
      # reaches the repository with a read-only deploy key. GitHub matches a
      # deploy key to its one repository, so it stays useless for anything
      # else; the key file is generated on the machine, never committed. Both
      # the plain host and the `github.com-maocode` alias offer that one key, so
      # a tool that spells `git@github.com:` directly still fetches.
      + lib.optionalString pkgs.stdenv.hostPlatform.isLinux ''
        Host github.com github.com-maocode
          HostName github.com
          User git
          IdentityFile ~/.ssh/maocode_deploy
          IdentitiesOnly yes

        # This Linux machine reaches the fleet with a key it generates itself
        # (`ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_fleet`), never committed.
        # The Macs' authorized_keys accept that one key; offering nothing else
        # here keeps the shared vault key out of the exchange. `m4-work` is the
        # M4's MagicDNS name, `mac-1` its LAN name, `m4-pro` the older alias.
        Host m1-perso m4-pro m4-work mac-1 emi-wsl
          IdentityFile ~/.ssh/id_ed25519_fleet
          IdentitiesOnly yes
      ''
      + "\n"
      + sharedConnections;

      # The other direction: the Macs accept this Linux machine's fleet key so
      # it can reach them. `from=` pins the key to the tailnet's own ranges (the
      # CGNAT block and Tailscale's IPv6 prefix), so it cannot be used from
      # anywhere else. The append is idempotent and keeps the entries the
      # Bitwarden module adds for the shared vault key.
      home.activation = lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
        sshFleetAuthorizedKey = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          authorizedKeys="$HOME/.ssh/authorized_keys"
          mkdir -p "$HOME/.ssh"
          chmod 700 "$HOME/.ssh"
          touch "$authorizedKeys"
          chmod 600 "$authorizedKeys"
          if ! ${pkgs.gnugrep}/bin/grep -qF " cachyos-fleet" "$authorizedKeys"; then
            echo 'from="100.64.0.0/10,fd7a:115c:a1e0::/48" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKy3boHAFaB8/DyncnxVqQwnqfBK1ii0gxBoJ3NqO6hE cachyos-fleet' >> "$authorizedKeys"
            echo "nixfiles: authorized the cachyos fleet key" >&2
          fi
        '';
      };

      # GitHub's published host keys (https://api.github.com/meta), so a machine
      # with no known_hosts entry can clone over SSH without a trust-on-first-use
      # prompt. Public data, so the same keys ship to every machine. The ed25519
      # fingerprint must be SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU.
      # A file of its own: ssh must keep writing new hosts to ~/.ssh/known_hosts.
      home.file.".ssh/known_hosts.github".text = ''
        github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
        github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
        github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
      '';
    };
}
