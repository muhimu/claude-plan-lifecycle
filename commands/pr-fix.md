---
description: Address PR review feedback — fetch comments, plan fixes, implement, push, reply in bot and your own review threads, remove the fixed entries from the PR body's Follow-ups, then summarize with replies to other reviewers drafted for your approval. Accepts a PR number or a GitHub stack number or URL; on a stacked PR it fixes each comment in the slice that owns the code and restacks the branches above.
argument-hint: "[PR or stack number or URL — optional, auto-detects from the current branch or this session's PRs] [free-text guidance for the fixes]"
---

# PR Fix

Address review feedback on a pull request, or on every open PR of a stack.
You handle code changes, pushing commits, replies in the threads of bot
reviewers and of the user's own comments, and keeping the description of the
user's own PR true to the code. A reply to anyone else is a draft
the user approves before it is posted; thread resolution stays with the user.

## Resolving the target

Resolve the target with the first word of `$ARGUMENTS` (never create a PR):

```bash
"${CLAUDE_PLUGIN_ROOT}/bin/resolve-target" target --command pr-fix --needs head --pushes --moves -- '<first word>'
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
is `GUIDANCE`; false → all of it is. `GUIDANCE` is the user's pre-brief,
e.g. "skip the getattr nit; fix the absorb() indexing with a positional
map". It is applied in Step 2. Under `/plan-lifecycle:pr-fix-loop`,
`GUIDANCE` is only the text before ` — run autonomously:`; what follows are
the loop's rules for the whole run, not pre-rulings.

`repo` is `OWNER/REPO`; `slices` (bottom first, each with `number`,
`state`, `title`, `head`, `base`, `sha`), `stacked`, `stack_num`,
`anchor_pr` and `position`/`size` are `SLICES`, `STACKED`, `STACK_NUM`,
`ANCHOR_PR` and `POSITION/SIZE` below.

- **The number was a stack** (`anchor_pr` is null) → **stack mode over the whole stack**:
  `TARGET_PRS` = every open PR in `SLICES`, bottom first.
- **`STACKED` false** → **single mode**. `TARGET_PRS = [ANCHOR_PR]`. Fixes
  are committed to the checked-out branch, so it must be the PR's head and
  `git status --porcelain` must have no non-`??` lines; otherwise stop:
  "Single mode needs a clean checkout of `<head>`." Then
  `git pull --ff-only`, so the fixes land on the PR's current head.
- **Otherwise** → **stack mode over one PR**. `TARGET_PRS = [ANCHOR_PR]`;
  `SLICES` and `POSITION/SIZE` are needed to attribute comments to the slice
  that introduced the code, and to know whether a restack is due.

Print the header: `PR #<N>` or `PR #<N> (stack #<S>, slice <POSITION>/<SIZE>)`
or `Stack #<S> (<K> open PRs)`; a stack with no native number is written as
the JSON's `label` says (`stack of #<bottom>`).

**Stack-mode pre-flight** (both variants — the command may check out other
slice branches): `git status --porcelain` must have no non-`??` lines (the
`?? local` symlink line is expected), the current branch must be one of the
`head`s in `SLICES` — not another stack's or the default branch — and this
must be a worktree, not the main checkout
(`git rev-parse --git-dir` ends in `.git/worktrees/<name>`) — `/restack`,
which Step 4b hands off to after a push, refuses the main checkout, so
checking only then would leave the stack half-updated. Otherwise stop:
"Stack mode needs a clean worktree on a stack branch." Then
`git fetch origin`, so the `origin/<branch>` refs that blame, the tip check
and the checkouts read are current.

## Step 1 — Fetch review state

For each PR in `TARGET_PRS` (in stack mode, also read `body` of every other
open PR in `SLICES`, for its `## Follow-ups`):

