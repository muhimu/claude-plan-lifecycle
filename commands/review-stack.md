---
description: Review every open PR of a stack (or one PR) with /code-review, verify each finding, and print one summary by slice; --comment posts them for /pr-fix.
argument-hint: "[stack or PR number or URL — optional, auto-detects from the current branch or this session's PRs] [/code-review flags, e.g. high --comment]"
---

# Review Stack

Run `/code-review` on each open PR of a stack, verify its findings, and report
them slice by slice. This command reviews only — it never edits, commits or
pushes. With `--comment`, it posts each slice's confirmed and plausible
findings, nits and pre-existing findings left out, on that slice's PR, marked so `/plan-lifecycle:pr-fix <stack>` treats
them as review findings to verify (not your own notes) and fixes each in the
slice that owns it.

Run every command in the session's working directory, with no `cd`: the
reviews and the verifiers start there, so it must be the checkout the
pre-flight below checks.

## Resolving the stack

Resolve the target with the first word of `$ARGUMENTS`; this command never
moves to another checkout with `cd` (see above), but from the main checkout
it may make a detached worktree at the top and enter it (`detach`, in the
pre-flight):

```bash
"${CLAUDE_PLUGIN_ROOT}/bin/resolve-target" target --command review-stack --needs top --detaches -- '<first word>'
```

Options go before the `--`; nothing may follow the first word. With no
target in `$ARGUMENTS`, add one `--candidate OWNER/REPO#N` for each PR this
conversation opened or worked on, in any repo, most recent first. With or
without a target, add `--checkout <path>` for each checkout of another repo
the session used: the script needs it to find the worktrees of a target in
a repo the current directory is not a checkout of. The script prints JSON;
on `stop` or `ask` do what its `message` says, and on `ok` print and follow
its `notes`.

`given` true → the first word was the target and the rest of `$ARGUMENTS`
is `REVIEW_ARGS`; false → all of it is. `REVIEW_ARGS` is passed verbatim to
every review (an effort level, `--max-findings <n>`). `--comment` is taken
out of `REVIEW_ARGS` and sets `POST`: the reviews do not post, Step 3 does.
`--nits` is taken out too and sets `NITS`: nits (findings the verifier gave
the kind `nit`) are then listed and posted like any other finding. Under
`NITS`, add `--include-nits` to `REVIEW_ARGS` if it is not there yet,
because `/code-review` leaves out most nits without it. `--fix`
stops the command: each review would apply its findings to the same
checkout. Tell the user to post with `--comment` and fix with
`/plan-lifecycle:pr-fix` instead.

`repo` is `OWNER/REPO`; `slices` (bottom first, each with `number`,
`state`, `title`, `head`, `base`, `sha`), `stacked`, `stack_num`,
`anchor_pr` and `position`/`size` are `SLICES`, `STACKED`, `STACK_NUM`,
`ANCHOR_PR` and `POSITION/SIZE` below.

- **`STACKED` false** → the PR is its own one-slice stack: `TARGET_PRS` is
  that PR alone, `SIZE = 1`. Wherever `slice <P>/<SIZE> of stack #<S>` or
  `Stack #<S>` appears below, write `PR #<N>` instead.
- **Otherwise** `TARGET_PRS` = every open PR in `SLICES`, bottom first;
  merged slices are skipped. Record each one's position in `SLICES` as
  `P/SIZE`. If none is open, stop. The last PR in `TARGET_PRS` is the
  **top**. A stack with no native number is written `stack of #<bottom>`
  wherever `stack #<S>` appears below.

**Pre-flight:**

- `detach` not null → no checkout here is at the top, and the session is in
  the repo's main checkout. Make a worktree at the top's head, `path` and
  `sha` being `detach`'s. Fetch every sha Step 2 reads, and the base the
  first PR in `TARGET_PRS` merges into, since this checkout may not have them:

  ```bash
  git fetch origin <base of the first PR in TARGET_PRS> <sha of each PR in TARGET_PRS>
  git worktree add --detach <path> <sha>
  ```

  If either fails, stop with its error. Enter the worktree with
  `EnterWorktree` (`path: <path>`); if it refuses,
  `git worktree remove --force <path>` and stop with its error. The checks
  below then run in the new worktree.
