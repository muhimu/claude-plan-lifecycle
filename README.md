# claude-plan-lifecycle

A [Claude Code](https://claude.com/claude-code) plugin for plan-driven development. It covers a plan's
full lifecycle. You write implementation plans with structured frontmatter and execute them as single
or stacked draft PRs. The plugin stamps the PR numbers back into the plans, restacks after
squash-merges, and reaps plans automatically once their PRs merge.

```
write plan ──▶ execute ──▶ stamp ──▶ [restack] ──▶ merge ──▶ reap
 frontmatter   /execute-plan  pr: N     /restack               plans/done/
```

## The idea

A plan is scaffolding. It lives in a scratch directory, drives the implementation, and is archived
as soon as its PR merges. The durable record (intent, decisions, trade-offs) belongs in the PR
description and, for significant decisions, in a committed ADR.

To make that safe, every plan carries YAML frontmatter that links it to its PR:

```yaml
---
title: Split state enum
slug: split-state-enum   # shared by a design doc and its implementation plan
issue: 3178              # root issue; the PR that ships the plan carries `Closes #3178`
status: draft            # draft until reap-plans sets merged (or you set abandoned)
pr:                      # stamped when the PR opens; the join key for reaping
---
```

`reap-plans` checks each plan group's `pr:` against GitHub:

- The PR is merged: it stamps `status: merged` and moves the whole group to `<plans-dir>/done/`.
- Any member is marked `status: abandoned`: the group moves to `done/` as it is, with no PR check.
- There is no PR yet: it never touches the group.

So you can write plans freely and no graveyard builds up. `stamp-plans` runs every time a PR
opens, and ends with a hint when plans can be reaped.

## Components

| Piece | Type | What it does |
|---|---|---|
| `plan-frontmatter` | skill | The frontmatter spec, status ownership, and the convention for slicing a plan into stacked PRs (`## PR N:` headings) |
| `reap-plans` | skill | Wraps `bin/reap-plans` with run order and conventions |
| `handoff-prompt` | skill | Generates a self-contained prompt to continue work in a fresh session |
| `/investigate` | command | Investigates a GitHub issue or a failing Actions run, before there is a plan or a PR. It reads the issue or the failed log, finds the cause, looks for a PR that already fixes it, and checks the default branch and the two newest release branches. The answer always has the same fields: verdict, cause, branch table, fix size, the decision left to you, and the next prompt to paste, such as `/backport`. Read-only |
| `/execute-plan` | command | Drives a plan end to end in a worktree: it runs the execution skill, verifies with test and lint, opens a draft PR and stamps the plan. Decisions made during the run land in the PR's Rulings section. The rulings are the execution skill's decisions, and yours when it asks. A legend line opens the section. Each ruling starts with `(auto)` when the executor made it, or `(user)` when you did. An unlabelled ruling counts as `(auto)`. To accept an `(auto)` ruling, edit it to `(user)` in the PR body. A ruling that changes an ADR this plan writes amends that ADR in the same PR. A ruling that touches any other ADR is flagged as `ADR impact`. The execution skill fixes minor review findings on the branch's code in its final fix pass. What is left lands in the PR body's Follow-ups, grouped for you to read (needs a look, needs a live test, other repo, deferred by the plan). The PR body is their only record. After the PR opens, the command lists them with a proposed action for each and asks once what to do: open an issue, fix it in this PR through `/pr-fix`, leave it for the reviewers, or drop it. The execution skill and its reviewers apply `references/diff-hygiene.md`: code never cites a plan, task, phase, slice or PR ordinal, a symbol with no caller names the issue, ADR or later slice that will use it, and a new helper reuses an existing one that does the same thing. Before the PR opens, `bin/check-plan-refs` stops the run on any added line that cites a plan or PR ordinal. A plan with `## PR N:` slice headings becomes a chain of stacked PRs, linked as a GitHub native stack with `gh stack link` when available. The check then runs per slice |
| `/restack` | command | Run it after a stack's bottom PR squash-merges, after a lower slice gained commits, or when the bottom PR conflicts with trunk or is behind it. It cascade-rebases every branch whose parent moved, verifies the tip, pushes with force-with-lease, and retargets the new bottom PR. It asks before the push only when the rebase was not clean or rebased the bottom onto a moved trunk. It discovers the stack from GitHub's native stack object, and falls back to the PRs' `## Stack` table or the base-branch chain. Accepts a stack number or a stack URL (`https://github.com/OWNER/REPO/stack/N`) |
| `/backport` | command | Backports a merged PR, or a stack's merged slices, to one release branch: the newest `release/<n>.<n>` by default. A stack number or URL takes every merged slice. A PR inside a stack takes that PR and the slices below. It first checks that the fix isn't there already: `-x` trailers, `(#N)` subjects, "backport #N" messages, `git cherry` and PRs based on the release branch. It picks with `-x` in a fresh worktree. It runs every command as `git -C <worktree>` and never writes to the checkout it started from. On a conflict it traces the conflicting lines. Main PRs that the fix needs become include-or-rewrite questions. Earlier backports of later main PRs become a revert-and-replay question. Each question comes with a recommendation. It regenerates and verifies with the release branch's own Makefiles, CLAUDE.md and pinned tool versions, and leaves workflow-bumped pins alone. It compares each file with the source and opens a draft PR titled `<source title> (backport #N to release/X.Y)` |
| `/pr-fix` | command | Fetches PR review comments and verifies the first comment of every open, current thread with `/verify-findings`' verifier before it plans. This covers anyone's comments, your own inline notes and `/review-stack` findings included. A rejected claim becomes a drafted pushback with the evidence. A question or request is planned as before. It then plans fixes, implements them and pushes, and shows each new test failing without its fix. It replies in bot threads and your own review threads, and removes the Follow-ups entries it fixed from the PR body. It corrects what a fix made stale in your own PR's description. It lists the open follow-ups and flags those in the PR's diff. It drafts replies to other reviewers for you to approve before it posts them. A fix covers every instance of the same mistake in the PR's own diff, listed as `also fixed`. A finding in code the PR did not write (kind `pre-existing`) gets a recommended route for you to approve: inline (a few lines in a function the PR already changes), own PR (an issue draft, and a `/bug-hunt` prompt when the fix is small) or accept (a drafted `Known and accepted` line for the repo's `REVIEW.md`). When a defect class repeats in the PR, it drafts one rule under `Fix at the source`, for a lint config, a directory's `CLAUDE.md` or `REVIEW.md`, and never applies it. On your own PR, when a run planned no code fix, the summary points at `/simplify` if the patched code shows duplicated logic, an abstraction with one caller, handling for a case nothing produces, or the same patch in several places. It names each with `file:line` in at most three lines, and says nothing when it finds none. Takes a PR or stack number or URL, plus optional free-text guidance for the fixes. On a stacked PR each fix lands in the slice that owns the code, then `/restack` rebases the slices above |
| `/review-stack` | command | Runs the built-in `/code-review` on every open PR of a stack: one review per slice, each scoped to that slice's diff against the slice below, all launched together. It runs from a checkout of the stack's top. From the main checkout, it makes a detached worktree at the top, enters it, and removes it at the end. As each review finishes, that slice's verifiers (one per group of findings) check each finding against the slice's code, the PR body, the ADRs, the slice's commit messages and review threads, and the slices above. Rejected findings appear only in the summary, grouped by slice. Takes a stack or PR number or URL. Review flags such as the effort level pass through. The summary lists the findings that are not nits and gives the nits as one count per slice. It gives the findings in code the slice did not write (kind `pre-existing`) as another count, and never posts them. `--comment` posts each slice's confirmed and plausible findings that are not nits as one review on its PR, plus a file-level comment for a finding outside every hunk. `--nits` lists and posts the nits too (prefixed `nit:`). It also passes `--include-nits` to each review, because `/code-review` leaves out most nits without it. Every comment is marked, so `/pr-fix <stack>` verifies it as a review finding and does not treat it as your own note |
| `/verify-findings` | command | Verifies the findings of the latest `/code-review` in the session (local changes, a PR or a stacked PR). With a PR number, it verifies that PR's open review comments, by anyone. It uses `/review-stack`'s verifier: verifier agents run in parallel (at most six per command, or one per target on stacks larger than six). They check each finding against the reviewed code, the PR body, the ADRs, CLAUDE.md files and root `REVIEW.md`, the commit messages and review threads and, on a stacked PR, the slices above. The command then prints each finding as confirmed, plausible or rejected (with the reason), with nits collapsed to a count. A bug in code the change did not write gets the kind `pre-existing` when `git blame` puts every line it names before the trunk merge base and the diff changes nothing that reaches them. These findings are collapsed to a count too. A `Known and accepted` line in `REVIEW.md` rejects a finding when the diff changes nothing that reaches the code it names. The built-in `/code-review` also follows the root `REVIEW.md` of the default branch, so most accepted findings are not raised again. A Follow-ups entry in the PR body never rejects a finding. Read-only. `/review-stack` reads its verifier prompt from this command, so the rules live in one place |
| `/pr-triage` | command | Re-proves a PR's claims locally, so you can trust a PR you cannot test yourself. It re-runs the tests the PR names, and runs the PR's new tests with its code reverted to catch tests that pin nothing. It checks that each fix's regression test fails with the fix reverted, and runs the base-branch version of every existing test the PR changed. It writes throwaway probe tests for commit claims no test covers. When the repo's profile names a mutation tool, it mutation-tests the changed lines. On a lower slice of a stack, it re-proves every finding at the stack's top, and lists the ones a slice above already fixed under Checked. It writes one page per PR to `local/triage/<N>.md`, with an HTML view beside it (its PR number links to GitHub). The page has the outcome, impact, risk and decisions, a claim ledger (reproduced, failed or not reproducible here), at most five proven findings, and what was and was not checked. An Auto rulings section lists the rulings no human made, each `(auto)` or `unlabelled`, with what the check found. A `(user)` ruling is not listed. An `(auto)` ruling alone does not change the outcome. If a local plan produced the PR, each task of its slice becomes a claim. A decision in a Decisions area that no plan line or ruling covers goes under For a human. With no plan, one Not checked line says so. Usually only your own PRs have a plan, because plans are local. With `--quiz`, it then asks you up to 3 questions per PR on its decisions and findings, and records on the page what you understood and what to read. For a stack it also writes `local/triage/stack-<S>.md` and opens one tabbed page: a Stack tab (each slice's verdict, issues that span slices, facts true of the whole stack said once), then each slice's report. Takes a stack number or URL (every open slice) or a PR number or URL (that slice only). It uses one detached worktree and one agent per slice, in parallel. A re-run after new commits proves only what changed since the last report and carries the other rows over, and `--full` proves everything again. It asks before running a PR someone else wrote. Never writes to GitHub. Repo-specific rules come from a committed triage profile (below) |
| `/review-guide` | command | Reads a colleague's PR or stack without running it, and writes a local guide that points at the decisions only a human can make: the PR's own rulings, what becomes permanent on merge, which deferred work may wait, and at most five spots where the change departs from the system's shape. Each spot names the ADR, doc or base evidence it rests on. Each ruling shows its label: `(auto)`, `(user)` or `unlabelled`. The label does not change the rank. The guide also lists what is safe to skim and the riskiest code to hand to `/review-stack`. With `--review [effort]` it runs `/review-stack` at the tip and puts the verified findings on the page, and never posts them. That run uses a temporary worktree when you start it from the main checkout and the tip is elsewhere. Unlike `/pr-triage` it is read-only and runs nothing from the PR: no build or test. Writes one page per PR to `local/review-guide/<N>.md`, plus `stack-<S>.md` for a stack, opened as one page with a tab per PR after it |
| `/pr-fix-loop` | command | Loops `/pr-fix` autonomously: fix, push, wait for the next review from the automated review workflow, repeat. It stops when the review is clean or 3 rounds have run. A finding that restates a Follow-ups entry of the PR body is held, not fixed, and listed for you at the end. So is a `pre-existing` finding, with its recommended route. When round 3 ends with findings still open, it lists them and names the area when they cluster. When round 3 ends with nothing beyond nits, it judges the `/simplify` pointer then. The final summary carries every drafted `Fix at the source` rule and the `/simplify` pointer from the clean round |
| `/bug-hunt` | command | Autonomous red-green-refactor bug hunter with a reviewer-subagent gate |
| `bin/stamp-plans` | script | Stamps `pr: <N>` into every plan file sharing a slug, then prints a hint when `reap-plans -n` finds plans to archive |
| `bin/reap-plans` | script | Archives merged and abandoned plan groups into `<plans-dir>/done/`, naming each follow-ups stub it moves |
| `bin/resolve-target` | script | Turns a command's target into JSON: the PR (from the arguments, the current branch or the session's PRs), its stack's slices bottom first (native stack, `## Stack` table or base-branch chain) and the worktree to work in. `/pr-fix`, `/pr-fix-loop`, `/review-stack`, `/pr-triage`, `/restack`, `/backport`, `/verify-findings` and `/review-guide` call it from the plugin. It needs no install. Read-only |
| `bin/check-plan-refs` | script | Lists the lines a branch adds since a base, outside Markdown and the plans dir, that cite a plan or PR ordinal (`PR 2`, `Phase 3`, `in a follow-up`), as `file:line: text`. Exits 1 on a hit. Reads its pattern from `references/diff-hygiene.md`. `/execute-plan` calls it from the plugin. It needs no install |
| `bin/link-plans` | script | Shares a gitignored plans dir into a worktree. Run it manually or as a post-worktree-creation hook |
| `bin/render-report` | script | Writes a styled, self-contained `.html` beside a report's `.md`, laid out for its reader: a triage page (verdict tiles, a ledger filter) or a review guide (stops, a Copy button on each question for the author). Each has a Help panel from `references/<type>-help.md`. With `--stack <overview.md> <slice.md>...` it writes one page with a tab per file, the first one the Stack tab. Local only |
| `extras/bin-wrapper` | script | Installed under each script's name on your PATH. It runs the installed plugin's copy, so updates need no reinstall |

