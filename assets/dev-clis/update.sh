# `<name>-update`: creates or moves the checkout to the tracked revision (a
# dedicated jj workspace nobody edits), reinstalls its dependencies and
# refreshes the zsh completion. Extra settings: repo, track, launcher,
# completion_args (array), completion_dir, build, bundle_build, bundle_stamp,
# bundle_log. `--rev <commit>` moves the checkout to that commit instead of
# the track (the land queue pins landers to the probated build); the next
# plain run returns to the track.

usage() {
  echo "usage: $name-update [--rev <commit>]" >&2
  exit 2
}
target="$track"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --rev)
      [ "$#" -ge 2 ] && [ -n "$2" ] || usage
      target="$2"
      shift 2
      ;;
    *)
      echo "$name-update: unknown argument $1" >&2
      usage
      ;;
  esac
done
if [ "$target" != "$track" ] && [ -z "$track" ]; then
  echo "$name-update: --rev needs a tracked checkout; $name has no track configured" >&2
  exit 1
fi

if [ -n "$track" ]; then
  if [ ! -e "$checkout" ]; then
    if [ -z "$repo" ]; then
      echo "$name-update: $checkout does not exist and no repo is configured to create it from" >&2
      exit 1
    fi
    jj -R "$repo" git fetch
    jj -R "$repo" workspace add --name "$(basename "$checkout")" --revision "$target" "$checkout"
  else
    jj -R "$checkout" workspace update-stale >/dev/null
    jj -R "$checkout" git fetch
    if [ "$(jj -R "$checkout" log --no-graph -r @ -T 'empty')" != true ]; then
      echo "$name-update: $checkout has local changes; it follows $track and is not for editing" >&2
      echo "hint: move them to another workspace (jj -R $checkout log -r @), then run $name-update again" >&2
      exit 1
    fi
    if ! target_id="$(jj -R "$checkout" log --no-graph -r "$target" -T 'commit_id' 2>/dev/null)"; then
      echo "$name-update: $target is not in $checkout after a fetch" >&2
      echo "hint: push it first, or run $name-update without --rev to follow $track" >&2
      exit 1
    fi
    if [ "$(jj -R "$checkout" log --no-graph -r '@-' -T 'commit_id')" != "$target_id" ]; then
      jj -R "$checkout" new "$target"
    fi
  fi
fi

if [ ! -d "$checkout" ]; then
  echo "$name-update: no checkout at $checkout" >&2
  exit 1
fi

resolve_node
node_bin="$(dirname "$node")"
if [ -f "$checkout/pnpm-lock.yaml" ]; then
  (cd "$checkout" && PATH="$node_bin:$PATH" pnpm install --frozen-lockfile)
elif [ -f "$checkout/package-lock.json" ]; then
  (cd "$checkout" && PATH="$node_bin:$PATH" npm ci)
fi
if [ -n "$build" ]; then
  (cd "$checkout" && PATH="$node_bin:$PATH" bash -c "$build")
fi
# A failed bundle build leaves no stamp, so the launcher keeps running the
# source; one warning points at the full log.
if [ -n "$bundle_build" ]; then
  rm -f "$checkout/$bundle_stamp"
  mkdir -p "$(dirname "$bundle_log")"
  if (cd "$checkout" && PATH="$node_bin:$PATH" bash -c "$bundle_build") >"$bundle_log" 2>&1 && [ -s "$checkout/$bundle_stamp" ]; then
    echo "$name: bundle built ($bundle_stamp)"
  else
    rm -f "$checkout/$bundle_stamp"
    echo "$name-update: warning: the bundle build failed, so $name runs from source (log: $bundle_log)" >&2
  fi
fi

if [ "${#completion_args[@]}" -gt 0 ]; then
  mkdir -p "$completion_dir"
  # A private home: a completions run must never touch (or migrate) the real one.
  completion_home="$(mktemp -d)"
  NOTRECODE_HOME="$completion_home" "$launcher" "${completion_args[@]}" >"$completion_dir/_$name.tmp"
  rm -rf "$completion_home"
  mv "$completion_dir/_$name.tmp" "$completion_dir/_$name"
fi

echo "$name now runs $checkout ($(jj -R "$checkout" log --no-graph -r '@-' -T 'commit_id.short() ++ " " ++ description.first_line()' 2>/dev/null || echo "not a jj workspace"))"
