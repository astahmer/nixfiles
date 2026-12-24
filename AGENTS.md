# nixfiles — Agent Guidelines

This repository is a Nix flake for a single user with two entry points:

- a NixOS host in `hosts/workstation`
- a standalone macOS Home Manager profile in `hosts/macbook`

The repo uses `flake-parts` plus `import-tree`, so `.nix` files under `modules/` and `hosts/` are discovered automatically.

## Quick Start

User-facing setup, layout, and update docs live in `README.md`; clone,
symlink, and first-apply steps are described there. Day-to-day commands are
summarized under Apply Commands below.

To add a module, create a file under `modules/`, export it as `config.flake.modules.homeManager.<name>` or `config.flake.modules.nixos.<name>`, and wire it into `hosts/macbook/default.nix` or `hosts/workstation/default.nix`. If the concern spans both scopes, keep both outputs in the same file.

## Layout

- `inputs.agents` supplies the user-global `AGENTS.md` contract and portable skills, including durable user preferences. `assets/.agents/` is the Nix-owned source for machine-specific overlays: `antislop` additions, `disk-space-cleanup`, `memory-curation`, `performance-optimization`, `secret-cli`, `upstream-issue`, and memory. Home Manager combines both trees into the deployed `~/.agents` directory.
- `inputs.emilint` owns the executable Oxlint and ast-grep rule sources and fixtures that the agents module overlays into `antislop/`; the Effect profile ships as `antislop/EFFECT.md` with its rules under `antislop/effect/`. `modules/coding.nix` installs the matching `oxlint` and `ast-grep` CLIs globally.
- `modules/agents.nix` combines the pinned portable skill catalog (which now ships `jj-linearize`, `verification-skill`, and the other shared skills) with the machine overlay and emilint lint rule sources; it does not rewrite or remove upstream skills, and folds the Effect profile into `antislop`. The pinned `agents`/`emilint` trees keep their own copies, so a pin refresh does not resurrect overlay entries.
- Agent deployment source is the pinned `agents` input (global contract, durable preferences + portable skills) with only the `assets/.agents/` machine-specific overlay on top, plus `assets/.cursor/` rules. Home Manager deploys to `~/.agents`, `~/.codex/AGENTS.md`, `~/.claude/CLAUDE.md`, `~/.config/opencode/AGENTS.md`, `~/.copilot/instructions/`, and `~/.cursor/rules`. Do not manually copy into `$HOME`; run `nixapply` to apply. `initagent` copies the deployed global `AGENTS.md`, not the clone.
- `assets/executor/` configures the local [Executor](https://executor.sh) integration layer. Agents connect only to Executor over MCP; Executor itself hosts the GitHub Copilot, Context7, and Chrome DevTools integrations. `assets/executor/setup.ts` seeds these integrations idempotently after `nixbootstrap` and when activation inputs change.
- DSH web profile config belongs to `~/dev/dshfiles/profiles/web/`;
  `modules/dsh.nix` seeds its manifest, Cordis patch, workspace policy, and
  non-secret AI-account metadata. Credentials, provider auth, lockfiles,
  sessions, and other runtime state stay local. Keep plugin declarations out of
  `assets/dsh/`, which holds Nix-specific launcher and sync machinery.
- Local dev CLIs (a TypeScript entry in a checkout, such as `mao`) are exposed with `devClis.<name>` from `modules/dev-clis.nix`, wired in the host; never a global package-manager install or link. See `docs/dev-clis.md`.
- `~/.references/` contains globally-shared cloned reference repositories used for comparison and pattern mining. Per-project `.references/` is used only as an escape hatch.

Global Codex instruction discovery uses CODEX_HOME/AGENTS.md (normally
~/.codex/AGENTS.md), while user skills use ~/.agents/skills. The agents Home
Manager module deploys both from the same machine-agnostic source tree; do not
point other projects at the clone's absolute path.

## Critical binary-first build policy

- **Very important: always try to download a compatible prebuilt binary or use a trusted binary cache before compiling from source.** This applies to Nix packages, CLI tools, and their dependencies. Check official release archives, upstream caches, and the repository's existing package pattern first. Source builds are the last resort: use them only when no compatible artifact exists or the user explicitly asks for a source build. Never start a large compilation silently; report the missing artifact or cache when it blocks the task because builds are slow and consume substantial disk space for little routine-tooling benefit.

## Reference Repos

- Reference repos are cloned to `~/.references/<name>` by default (shared globally). Use `add-reference-repository` to clone one and `read-reference-repository` to inspect it.
- To keep a clone local to a project (escape hatch), explicitly ask to "add locally" — it goes into `<project>/.references/<name>`.
- Each project tracks its references in `reference-repos.md` at the project root.
- Read the clone's `AGENTS.md` before inspecting implementation details.
- Keep reference repos read-only unless the user asks to update them.

## Nix Conventions

- Never use `with` expressions. Always prefer explicit attribute references (for example: `pkgs.spotify`, `pkgs.git`, or `pkgs."name-with-hyphen"`) or fully-qualified attribute paths. This rule applies everywhere in modules, package lists, and functions — not just to `pkgs`.
- Keep NixOS and Home Manager concerns split when the repo already has separate modules.
- Use thin host/profile files that only wire modules together.

## Scripts and activation

- Write new scripts in TypeScript, not Python or long shell. Activation
  scripts run with `${pkgs.nodejs_24}/bin/node` (native type stripping, use
  `.mts`, Node built-ins only); maintenance scripts under `scripts/` run with
  `bun`. Tests sit beside the script (`*.test.mts` → `node --test`,
  `*.test.ts` → `bun test`) and get a line in `scripts/check.sh`.
- Shell stays for thin launchers, `exec` wrappers, completions, and
  command-orchestration (`check.sh`, `update-all.sh`).
- Activation snippets source `lib/activation.nix` instead of hand-rolling
  timeouts and logging: `nixfiles_step <scope> <step> <limit> <cmd...>` for
  any step that can hang, `nixfiles_launch_agent_install <label> <plist>` for
  hand-managed LaunchAgents. Prefer `launchd.agents.*` when the app does not
  need the manual bootstrap.
- Reuse a helper only when the logic is non-trivial and identical; a one-line
  constant or `read_secret` wrapper duplicated per module is fine.
- Remove a tool completely when dropping it: module, package, assets, host
  wiring, `.secret.json` aliases, `scripts/update-pins.json`, `check.sh`
  contracts, and docs.

## Data and type boundaries

- Decode external data once at the boundary; internal APIs use named validated
  types.
- Avoid chained assertions, broad object or unknown contracts, and raw
  response JSON assertions.
- Do not spread database rows or caller-controlled transport data into output
  objects; enumerate the fields that cross the boundary.
- Keep generated schemas, clients, and migrations as the source of truth.

## Apply Commands

Stable flake pointer: `~/.config/nixfiles` → clone (`NH_FLAKE`). Create with `nixfiles-here` from the clone root.

- `nixfiles-home-switch` (alias: `nixapply`) runs `nh home switch -c <profile> -b hm-backup` with the profile the active generation was built as (`macbook`, `cachyos`).
- The next switch on `cachyos-x8664-alex` or `m1-perso` brings along the shared ssh connections (`modules/ssh.nix`; live on the MacBook since 2026-12-24): switch one host at a time with no landing running there, note the current generation first (`readlink -f ~/.local/state/nix/profiles/home-manager`), then try `ssh` to the other host. Way back: run `activate` in that noted generation; for one command, `SSH_SHARE=off ssh …`.
- `nixfiles-home-switch -u` (alias: `nixupdate`)
  On the Mac, first read the comment above `version` in `packages/jujutsu/default.nix`: a newer jj needs the archived views of `~/dev/maocode` put back first. This command can raise the nixpkgs jj inside `lightjj` and `jjw` without touching that file.
- `nixfiles-bootstrap` (alias: `nixbootstrap`) installs optional external tools and seeds Executor/Skepsis.
- `nixfiles-check` (alias: `nixcheck`) runs formatting, dead-code, whitespace, and flake checks from a checkout root.
- `nixfiles-doctor` (alias: `nixdoctor`) reports disk pressure, stale `*.app-as-home*` artifacts, SQLite `-wal`/`-shm` directories, duplicate app bundle ids, and the Nix version; it never changes anything.
- `nixfiles-reclaim` runs the weekly macOS disk reclamation now: it prunes Home Manager generations older than 14 days except the current one, then runs `nix-collect-garbage --delete-older-than 14d`. The launchd job is `org.nix-community.home.nixfiles-reclaim`; logs go to `~/.local/state/nixfiles/reclaim.log`.
- `sudo nixos-rebuild switch --flake "$NH_FLAKE#workstation"` (alias: `nixos-switch` on NixOS)

## Product and UI

- Before adding code for an unlikely or hypothetical race or security problem, explain in simple words what could go wrong, how likely it is, and how much extra code it needs. Wait for the user's OK before adding it. Do not add guards for problems that cannot happen in practice.
- Remove taglines, helper text, and secondary labels. If the screen needs them to make sense, fix the layout instead.
- Use existing components, sizes, variants, interaction patterns, and design tokens first.
- Say whether a UI change affects page layout or a component's internal styling.

## Notes for Agents

- Global-scope secret aliases (the `secret` CLI's global config) live in the git-synced file `assets/secret/global.json`; Home Manager symlinks `~/.config/secret/config.json` to it through the `~/.config/nixfiles` stable pointer, so `secret set --global` edits land in the working copy and jj snapshots them — push so other machines see new aliases. Machine-specific overrides belong in `.secret.local.json`.
- Keep cross-user portable guidance, durable user preferences, and portable skills in the `agents` repository. Store machine-specific overlays such as local skills and memory in `assets/.agents`; keep project-specific skills in their project repositories. Run `nixapply` to deploy the Nix-owned guidance.
- Agent-made `jj` revisions carry a session deeplink and a short summary of the initial prompt in the description body (after the first line), prefixed with `prompt_summary:`; keep the first line a lowercase concise title. Use the harness active at request time, not a fixed one: Codex desktop links `codex://threads/<thread-id>` via `$CODEX_THREAD_ID`; T3 Code/OpenCode and other harnesses use their own session id/link from their session store. Summarize the prompt in 1-2 lines after `prompt_summary:`; the deeplink preserves full context.

  ```text
  add ssh multiplexer module

  Session: codex://threads/<thread-id>
  prompt_summary: user wants an ssh multiplexer module shared by both hosts
  ```
- `ast-outline` (installed via `nixbootstrap`) is the primary structural
  code-exploration tool; Agent `grep`/`glob` handle lexical search and path
  discovery (fff-backed in DSH web). The canonical snippet lives in the
  `agents` repository `AGENTS.md` inside `<!-- ast-outline:start -->` markers;
  a Cursor rule is at `assets/.cursor/rules/ast-outline.mdc`.
- `jje <base>` is a shell function (defined in `modules/shell.nix`) that duplicates a commit range (`<base>::@`) then squashes the original — preserves evolution history while producing a single clean commit. Shell reload after applying.
- Relative git worktrees (`extensions.relativeWorktrees`, which every colocated `jj workspace add` sets) make Nix refuse the repository when Nix links libgit2 < 1.9.4; libgit2 1.9.4+ supports the extension, and Nix 2.34.9 links 1.9.7. Upgrade Nix rather than repairing. Until a machine is upgraded, `nixfiles-absolute-worktrees` prunes dead admin entries, rewrites links to absolute paths and clears the extension; `nh` runs it on `NH_FLAKE` and on the current folder when that repository has a `flake.nix` (before this rule it rewrote the links of any repository it was started from, so on a machine still on an older generation start `nixapply` from a folder outside other repositories), `nixfiles-check` runs it on its target, and `~/.config/direnv/lib/zz-nixfiles-worktrees.sh` wraps nix-direnv's `use_flake` so direnv repairs the flake it is about to evaluate.
- To unify recent parallel work, rebase each branch and its descendants with `jj rebase -b <branch-head> -o <destination>`, stacking branches oldest to newest and using the previous tip as the next destination. Resolve conflicts from the oldest commit upward, inspect the resulting history and workspace heads, then leave the default workspace working copy above the unified tip. Check `jj workspace list` first and preserve work owned by other active workspaces.
- Karabiner-Elements is copied as the two app bundles only; its `Library/Application Support/org.pqrs` payload and privileged-daemon/system-extension approval remain manual after switching away from the legacy bundle.
- Optional workspace test configs `.cursor/mcp.json` and `.vscode/mcp.json` now also route through the local Executor instance (`executor mcp`) instead of repo-local MCP servers.
- When adding new reusable repository conventions, document them here so future agents can find them quickly.
- Custom packages live in `packages/<name>/default.nix`, use `finalAttrs`, and are exposed through `perSystem.packages` with `pkgs.callPackage` so `nix-update` can locate them. Prefer an official prebuilt release archive or upstream binary cache over compiling a Rust/Go workspace. When a trustworthy compatible binary exists, pin its source or cache in the flake, expose it through `perSystem.packages`, and verify platform coverage, source provenance, and cache trust before applying. Use source builds only when no compatible prebuilt artifact exists.
- For standalone Home Manager, a flake's `nixConfig` cannot override restricted daemon settings for an untrusted client. Add each configured binary cache and its public key to `/etc/nix/nix.conf`, and include the login user in `trusted-users`, before applying a cache-backed package.
- `scripts/update-pins.json` is the source of truth for routine package/input updates; run it through `nix run .#update-pins`. Keep coupled lockfile or multi-platform hash updates explicitly manual and document them in `docs/UPDATE_COMMANDS.md`.
- `llm-agents.nix` intentionally does not follow this flake's `nixpkgs`: its pinned package set is what makes the Numtide binary cache usable. Do not add that `follows` edge back without checking the cache impact.
- The pi coding agent is Nix-managed by `modules/pi.nix` with sources under `assets/pi/`: the `pi` binary comes from `inputs.llm-agents`; package extensions are built from the vendored `assets/pi/npm/package-lock.json` via `buildNpmPackage` and **seeded** (copied, writable) into `~/.pi/agent/npm` only when a stamp file shows the pinned tree changed — day-to-day `pi install` tweaks survive nixapply; bumping pins in `piSettings.packages` (+ lockfile + `npmDepsHash`) reseeds. Local extensions are vendored in `assets/pi/extensions` (project-specific skills stay out of the global nix setup). To promote a pi tweak, vendor the new lockfile/pins into `assets/pi/npm`. `settings.json` is also reseeded on pin changes only (pi mutates it freely at runtime). Never `pnpm add -g @earendil-works/pi-coding-agent` or hand-edit `~/.pi/agent` expecting it to persist across pin bumps — change the nixfiles and run `nixapply`. `qmd`, the pi-memory search backend, is pinned as a flake input and installed by `modules/coding.nix`.
- New terminals open the bare zsh of `modules/shell-bare.nix`; `nice` typed alone replaces it with the full setup (starship, atuin, direnv and mise hooks), which stays whole in `shell.nix` and `shell-interactive.nix`. `nixfiles.bareShell.enable` in the host turns the bare shell on. A shared function goes in `nixfiles.zshFunctions`, a shared completion in `nixfiles.zshCompletions`; nothing in the bare file may start a program before the first prompt outside a mise or direnv project.
- In the interactive shell, `pn`, `ppnm`, and `pnp` are aliases for `pnpm`. `nodejs_24` and `pnpm` are installed for Nix builds and development use; `pnpm` is the official standalone release from `packages/pnpm` (not nixpkgs), pinned to the version the projects' `packageManager` field asks for. `nub` (prebuilt GitHub release archive) is on `home.packages` via the coding module.
- `programs.mise` is enabled in `modules/shell.nix`; its bash/zsh hooks are generated at Nix build time by `modules/shell-interactive.nix`. Entering a repo with `mise.toml` puts that project's `.mise/bin` on PATH (e.g. welii `dev`). Do **not** also install mise with `nix profile add nixpkgs#mise` — it conflicts on `bin/mise` during activation and can leave a broken profile. `removeStandaloneMise` strips leftovers before `installPackages`.
- Flake location is path-agnostic: `NH_FLAKE` = `~/.config/nixfiles` (symlink to the clone). Do not hardcode machine-specific clone paths. Use `nixfiles-here` after cloning.
- `cli-tools` lists the curated Nix CLI cockpit (`--term` color map, `--web` HTML). Overview lives under `assets/cli-tools/`; inspired by Vincent-HD/.nixfiles command-line overview.
- **When adding a CLI binary** to `home.packages` (nixpkgs or `packages/`), also update the cockpit: `assets/cli-tools/cli-tools.sh` (`list_term`) and `assets/cli-tools/overview.html` (tool card). Keep the map curated — skip noise; document tools agents/humans should know about.
- Ghostty config is managed by Home Manager (`programs.ghostty` in `modules/terminal.nix`, written to `~/.config/ghostty/config`). Theme is Flexoki Dark. On macOS the official app is used (`package = null`); on Linux the nixpkgs package is installed.
- Custom local Raycast extensions live under `assets/raycast/<name>/` (source of truth). `modules/raycast-local-extensions.nix` seeds them as **writable copies** into `~/RaycastExtensions/<name>` on every activation (node_modules is preserved across reseeds; NOT `~/.config` — Raycast rejects hidden folders as dev-extension sources), so Raycast's `Import Extension` can point at the stable path. After editing an extension, run `nixapply` to reseed, and `pnpm install && pnpm exec ray build` inside `~/RaycastExtensions/<name>` for typecheck/build validation.

## DSH

- `dsh web` is the normal way to start DSH; nothing is patched into the
  installation. `dsh web` (through the zsh `dsh` function), `dsh-web`,
  `dsh-start` and the DeepSeek Harness app all run `assets/dsh/start-dsh`, which
  keeps the Mac awake and supervises `dsh web` on port 3080 with this machine's
  environment (`supervise-web.mjs`).
- dshfiles owns the web profile: its `scripts/profile-sync.ts` reconciles
  `~/.dsh/profiles/web/` from `profiles/web/` in the checkout
  (`dsh.dshfilesCheckout`, exported as `DSHFILES_DIR`; `start-dsh` defaults it).
  The supervisor runs it before every start and restart and starts DSH with the
  previous profile if it fails; `dshx checkout sync` runs it when the seed
  changed. Seed and plugin changes therefore need a DSH restart, not `nixapply`.
  The `dshWebProfile` activation only calls the same script and warns on
  failure; nixfiles carries no copy of the reconciler. `nixapply` is for Nix
  changes: the supervisor, `start-dsh`, shell functions, packages.
- Migration: one `nixapply` after this change installs the syncing supervisor
  and `start-dsh`; restart DSH once, then Restart is enough. See dshfiles
  `docs/profile-installs.md`.
- Never restart the live instance from here.
- Do not run `nixapply` as part of an agent task without the user asking.