## Install

```bash
# in Claude Code
/plugin marketplace add muhimu/claude-plan-lifecycle
/plugin install plan-lifecycle@claude-plan-lifecycle
```

Put the scripts on your PATH with `extras/bin-wrapper`, which runs the installed plugin's
copy and follows `/plugin` updates without reinstalling. Install one copy
per script name:

```bash
curl -fsSL https://raw.githubusercontent.com/muhimu/claude-plan-lifecycle/main/extras/bin-wrapper -o /tmp/bin-wrapper
for n in reap-plans stamp-plans link-plans render-report; do install -m 755 /tmp/bin-wrapper ~/.local/bin/$n; done
```

To work on the plugin itself, link a checkout instead: `ln -s "$PWD"/bin/* ~/.local/bin/`.
Run `make test` and `make lint` (needs shellcheck) before opening a PR.

## Where plans live: the plans-dir convention

Every component (scripts, commands, skills) resolves the plans directory the same way.
The first match wins:

1. an explicit flag: `stamp-plans -d`/`-f`, `reap-plans -d`
2. the `PLANS_DIR` environment variable
3. `git config plans.dir`, which is per-clone and persistent. Set it once per repo
4. the default: `local/plans/`

The default is a personal scratch area: put `local` in the repo's `.gitignore` and plans
never reach the remote. Write it without the trailing slash. `local/` matches only a
directory, and in a worktree `link-plans` makes `local` a symlink, which `local/` does not
ignore.