```bash
# Inline comments (anchored to specific lines)
gh api "repos/OWNER/REPO/pulls/<PR>/comments" --paginate > <scratchpad>/pr-fix-inline-<PR>.json

# Top-level reviews and issue comments (automated reviewers often post their
# summary as a plain comment, not a review)
gh pr view <PR> --json reviews,comments,headRefName,baseRefName,headRefOid,body

# Thread state — resolved and outdated threads are skipped, not re-litigated
gh api graphql --paginate -F o=OWNER -F r=REPO -F n=<PR> -f query='query($o:String!,$r:String!,$n:Int!,$endCursor:String){repository(owner:$o,name:$r){pullRequest(number:$n){reviewThreads(first:100,after:$endCursor){pageInfo{hasNextPage endCursor} nodes{isResolved isOutdated comments(first:1){nodes{databaseId}}}}}}}'

# Current diff for context
gh pr diff <PR>
```

Read everything. Drop inline comments whose thread `isResolved` is true.
Mark `isOutdated` threads as candidates for the **Stale** bucket (confirm
against the current code before skipping — outdated only means the line
moved).

**Do not drop the user's own comments.** Self-review notes left inline
("this re-implements X", "extract this block") are work items — bucket them
as **Self-note** (treated like Actionable; once fixed, Step 4c replies with the commit). Only skip the
user's *replies* inside threads started by someone else.

**Comments containing `<!-- plan-lifecycle:review-stack -->` are not
self-notes**, though they sit under the user's account: `/review-stack
--comment` posted them from an automated review. Treat each like an external
reviewer's comment, with `review-stack` as the reviewer. The marked
review's body holds the findings on files outside the diff; each of those is
a comment too.

**Who gets a reply without asking.** An inline comment's author is a *bot*
when its `user.type` is `Bot` in the inline JSON; a comment with the
`review-stack` marker counts as a bot too. *Own* comments are the user's
(`gh api user --jq .login`). Anyone else is a *human reviewer*. Step 4c
replies in bot and own threads; a reply to a human reviewer waits for the
user's approval (Step 5).

## Step 2 — Classify and plan

**Verify the comments first.** Pick the comments to verify by the rules
`/plan-lifecycle:verify-findings` uses for a PR number (its `## The
findings`), from what Step 1 fetched: the first comment of each open, current
thread, by anyone. In a pr-fix-loop round after the first, take only comments
created after the previous round's push. Leave out a comment `GUIDANCE`
already decides (see **Apply `GUIDANCE` first** below): a guidance pre-ruling
always wins over a verdict. Fetch each PR's head and base so the verifier can
read them without a checkout:
`git fetch origin <baseRefName> pull/<PR>/head`. Then, in a single message,
launch the verifiers for every PR in `TARGET_PRS` that has any — one
`general-purpose` agent per group of its comments, split as that file's
`## Verify` says — with the prompt in the `## Verifier prompt`
section of `${CLAUDE_PLUGIN_ROOT}/commands/verify-findings.md`, filled in
from that PR's **PR** or **Stacked PR** row, with its `(comments)` lines. The
verdicts seed the buckets:

| Verdict | Bucket |
|---|---|
| CONFIRMED / PLAUSIBLE, kind `bug` or `nit` | Actionable — Self-note for the user's own comment; Nit when the kind is `nit`. When the evidence says "listed as a follow-up", the Bucket column also carries `(follow-up: <group>)`, the group from the `## Follow-ups` label in whichever slice's body lists the entry, or `(follow-up)` when it has none |
| CONFIRMED / PLAUSIBLE, kind `pre-existing` | Pre-existing, with a recommended route (see **Pre-existing — recommend a route** below). For the user's own comment: Self-note, with `(pre-existing)` in its row, fixed as usual |
| REJECTED, a slice above fixed it | Stale, `fixed in #<M>` |
| REJECTED, any other reason | Pushback, with the verifier's quoted evidence as the drafted reply. For the user's own comment: Self-note marked `rejected: <evidence>`, no pushback reply — the user decides at approval |
| NOT_A_CLAIM | Classify it as below |

A verdict, and its kind, overrides a reviewer's `**blocking**:` prefix; a `nit:` prefix
still makes the item a Nit, except that kind `pre-existing` wins over it. Comments of a group that is unverified by that
file's `## Verify` rule are classified as below, their rows marked
`unverified`.

Sort each remaining comment into one bucket:

