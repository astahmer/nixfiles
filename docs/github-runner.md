# Self-hosted GitHub Actions runners

`modules/github-runner.nix` runs a runner per `githubRunner.<name>` entry. CachyOS is Arch with standalone Home
Manager, so there is no NixOS `services.github-runners`.

## maocode release runner on cachyos

`githubRunner.cachyos-maocode-release` (hosts/cachyos) builds and signs maocode's CLI releases.

1. Routing: it registers with the single label `maocode-release` (`--no-default-labels`, so no `self-hosted`, `Linux`
   or `X64`). The repository variable `RELEASE_RUNNER=maocode-release` is what `release-cli.yml` puts in `runs-on`; a
   maocode test fails when any other workflow names that label or variable.
2. Isolation: jobs run as `maocode-runner` (home `/home/maocode-runner`, mode 700, shell nologin, not in wheel or
   docker) through the system unit `github-runner-cachyos-maocode-release.service`. The unit sets `NoNewPrivileges`,
   `RestrictSUIDSGID`, `ProtectSystem=strict`, `PrivateTmp` and `ProtectHome=tmpfs` with only the runner's home bound
   back, so `/home/astahmer` (fleet keys) and `/home/mao-writer` are not even visible, and `sudo` cannot run.
3. Secrets: `MAOCODE_RELEASE_SIGNING_KEY` lives only in the repository's Actions secrets. The job hands it to
   `tooling/release-sign` through the environment; it is never written to disk.
4. Forks: the repository is private and `release-cli.yml` has no `pull_request` trigger; its job also requires
   `github.repository == 'astahmer/maocode'` and a non-fork repository.

## Install or update (root step, once per unit change)

Home Manager cannot write `/etc/systemd/system`, so a switch only builds the unit and the installer, and warns when the
installed unit is stale. As astahmer (passwordless sudo):

```sh
nh home switch ~/.config/nixfiles -c cachyos   # builds ~/.config/github-runner/github-runner-<name>.service
github-runner-cachyos-maocode-release-install  # useradd if missing, chmod 700, register, install + enable the unit
```

The installer is idempotent. On first install it asks GitHub for a one-hour registration token with astahmer's `gh`
login, or reads it from stdin when cachyos' `gh` is not logged in (from the Mac:
`gh api -X POST repos/astahmer/maocode/actions/runners/registration-token --jq .token | ssh cachyos github-runner-cachyos-maocode-release-install`),
and pipes it straight into `/home/maocode-runner/.config/github-runner/<name>.token` (0600); the unit's start
script registers once and deletes the token. Re-register: `sudo rm /home/maocode-runner/.local/state/github-runner/<name>/.runner`,
then rerun the installer.

Equivalent manual commands (what the installer runs):

```sh
sudo useradd --create-home --home-dir /home/maocode-runner --user-group --shell /usr/bin/nologin maocode-runner
sudo chmod 700 /home/maocode-runner
gh api -X POST repos/astahmer/maocode/actions/runners/registration-token --jq .token \
  | sudo -u maocode-runner sh -c 'umask 077; d=/home/maocode-runner/.config/github-runner; mkdir -p $d; cat > $d/cachyos-maocode-release.token'
sudo install -m 644 ~/.config/github-runner/github-runner-cachyos-maocode-release.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now github-runner-cachyos-maocode-release.service
```

## Verify

```sh
sudo -u maocode-runner ls /home/astahmer /home/mao-writer   # Permission denied
sudo -u maocode-runner sudo -n true                         # fails: not in sudoers
sudo systemd-run --pipe --wait -p User=maocode-runner -p ProtectHome=tmpfs -p BindPaths=/home/maocode-runner ls /home
gh api repos/astahmer/maocode/actions/runners --jq '.runners[] | {name, status, labels: [.labels[].name]}'
```

## Remove

```sh
sudo systemctl disable --now github-runner-cachyos-maocode-release.service
sudo rm /etc/systemd/system/github-runner-cachyos-maocode-release.service && sudo systemctl daemon-reload
gh api -X DELETE repos/astahmer/maocode/actions/runners/<id>
sudo userdel -r maocode-runner
```
