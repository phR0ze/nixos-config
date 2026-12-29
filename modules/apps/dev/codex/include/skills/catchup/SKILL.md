---
name: catchup
description: Get the user back into flow on an old thread with minimal cognitive load. Syncs the branch with the latest upstream, then gives a short refresh of the current changes and the next thing to work on. Use when the user invokes `$catchup` or types "/catchup" or asks to be caught up on where they left off.
---

# Catchup

The user is returning to work they've lost the thread on. Sync first, then hand back a refresh they
can absorb in a few seconds. Do the work quietly; the only output is the final refresh.

## 1. Sync

Run only in the Git repository containing the current working directory; leave any other repos
in the workspace alone.

1. Note the current branch, its upstream, and whether the tree is dirty (`git status -sb`).
2. If there's no remote, skip to step 2 and say "no remote" in the sync line.
3. `git fetch --prune`.
4. Find the base branch: `git symbolic-ref --short refs/remotes/origin/HEAD`, falling back to
   `origin/main` then `origin/master`.
5. Bring the branch up to date, always with `--autostash` so uncommitted work is kept:
   - **On the base branch**: `git pull --rebase --autostash`.
   - **On a feature branch**: if it tracks its own remote branch, `git pull --rebase --autostash`
     first; then `git rebase --autostash <base>`.
6. On a rebase conflict, resolve it only if the right resolution is obvious from both sides (e.g.
   independent edits to adjacent lines). Otherwise `git rebase --abort`, leave the branch as it was,
   and report the conflicting files.

Never push, force-push, commit, reset, or drop a stash. If the rebase rewrote commits that were
already pushed, say a force-push is needed; don't do it.

## 2. Gather context

Read only what's needed to answer "what was I doing and what's next":

- Earlier messages in this thread, if any: the user's last request, what was finished, and what
  was left open or deferred. This is the strongest signal; prefer it over inferring from code.
- Commits on the branch not in base (`git log --oneline <base>..HEAD`) and the diff summary
  (`git diff --stat <base>...HEAD`).
- Uncommitted and untracked changes (`git status -s`, `git diff --stat`, `git diff --cached --stat`).
- Skim actual diff hunks only where the stat and commit subjects don't make the intent clear.
- TODO/FIXME lines added in the branch diff, failing or skipped steps mentioned in the thread, and
  any linked PR's state and review comments, if available.

## 3. Refresh

Output only this, no headers, no preamble, no recap of the steps taken:

```
**Synced**: <one line: branch, "rebased onto origin/main (+N upstream)" / "already current" / "conflict in a, b - aborted", plus "force-push needed" or "stash restored" when true>

**Where you are**: <1-3 short bullets on what the current changes do, in terms of behavior/intent, not file lists. If there are no changes, say "clean, nothing in progress".>

**Next**: <one concrete action, the single most useful thing to do now, with a brief why>
```

- Keep the whole response under ~12 lines.
- Pick one next step, not a list of options. If it's truly blocked on a decision only the user can
  make, state that decision as the next step.
- Name a file as `path:line` only if it's exactly where the next step starts.
- Call out risk only when it's real: an aborted rebase, a needed force-push, a failing check, or
  uncommitted work that looks half-finished.
