---
name: upstream-issue
description: File (or decline to file) a bug report against a dependency's upstream repository — find where it lives now, search issues and PRs for duplicates, prove it with a minimal standalone repro on the newest and the pinned version, rule out our own patches and wrappers, and write an issue that discloses AI authorship and carries nothing about our setup. Use when a bug looks like it belongs to a library, CLI or runtime we depend on, or the owner says "file it upstream".
---

# Filing an upstream issue

No repro, no issue. Most bugs that look upstream are ours, already fixed, or already reported; the steps below
find that out before anyone outside reads a word. Stop at the first step that settles it and report why.

## 1. Find where the project lives now

1. Start from the package's `repository` field, then open the repo: an archived or moved repo refuses issues
   (`gh issue create` fails with a permissions error). Read its README and pinned issues for the new home: a
   package can be folded into a monorepo (for example `@effect/ui` now ships inside `effect` as `effect/ui`, and
   the archived repo's pinned issue points at `Effect-TS/effect`).
2. Read the repo's issue templates (`.github/ISSUE_TEMPLATE/`) and contributing guide. Their headings and required
   fields win over the shape in step 6.

## 2. Search for duplicates and fixes

1. Search open and closed issues and PRs (`gh search issues`, `gh search prs`, `gh pr list --search`) by the
   symptom, the error text, and the function or file at fault.
2. A matching open issue: comment there instead of filing, with the disclosure (step 5), the repro, and anything new
   (versions, a narrower cause). A matching open PR: comment on it that it fixes the repro, or link it from the
   comment.
3. Read the changelog and the commits touching the faulty code since our pinned version.

## 3. Rule out our own code

1. List every patch, wrapper, plugin, config override and vendored copy between our code and the library
   (`patches/`, `pnpm.patchedDependencies`, `patch-package`, forks, monkey-patches).
2. Reduce inside the real app first: remove each patch and workaround in turn and find which mount, call path or
   option triggers it. Trace the real stack (a breakpoint or a hook that records `new Error().stack`) and note the
   entry point the app actually goes through (lazy loading, a provider, a worker, a bundler step).
3. If the cause is ours, fix it there and stop: no issue.

## 4. Minimal standalone repro

1. Build it in the project's ignored scratch folder (`.tmp/<topic>/<YYYY-MM-DD>/`), outside the app: a fresh
   package with only the library, the fewest files, and a script or test that prints pass or fail.
2. Reproduce the real path from step 3. A repro that skips it (a direct render where the app loads lazily, a
   provided layer where the app provides none) can pass while the app fails: compare its stack with the app's
   before concluding.
3. Run it on our pinned version and on the newest release, plus the default branch when a prerelease or a
   pkg.pr.new/nightly build exists.
4. Read the verdict:
   1. Fails on newest: file (or comment on the duplicate).
   2. Fails on pinned, passes on newest: no issue. Find the fixing commit; upgrade, or backport it into our patch
      with a comment naming the release that fixed it, and record it (step 7).
   3. Passes everywhere, app still fails: the repro is wrong or the cause is ours; back to step 3. Never file it.
5. Keep the repro and each run's output next to it; the report cites them.

## 5. Privacy and disclosure

1. Nothing about us: no product, company, repo, package, branch, path, host, user name, email, internal ticket,
   log line or screenshot of our app. Rename everything to neutral names (`Confirm`, `shared.js`). Paste only
   output from the standalone repro.
2. Open with one line saying an AI agent wrote it, naming the model, on behalf of a user, and that the repro was
   run: `> This issue was written by <model> (an AI agent) on behalf of a user of <library>. The repro below was
   run on <versions>.`
3. Before posting, reread the body for anything step 5.1 forbids, and show the owner the final text when the
   project requires approval for outward-facing posts.

## 6. Shape

Use the repo's template headings when it has one; otherwise:

1. **Title**: the symptom and the trigger, in the library's terms ("`bun build`: `export *` from an external
   module emits an undeclared namespace").
2. **Disclosure** line (step 5.2).
3. **Version**: library versions tried (pinned, newest, default-branch commit), runtime, OS, browser.
4. **Steps**: the repro inline (files plus commands), runnable as pasted.
5. **Expected** and **Actual**: the exact output, error and stack.
6. **Cause**: what goes wrong, with permalinks to the lines at a commit (`blob/<sha>/path#L10-L20`).
7. **Suggested fix**: the smallest change, or "unknown" when it is.
8. **Repro link** or attachment when it does not fit inline.

## 7. Record it

1. In the project's `plans/upstream-issues.md` (when it has one), add or update the row: library and version, bug,
   local handling (patch, workaround, regression test), status with the issue or PR URL and date, or "fixed in
   <version>, backported in <patch>; drop on upgrade".
2. When the fix lands upstream, upgrade, delete the patch or workaround, and drop the row.
3. Report back with the URL, or with the reason nothing was filed (no repro, duplicate, already fixed, ours).