To keep plans committed to git, point the convention at a tracked directory:

```bash
git config plans.dir docs/plans
```

`/pr-triage` does not check a PR against plans in a tracked directory.

Then declare it in the repo's CLAUDE.md, so new plans are written there too (see the
snippet below), and commit what stamping and reaping change. Everything else works the
same: frontmatter, stamping, and reaping into `<plans-dir>/done/`.

## Suggested CLAUDE.md snippet

```markdown
### Plan Lifecycle

- Plans live in `local/plans/` (gitignored scratch). <!-- committed variant: `docs/plans/` + `git config plans.dir docs/plans` -->
- **Frontmatter:** every plan/design doc carries YAML frontmatter — invoke the
  `plan-frontmatter` skill whenever writing one.
- **Stamp on PR open:** as soon as a PR is opened, run
  `stamp-plans -f <plan-file> <pr-number>`. `/execute-plan` does this itself.
- **Durable record lives elsewhere.** A plan is scaffolding — intent and decisions
  belong in the PR description or a committed ADR, never the plans dir.
- **Reap after merge:** invoke the `reap-plans` skill.
- **Worktrees:** after creating a worktree by hand, run `link-plans <worktree-path>` so the
  gitignored `local/` is shared into it (unnecessary if your worktree tool runs it as a
  post-creation hook, e.g. ccmanager). Never `git clean -fdx` a worktree mid-plan — it
  deletes the execution skill's progress ledger. <!-- committed variant: drop this bullet -->
```