- `git status --porcelain` must have no non-`??` lines. A review can pull
  uncommitted changes into its scope, which would put them in all `<K>`
  reviews.
- `git rev-parse HEAD` must equal the top's `sha`. The reviews and the
  verifiers read the code around each diff from this checkout, and only the
  top has every slice's code — a checkout of the default branch has none of
  it. Otherwise stop: "Check out `<top head>` at its PR head first
  (`git switch <top head> && git pull --ff-only`), then run this from that
  checkout."

Print the header: `Stack #<S> — reviewing <K> open PRs: #<a>, #<b>, …` (or
`PR #<N> (not stacked)`).

## Step 1 — Launch one review per slice

In a single message, invoke the `code-review` skill through the `Skill` tool
once per PR in `TARGET_PRS`, with arguments
`REVIEW_ARGS https://github.com/OWNER/REPO/pull/<N>` — flags first: an effort
level placed after the target is not read, and the review silently reuses the
last level instead. Pass the PR URL, not the bare number, so each review
resolves the repository regardless of the working directory.

A review of a PR diffs it against its base branch, which in a stack is the
slice below it — so each review's findings are about that slice's changes. The
code around the diff that a review reads (callers, enclosing functions) comes
from this checkout, the top of the stack, so a finding may rest on a higher
slice's version of that code; Step 2 checks each one against the slice's own
code. Do not review the code yourself and do not launch a second review of a
PR whose review is still running.

Each `Skill` call either returns its review's result at once ("completed
(forked execution). Result: …") or starts the review as a background agent
("launched … running in the background") that reports with a task notification
when it finishes — one run can get both. A review is done when its result is
in, whichever way it came. Do not wait for the others: take each slice
through Step 2 (and Step 3 under `POST`) as soon as its own review is done,
so a slow review holds up only its own slice. If one fails, report it as
failed in its slice's block rather than retrying.

Each result ends with the review's findings as a JSON array — `file`, `line`,
`summary`, `failure_scenario`, most severe first, and `severity` when the
review gave one. Step 2 reads them from there and passes each `severity` to
the verifier with its finding.

## Step 2 — Verify the findings

`/code-review` runs no verification at these levels and takes no context
beyond its target, so it cannot know what the PR body, the ADRs, the PR's
commits and review threads or the slices above already settle. Read the
verifier prompt in the `## Verifier prompt` section of
`${CLAUDE_PLUGIN_ROOT}/commands/verify-findings.md` — the one
`/plan-lifecycle:verify-findings` uses for a single review. For each slice
with findings, launch its verifiers — one `general-purpose` agent per group
of findings, split as that file's `## Verify` says — as soon as its review is
done (reviews that finish together go in one message), with that prompt
filled in from its **Stacked PR** row (the
**PR** row when `SIZE = 1`): `<sha>` is the slice's head, `<top sha>` the
top's, `<base sha>` the head of the open slice below it in `TARGET_PRS` (for
the first one, `git merge-base <sha> origin/<its base>`), `<TRUNK>` that
first one's `<base sha>` for every slice, and the findings are the review's
JSON array. Every sha is in this checkout (a worktree the
pre-flight made got them from its fetch). Fetch the first one's base once,
`git fetch origin <its base>`, before resolving its `<base sha>`, since a
stale `origin/<its base>` gives a wrong `<TRUNK>`.

Findings of a group that is **unverified** by that file's `## Verify` rule
are listed in their slice's block, and Step 3 does not post them. Step 4 runs
once every slice is through Steps 2 and 3.

## Step 3 — Post the findings (`POST` only)

Posting here, not in the reviews, is what lets every comment carry the marker
`<!-- plan-lifecycle:review-stack -->` that `/pr-fix` keys on. Post only
CONFIRMED and PLAUSIBLE findings, and nits only under `NITS` — REJECTED and
unverified ones stay in the summary. Findings of kind `pre-existing` are
never posted, and `NITS` does not change that: a bug in code this PR did
not write is not this PR's to fix. The user can ask for the list. For each slice with at least one finding to post, post one review:

- **Where each finding goes.** In `gh pr diff <N>`, a hunk header
  `@@ -a,b +c,d @@` covers lines `c` to `c+d-1` of the new file (no `,d`
  means one line; `,0` covers none).
  - `file:line` inside a hunk → an inline comment in the review.
  - `file` in the diff, line outside every hunk → a file-level comment, posted
    after the review. GitHub rejects a whole review if one of its line
    comments is off the diff, and the review call can't carry file-level
    comments; posted on its own, one is a thread that can be resolved like
    any other.
  - `file` not in the diff → the review body.
