set -euo pipefail

# Nix's libgit2 refuses to open a repository with extensions.relativeworktrees,
# and every colocated `jj workspace add` turns it on. Absolute worktree paths
# need no extension, so rewrite them before Nix reads the repository.
repos=("$@")
if [ "${#repos[@]}" -eq 0 ]; then
  if [ -n "${NH_FLAKE:-}" ]; then
    repos+=("$NH_FLAKE")
  fi
  # The current folder counts only when its repository is a flake. Any other
  # repository keeps its worktree links: Nix is not about to read it, and other
  # programs may be working in those worktrees.
  here="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -n "$here" ]; then
    if [ -f "$here/flake.nix" ]; then
      repos+=("$here")
    elif [ "$(git config --get extensions.relativeworktrees || true)" = true ]; then
      echo "nixfiles-absolute-worktrees: left the worktrees of $here alone (no flake.nix there)" >&2
    fi
  fi
fi

for repo in "${repos[@]}"; do
  common_dir="$(git -C "$repo" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || continue
  if [ "$(git --git-dir="$common_dir" config --get extensions.relativeworktrees || true)" != true ]; then
    continue
  fi
  # A deleted workspace leaves an admin entry whose gitdir no longer exists;
  # repair aborts on that mismatch, so drop the dead entries first.
  git -C "$repo" worktree prune
  git -C "$repo" worktree repair --no-relative-paths
  git -C "$repo" config --unset extensions.relativeWorktrees
  echo "nixfiles-absolute-worktrees: rewrote worktrees in $common_dir with absolute paths so Nix can read it"
done