| Bucket | Meaning | Action |
|---|---|---|
| **Actionable** | Clear code change requested | Plan a code edit |
| **Self-note** | The user's own inline note to self (no review-stack marker) | Plan a code edit; Step 4c replies with the commit |
| **Question** | Reviewer asking for clarification, no code change | Draft a reply for the user |
| **Suggestion** | Reviewer's preference — requires judgment | Evaluate, then either Actionable or Pushback |
| **Pre-existing** | A real bug in code this PR did not write (verifier kind `pre-existing`) | Recommend a route: inline, own PR or accept |
| **Nit** | Stylistic, low-stakes | Plan a code edit (cheap to address) |
| **Pushback** | Suggestion is wrong for this codebase | Draft a reply explaining why |
| **Stale** | Comment is on code that's since been changed — in stack mode, also code a higher slice already fixed | Skip, note it |

Severity prefixes from automated reviewers (`**blocking**:`, `nit:`,
`suggestion:`) seed the bucket of a comment the verifier did not judge —
`blocking` is Actionable unless you find it wrong (then Pushback, with the
evidence); `nit` is Nit.

A comment the verifier did not judge (a plain PR comment, a review body,
NOT_A_CLAIM, `unverified`) gets the same care: check what it says against
the code before planning a change, and when it is wrong or asks for
something the codebase does not need, push back with the technical reason
rather than agree. When it reports a bug and the claim holds up, run the
verifier's two `pre-existing` checks yourself before you bucket it: blame
the code it describes with `git blame -w -M -C` at the head, and check that
nothing in the diff reaches it. When both pass, it is a Pre-existing row.

**Pre-existing — recommend a route.** A fix of a bug that this PR did not
write makes the PR larger and starts another review round. So give each
Pre-existing row a recommended route in the Proposed action column, with a
one-line reason. Judge two things: how bad and how likely the failure is,
and how large the fix is. The likelihood is your estimate, so the reason
names what it rests on: the trigger, and who can reach it.

- **inline**: the fix is a few lines in a function that this PR already
  changes. Fix it in this PR like an Actionable row, with a test that fails
  without the fix.
- **own PR**: the failure matters and the fix stands alone. Make no code
  change here. Step 5 gives an issue draft that the user can file as it is.
  When the fix is small and clear, Step 5 also gives a one-line
  `/plan-lifecycle:bug-hunt` prompt.
- **accept**: the failure is unlikely and the fix is large. Make no code
  change. Step 5 drafts the record: one line for a `Known and accepted`
  section of the repo's root `REVIEW.md`, or a note that the reason is
  architectural and needs an ADR. The record never goes in a `CLAUDE.md`,
  because a known bug is something a reviewer must know, not a rule for
  writing code.

The user can change any route at the approval step. This command opens no
issue, creates no branch and edits no `REVIEW.md`.

A comment saying the PR description is wrong or out of date is Actionable;
its action is a body edit (Step 4d), not a code change.

**Stack mode — which slice owns the fix.** Default: the PR the comment sits
on. Move a code change *down* the stack when the commented code was
introduced by a lower slice: `git blame -L <line>,<line> origin/<head> -- <file>`
gives the commit; the owning slice is the one whose range
`<its base>..<its head>` contains it (`git merge-base --is-ancestor`). A fix
never moves *up*. Comments on PRs outside `TARGET_PRS` are not fetched, but a
fix attributed to a lower slice still lands there — that slice's branch gets
checked out for it.

**Stack mode — check the tip.** Before planning a fix, read the commented code
at the tip of the stack (`git show origin/<tip branch>:<file>`). If a higher
slice already fixed it, bucket it **Stale** with `fixed in #<M>`, `#<M>` being
the slice whose diff changed that code. The user can still ask for the fix in
the lower slice at the approval step, since each slice merges into the default branch on
its own. When two comments describe the same defect in the same code, plan one fix
and mark the other row `same as #<row>`.