- **Comment text.** `**<summary>**`, the failure scenario, then the marker,
  separated by blank lines. A `nit` starts with `nit: ` (which `/pr-fix` reads
  as a Nit). A PLAUSIBLE finding adds `_Plausible, not confirmed:_ <evidence>`
  before the marker.
- **Post the review** with `gh api repos/OWNER/REPO/pulls/<N>/reviews --method POST --input <file>`:

  ```json
  {
    "commit_id": "<the slice's sha>",
    "event": "COMMENT",
    "body": "Automated review (`/review-stack <REVIEW_ARGS>`), slice <P>/<SIZE> of stack #<S>: <n> findings.\n\n<one entry per finding whose file is not in the diff: **`path:line`**, then its comment text without the marker>\n\n<!-- plan-lifecycle:review-stack -->",
    "comments": [
      { "path": "<file>", "line": <line>, "side": "RIGHT", "body": "<comment text>" }
    ]
  }
  ```

- **Post each file-level comment** with `gh api repos/OWNER/REPO/pulls/<N>/comments --method POST -f commit_id=<the slice's sha> -f path=<file> -f subject_type=file -f body=<body>`,
  the body being `` **`path:line`** `` and a blank line, then the comment text.

`commit_id` is the head recorded before the reviews ran. Before posting a
slice, check `gh pr view <N> --json headRefOid` still matches it; if the
branch moved, the review and the diff no longer describe the same code, so do
not post that slice — say so in its block.

Post each slice once. If a post fails, show the error in that slice's block
and carry on with the others.

## Step 4 — Summary

One block per slice, bottom-up:

```
## Slice <P>/<SIZE> — PR #<N> <title>
<base> ← <head>
Posted: <the review's html_url>        (POST only)

| # | Where | Verdict | Finding |
|---|-------|---------|---------|
| 1 | `path/to/file.go:123` | confirmed | <one-line summary> |
| 2 | `path/to/file.go:140` | plausible | <one-line summary> |

Nits: <n> not listed

Pre-existing: <n> not listed

Rejected:
- `path/to/file.go:88` <one-line summary> — <the verifier's reason, e.g. fixed in #M, or the ADR that records it>

Unverified:
- `path/to/file.go:61` <one-line summary> — <its verifier failed | its verifier's answer did not match its findings>
```

The table has the confirmed and plausible findings of kind `bug`. The nits
are one count, since most are dropped unread. The `pre-existing` findings
are one count too. The built-in `/code-review` already leaves most of them
out. Under `NITS` the nits are
table rows too (`plausible, nit`) and the `Nits:` line goes. The
pre-existing findings stay one count. `No findings.` for
a clean slice; leave out the table, `Nits:`, `Pre-existing:`, `Rejected:` and `Unverified:`
when empty. Keep
each review's own ranking (most severe first) and its one-line summaries; the
full failure scenarios and evidence stay in the results, so do not repeat them
unless the user asks.

End with one line: `Stack #<S>: <X> findings across <K> PRs (#<a>: <n>, #<b>: <m>, …), <R> rejected by verification`,
counting the confirmed and plausible findings of kind `bug` in `<X>`; when
there are pre-existing findings add `, <E> pre-existing`; when there are
nits add `, <N> nits` and, unless `NITS` is set, a line: "Ask
for the nits to see them; `--nits` lists and posts them." When any are
unverified add `, <U> unverified`.

With `POST`, add: "Each comment carries the review-stack marker, so
`/plan-lifecycle:pr-fix <S>` verifies each finding like a reviewer's comment
rather than treating it as your own note."

When `REVIEW_ARGS` set an effort level or `--max-findings`, add: "`/code-review`
keeps <those settings> for later runs too; type another level, or
`--max-findings default`, to change them."

## Cleanup

If the pre-flight made a worktree, leave it once the summary is printed, and
also when the command stops after entering it: `ExitWorktree` (`keep`:
`ExitWorktree` does not remove a worktree entered by path), then
`git worktree remove --force <path>` from the checkout it returns to.