## Triage profile

`/pr-triage` grades impact, risk and decisions, and decides what it may run,
from a profile. Without one it uses the generic defaults in the `## Default
profile` section of `references/pr-triage-brief.md`. To tailor it, commit
`.claude/triage-profile.md` with any of the same names as `##` headings:
Impact, Risk, CI never runs, Decisions, Test files, Setup, Commands, Do not
run, Mutation, Accepted here. Each replaces its default. Mutation is off
by default. Its `### Mutation` default describes how to declare the tool and
list one entry per directory. Surviving mutants that change behaviour on
changed lines become findings, after every other kind of finding. The profile is read from
the default branch, never from the PR under triage. List shared or heavy
resources (say, an end-to-end suite on a shared VM) under Do not run. Triage
then reads the script to judge what a reported run covers, and does not run
it.

`/review-guide` reads one more heading from the same file, Review lenses: a
repository's own review habits, each a trigger, one read-only check and a
question to ask the author (format: `### Review lenses` in the same default
profile). A check that reads another repository names it as `org/repo` and
uses `gh api`, never a local path. A lens whose check finds something
becomes a Route stop, under the same five-stop cap.

## Requirements & assumptions

- `gh`, authenticated (PR creation, merge-state checks).
- `jq`, for `bin/resolve-target`, which the PR and stack commands call.
- The [`gh stack`](https://github.com/github/gh-stack) extension (optional). `/execute-plan` links stacked PRs into a GitHub native stack with `gh stack link`. Without the extension, or without native stacks enabled, stacks fall back to hand-kept `## Stack` tables.
- git 2.40 or later, for `/backport`, which probes picks with `git merge-tree --write-tree --merge-base`.
- bash 4 or later, for `bin/reap-plans`. macOS ships 3.2, so run `brew install bash` there. The script
  exits with a clear message on older versions.
- The [superpowers](https://github.com/obra/superpowers) plugin. `/execute-plan` drives plans via
  `superpowers:subagent-driven-development` (default when subagents are available) or
  `superpowers:executing-plans` (checked pre-flight). `/bug-hunt` needs
  `superpowers:requesting-code-review`'s reviewer template.
- Built-in skills. `/review-stack` and `/verify-findings` run on the built-in `/code-review`.
  `/pr-fix-loop` runs on the built-in `/loop`.
- Test and lint verify commands. Declare them in the repo's CLAUDE.md, or provide `make test`
  / `make lint` targets (the default). `/execute-plan` and `/restack` refuse to open or push anything
  unverified.
- Worktrees. `/execute-plan` and `/restack` refuse to run in the main checkout. If you use a
  gitignored plans dir with worktrees, share it with `link-plans`: run it inside a new worktree
  (`link-plans` or `link-plans <worktree-path>`), or wire it as a post-worktree-creation hook.
  ccmanager is supported out of the box (config snippet in the script header). Tracked plans dirs
  need nothing.
- Branch names use a `<namespace>/<slug>` shape (e.g. `alice/split-state-enum`). Stacked branches
  become `<namespace>/<prefix>-<N>-<slice>`.

## Stacked PRs in one paragraph

Slice a big plan when you write it: group its tasks under `## PR N: <conventional-commits title>`
headings. The `plan-frontmatter` skill says when and where to cut (by size, not by layer count).
`/execute-plan` then opens one draft PR per slice, each based on the previous one and each
independently green. It links them as a GitHub native stack (`gh stack link`), and falls back to a
`## Stack` table when that isn't available. Only the tip PR carries `Closes` and is stamped into
the plan, because under the squash-merge cascade the stack is merged exactly when the tip is
merged. The exception is a stack whose slices finish separate issues: the plan header declares
them (`PR 2 closes: #13`) and each slice's PR closes its own. GitHub's native stack object is the
source of truth for ordering. It is the `stack` field on each PR, `repos/{owner}/{repo}/stacks/{N}`,
shown at `https://github.com/{owner}/{repo}/stack/{N}`. Every command that takes a stack number
also takes that stack URL. Without a native stack, the commands read the table instead. After each
bottom PR merges, or after `/pr-fix` pushes to a lower slice, `/restack` rebases every branch whose
parent moved and retargets the new bottom PR.

## License

MIT
