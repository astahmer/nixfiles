#!/usr/bin/env bash
# Runs `<name>-update` against a scratch jj repository with a git origin.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

fail() {
  echo "test-update: $1" >&2
  exit 1
}

export JJ_CONFIG="$tmp/jj.toml"
printf '[user]\nname = "test"\nemail = "test@example.invalid"\n' >"$JJ_CONFIG"

git init --quiet --bare "$tmp/origin.git"
jj git clone --quiet "$tmp/origin.git" "$tmp/work" 2>/dev/null
jj -R "$tmp/work" describe --quiet -m first
jj -R "$tmp/work" new --quiet -m second
jj -R "$tmp/work" bookmark set --quiet main -r @
jj -R "$tmp/work" git push --quiet -b main 2>/dev/null
first="$(jj -R "$tmp/work" log --no-graph -r 'main-' -T 'commit_id')"
second="$(jj -R "$tmp/work" log --no-graph -r main -T 'commit_id')"

update="$tmp/demo-update"
{
  echo '#!/usr/bin/env bash'
  echo 'set -euo pipefail'
  echo "name=demo default_checkout='$tmp/checkout' checkout_env=DEMO_CHECKOUT"
  echo "fallback_node=/bin/true fallback_node_major=24"
  echo "repo='$tmp/work' track=main@origin launcher=/bin/true completion_args=() completion_dir='$tmp/completions'"
  echo "build='' bundle_build='' bundle_stamp='' bundle_log='$tmp/bundle.log'"
  cat "$here/common.sh" "$here/update.sh"
} >"$update"
chmod +x "$update"

at() { jj -R "$tmp/checkout" log --no-graph -r '@-' -T 'commit_id'; }

"$update" >/dev/null 2>&1 || fail "plain update failed"
[ "$(at)" = "$second" ] || fail "plain update: checkout is not on main@origin"

"$update" --rev "$first" >/dev/null 2>&1 || fail "--rev update failed"
[ "$(at)" = "$first" ] || fail "--rev: checkout is not on $first"

"$update" >/dev/null 2>&1 || fail "update back to the track failed"
[ "$(at)" = "$second" ] || fail "plain update after --rev: checkout is not back on main@origin"

if out="$("$update" --rev abababababababababababababababababababab 2>&1)"; then fail "unknown --rev succeeded"; fi
[[ "$out" == *"abababababababababababababababababababab is not in"* ]] || fail "unknown --rev message: $out"
[ "$(at)" = "$second" ] || fail "unknown --rev moved the checkout"

if out="$("$update" --rev 2>&1)"; then fail "--rev without a value succeeded"; fi
[[ "$out" == *"usage: demo-update [--rev <commit>]"* ]] || fail "missing value message: $out"

if out="$("$update" --bogus 2>&1)"; then fail "unknown argument succeeded"; fi
[[ "$out" == *"unknown argument --bogus"* ]] || fail "unknown argument message: $out"

echo "test-update: ok"