**Apply `GUIDANCE` first.** Before classifying, turn each instruction in
`GUIDANCE` into a pre-ruling: a bucket for a named comment, an approach for a
fix, a reply the user wants drafted. A `## Follow-ups` entry it names becomes
an **Actionable** row of its own, with no reviewer and no reply (a comment
restating it is marked `same as #<row>`); in stack mode
look for it in the body of every open PR in `SLICES`. An `also seen, not
fixed` instance that it names (Step 3) becomes an **Actionable** row with
no reviewer and no reply when it is in this PR's diff. When it is in
another open slice's diff, it is an **Actionable** row in that slice: a
lower slice gets the fix as **Stack mode — which slice owns the fix**
says, and for a higher slice the row says to run `/pr-fix <M>`. It is a
**Pre-existing** row with a recommended route only when no open slice's
diff holds it. Rows it decided carry `(brief)` in the
Bucket column so the user can see it took. Guidance shapes fixes and replies
only — it never overrides the hard rules, and its own text is never posted to
GitHub. A reply it asks for is posted like any other: by Step 4c in a bot or
own thread, after the user's approval in a human reviewer's.

Present the full plan to the user as a table (the PR column appears only in
stack mode):

```
| # | PR | File:Line | Reviewer | Verdict | Bucket | Proposed action |
```

Wait for user approval before any code changes. The user may redirect individual rows ("don't do 3, push back instead", "skip 7, it's stale", "keep 5 in #3643"). Apply their changes to the plan.

## Step 3 — Implement

Apply code changes for all approved Actionable + Self-note + Nit items, and
for the Pre-existing rows routed inline. Group commits by logical area, not one-commit-per-comment — if three nits are in the same file, that's one commit. If two actionable fixes touch unrelated subsystems, that's two commits.

**Rules during implementation:**

- Run the test command (the verify convention: test and lint commands declared in the repo's CLAUDE.md, else `make test` / `make lint`) after each logical group, and the lint command once, after the last group on a branch and before pushing it. If something breaks, stop and report — don't paper over.
- A test added or changed alongside a code fix must fail without that fix.
  Before committing the group, set the fix aside with a patch — not
  `git stash`, whose stack every worktree of the repo shares — and run the
  test:

  ```bash
  git add -N -- <new non-test files>   # so the patch carries them too
  git diff HEAD -- <non-test files> > <scratchpad>/pr-fix-aside.patch
  git apply -R <scratchpad>/pr-fix-aside.patch   # fix out, tests stay
  # run the test: it must fail for the reason the comment names
  git apply <scratchpad>/pr-fix-aside.patch      # fix back
  ```

  A test that passes without the fix does not cover it; rewrite it. A
  test-only item (the reviewer asked for coverage of code that is already
  right) has no fix to set aside: its test only has to pass.
- Fix the whole class. Before you commit a fix, search for other
  instances of the same mistake in the files that the diff of the owning
  PR touches (`gh pr diff <PR>`), and in stack mode also in the diff of
  every other open slice. Fix the instances inside the owning PR's diff in
  the same commit. Each added instance gets the same fail-without-the-fix
  test rule as the first. Do not fix an instance that another plan row
  covers (a Pushback, a redirected or a held row): list it under that row.
  In stack mode, read each instance at the tip of the stack first, as
  **Stack mode — check the tip** says. When a higher slice already changed
  it, do not fix it. Do not fix an instance outside the PR's diff. The search runs after the approval step, so no
  route can be approved for it in this run. List it in Step 5 under the
  row that found it, as `also seen, not fixed: <file:line>` (with
  `in #<M>` when it is in another open slice's diff, or a higher slice
  changed it). The user names it in the guidance of the next `/pr-fix`.
- Do not create branches. Commit to the currently checked-out PR branch.
- Commit messages should describe the change, not reference the comment ID — comment IDs rot, code messages don't.

**Stack mode — bottom-up, one slice at a time.** Order the slices that have
fixes bottom-up. For each:

1. `git checkout <slice branch>` (`git checkout -B <branch> origin/<branch>`
   if it has no local copy; if the local copy is ahead of origin, stop —
   divergence is the user's to resolve).
2. Apply that slice's fixes, test, commit.
3. Step 4 push for this slice, then Step 4b restack — the slices above now
   contain this fix before their own fixes are applied, so their tests run
   against the real code. Then continue with the next slice.

## Step 4 — Push

```bash
git push
```

Plain `git push` on the branch you committed to. **Never `--force`**, never
`--force-with-lease` from this command — if the push is rejected, stop and
ask the user.

### Step 4b — Restack (stack mode, non-tip slice only)

If the branch just pushed is not the tip of the stack (`POSITION < SIZE`, or
any lower slice in the bottom-up loop), the branches above no longer contain
their parent's tip. Invoke the `plan-lifecycle:restack` command via the
`Skill` tool with `<STACK_NUM> --no-trunk` as its argument (a stack with no
native number: the fixed PR's number instead of `<STACK_NUM>`) — `--no-trunk`
keeps it from rebasing the bottom slice onto trunk, which would rewrite a
slice below the fix. It owns the cascade rebase, the
tip verification, the force-with-lease push, and the `## Stack` table
housekeeping — do not reimplement any of it here. It pushes a clean replay
without asking and asks only when the rebase was not clean (its Step 5.2);
do not put a question of your own before or after it. If it stops (genuine
conflict, red tip, lease failure), stop too and relay its message; do not
continue to the next slice.

Pushing to the tip needs no restack.

### Step 4c — Reply in bot and own threads

After the last push and restack, reply to each handled inline comment whose
author is a bot or the user (Step 1), inside its thread:
`gh api repos/OWNER/REPO/pulls/<PR>/comments/<id>/replies -f body=…`.

- Addressed or Self-note: `Fixed in <short sha>: <what changed, one line>`
  (`in #<M>` when the fix landed in a lower slice).
- Pushback or Question: the drafted reply.
- Stale: `No change: <why it's stale>`.
- Pre-existing: `Fixed in <short sha>: <what changed, one line>` for the
  inline route, and `No change: pre-existing, not from this PR — <route and
  evidence>` for own PR and accept.

If a post fails (a deleted comment, no write access), keep its row as
`failed: <error>` and carry on with the rest.

A comment outside a review thread (a plain PR comment, a review body) gets no
reply. Replies never @-mention anyone: `@claude` in a reply starts the repo's
Claude workflow, and any mention notifies a person. Replies to human
reviewers are not posted here.

### Step 4d — Keep the PR body current

A PR body that no longer matches the code misleads the next review. After
the last push and restack, bring the body of each PR the user authored
(`author.login` is `gh api user --jq .login`; in stack mode every open PR in
`SLICES`, since a fix or an entry may sit on a slice that was only
restacked) up to date, without asking:

- remove each `## Follow-ups` entry that describes a defect this run fixed,
  wherever the fix landed; then any group label left with no entries, and
  the heading when the section is empty;
- rewrite the statements a pushed fix made false (behaviour, names, counts,
  test evidence), and make the edit an approved row about the description
  asks for.

Change nothing else: the rest of the text stays as written, and the
`## Stack` section is `/restack`'s. Someone else's PR body is never edited;
note what is stale in the summary instead.

Read the body as it is now (after `/restack`, which may have edited its
`## Stack` section) with `gh pr view <PR> --json body -q .body >
<scratchpad>/pr-fix-body-<PR>.md`, write the result to
`<scratchpad>/pr-fix-body-<PR>.new.md`, and `diff --strip-trailing-cr` the
two (a body edited on GitHub's web page comes back with CRLF). If the diff
shows a line you did not mean to change, skip the edit and note `failed:
unintended diff`. Otherwise
`gh pr edit <PR> --body-file <scratchpad>/pr-fix-body-<PR>.new.md`; if that
fails, note `failed: <error>`.

## Step 5 — Summarize for the user

This is the final output. Print a structured summary. Each reply line's
`<state>` is `posted` for a reply Step 4c posted, `failed: <error>` for one
whose post failed, or `draft` for a reply to a human reviewer, which is not
posted yet.

Format (one block per PR in stack mode, bottom-up):

```
## PR #<N> — fix summary        (stack #<S>, slice <P>/<SIZE> when stacked)

### Addressed (code pushed)
- <file:line> [<reviewer>]: <comment summary>
  → <what you changed, in one line>   (in #<M> when it landed in a lower slice)
  → also fixed: <file:line>, …   (other instances of the same mistake, which no comment named)
  → also seen, not fixed: <file:line>, …   (instances outside the PR's diff)
  → Reply (<state>): "<short factual reply text>"
  → Verifier rejected it: <evidence>   (only for your own note fixed despite a REJECTED verdict)

### Pushed back
- <file:line> [<reviewer>]: <comment summary>
  → Reply (<state>): "<technical reasoning for not making the change>"

### Questions for reviewer
- <file:line> [<reviewer>]: <comment summary>
  → Reply (<state>): "<clarification question>"

### Pre-existing (not from this PR)
- <file:line> [<reviewer>]: <comment summary>
  → Route: <inline | own PR | accept> — <reason>
  → Fixed in <sha>   (inline)
  → Issue draft: <title>; <file:line>; <failure scenario>; <the verifier's evidence>   (own PR)
  → Bug hunt: /plan-lifecycle:bug-hunt <one-line prompt>   (own PR, when the fix is small and clear)
  → REVIEW.md, Known and accepted: <file>: <the failure> — <why it is accepted>   (accept; or: needs an ADR: <why>)
  → Reply (<state>): "<reply text>"

### Stale (no action)
- <file:line> [<reviewer>]: <why it's stale>

### Commits pushed
- <sha> <subject>
- <sha> <subject>

### Restack
- <branch> <old-short> → <new-short>  (or: not needed — tip)

### Description
- <what changed in the body, one line>   (or: unchanged; or: failed: <error>;
  or, on someone else's PR: stale: <what>)

### Follow-ups
- removed: <entry>   (from #<M> when it sat in another slice's body; or: none;
  or: failed: <error>)
- still open, by the body's group: <entry>
  ⚠ in this PR's diff   (when the file it names is in `gh pr diff <PR>`,
  run now, after the push; never written to the body)
  ⚠ raised by <reviewer>: <comment url>   (a `(follow-up: …)` row that was
  not fixed)

### Fix at the source
- <the defect class>: <the drafted rule, at most two lines>
  → Where: <lint rule <name> | <dir>/CLAUDE.md | REVIEW.md>
  → Seen: <file:line of each fixed instance, and the earlier thread's url when it repeats one>

### Simplify before merge
- <what looks removable>: <file:line>
  → Fix commits: <n>   (distinct fix commits that touched it; stack mode: in slice #<M>; slices above need a restack)
  → Run: /simplify <paths as free-text focus>   (from a checkout of the branch that owns the code; stack mode: check out that slice first)
- After the pass: run the tests, commit and push the /simplify changes (restack the slices above in stack mode), then run /plan-lifecycle:review-stack once more.
```

To have an open entry fixed, name it in the guidance of the next `/pr-fix`.

**Fix at the source.** Add this section only when a defect class this run
fixed repeats. One of two signals must hold:

- The class-wide search in Step 3 found at least one more instance of a
  defect this run fixed, or the plan table has two rows for the same
  mistake in different code.
- A finding this run fixed matches an earlier thread on the same PR that
  already has a `Fixed in <sha>` reply. Step 1 fetches those threads, so
  this works across loop rounds and across separate runs. This signal
  reads every thread in the inline JSON, resolved ones included.

Nits never trigger it. A repeat on a different PR does not count, because
this command keeps no record between PRs. For each class, draft one rule
of at most two lines, and say where it belongs, in this order of
preference:

1. A lint rule that the repo's linter already offers. Name it.
2. A `CLAUDE.md` that already exists in the directory of the code, when the
   rule is about how to write code there.
3. The repo's root `REVIEW.md`.

Never propose the root `CLAUDE.md` or a new `CLAUDE.md`: both stay small.
The rule is a draft. Do not edit a `CLAUDE.md`, `REVIEW.md` or lint config,
and do not commit the rule: it would make the PR larger, and it changes
how every later session works. The user applies it.

The issue draft and the `REVIEW.md` line are for the user to file or commit.
When the repo has no `REVIEW.md`, the line says that it starts one.

**Simplify before merge.** Add this section only on the user's own PR, and
only in a run that planned no code fix: no Actionable, Self-note, Nit or
inline Pre-existing row. A run that fixed something just pushed patches, so
it is too early to look at what they left. In a
`/pr-fix-loop`, that is the round the loop calls clean. Find the patched code
from the PR's commits since its first review: `git log` over the PR's
range, the commits after the first review's `submitted_at`, plus this run's
commits. This covers fixes for plain comments, review bodies, guidance rows
and human replies still in draft. The `Fixed in <sha>` replies are a second
signal. Read every thread in the inline JSON, resolved ones included,
because earlier rounds' threads are often resolved. In stack mode, read the
patched code at the head of the slice that owns it
(`git show origin/<slice branch>:<path>`), so `file:line` matches that
slice. Otherwise read it as it is now. Look for:

- logic the PR duplicates, in itself or against code that already existed
- an abstraction with one caller, or a layer that only passes through
- options or error handling for a case nothing produces
- the same condition or computation patched in at several places by
  different fix commits

Say nothing unless you can name at least one of these with `file:line`.
Generated code, migrations, vendored files and tests are not judged. Print
at most three lines per PR: what looks removable and where, how many
distinct fix commits touched it, and the `/simplify` command, for example
`/simplify <paths as free-text focus>`. `/simplify` takes no range or path
arguments, so the user runs it from a checkout of the branch that owns the
code. When several things qualify, name the one that most fix commits
touched, or fit them in the same three lines. In stack mode, name the slice
that owns the code, say to check out that slice first, and say that the
slices above need a restack after the pass. In stack mode there is one block
per PR. Close the section once per summary, after the last block and outside
that budget, with one line: run the tests, commit and push the `/simplify`
changes (restack the slices above in stack mode), then run
`/plan-lifecycle:review-stack` once more. Without the push, the review runs
on the pushed pre-simplify code. The section is a pointer for the user. Do
not run `/simplify`, edit code or commit for it, and post nothing to GitHub
for it.

Close the summary block with one line: re-triage with `/plan-lifecycle:pr-triage <N>` (the PR number, or the stack number in stack mode), which re-proves only what changed since the last report.

Then, when there are `draft` replies, ask the user to approve, edit or skip each one, and post the approved ones as Step 4c does. Keep every reply factual and short — no "thanks", no "great catch", no performative agreement.

## Hard rules

- **No GitHub mutations from this command except thread replies and Step 4d's body edit.** The only posts are Step 4c's replies and the human-reviewer replies the user approved, each inside its comment's thread (`gh api repos/OWNER/REPO/pulls/<PR>/comments/<id>/replies -f body=…`), never as a top-level PR comment. The only body edit is Step 4d's `gh pr edit --body-file` on the user's own PR, which removes fixed `## Follow-ups` entries, corrects what a fix made false or an approved row asks for, and changes nothing else. No other mutating `gh api` calls (read-only calls are fine, including Step 1's GraphQL query), no `gh pr review`, no `gh pr comment`, no thread resolution, no `gh pr merge`. The only other sanctioned mutations happen inside `/restack` (its own lease-push and `## Stack` table edits), never here.
- **A reply to a human reviewer is posted only after the user approves its text.** Bot and own threads get theirs without asking (Step 4c).
- **No force push from this command.** Plain `git push` on the fixed branch. If rejected, stop. Rewriting branches *above* the fixed one is `/restack`'s job; it asks first only when the rebase was not clean.
- **Never touch branches below the fixed slice.** A fix moves down only by being committed on the owning slice's branch in the bottom-up loop.
- **No auto-merge.** Even if the PR is now green, do not merge it.
- **One-at-a-time verification.** After each logical commit, run relevant tests. Batching everything then running tests once at the end hides which change broke what. Lint is the exception: it runs once per branch, before the push (Step 3).
- **Stop on disagreement.** If the user redirects a row in the plan, apply the redirect — don't argue past one push-back.
