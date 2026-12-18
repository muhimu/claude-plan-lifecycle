---
description: "Execute a plan from the plans dir in this worktree — implement, verify, open a draft PR (a stacked chain for '## PR N:' slices) and stamp the plan."
argument-hint: "[plan-path — optional, auto-detected from branch name]"
---

# Execute Plan

Drive one plan from the plans dir end-to-end in the current worktree: invoke the chosen execution skill (`superpowers:subagent-driven-development` or `superpowers:executing-plans`) against it, verify (test/lint per the verify convention), commit and push, open a draft PR, and stamp the plan file with the PR number.

This command runs in a dedicated git worktree (created by your worktree manager of choice or plain `git worktree add`). It refuses to run in the main checkout.

## Step 1 — Pre-flight checks

Run each check in order. On any failure, **stop**: print the message and end the turn.

1. **Inside a git worktree?**
   ```bash
   git rev-parse --is-inside-work-tree
   ```
   If not, stop: "Not inside a git working tree."

2. **Worktree, not main checkout?**
   ```bash
   git rev-parse --git-dir
   ```
   If output is `.git` (or an absolute path ending in `/.git`), this is the main checkout, not a worktree. Stop: "This command refuses to run in the main checkout. Create a worktree (`git worktree add` or your worktree manager) and run it there."

   If output contains `.git/worktrees/<name>`, you're in a worktree. Continue.

3. **Branch is not the default branch?** Resolve the repo's default branch once — every later mention of `$DEFAULT_BRANCH` in this command means this value:
   ```bash
   DEFAULT_BRANCH="$(git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's|^origin/||')"
   [ -n "$DEFAULT_BRANCH" ] || DEFAULT_BRANCH="$(gh repo view --json defaultBranchRef -q .defaultBranchRef.name)"
   git rev-parse --abbrev-ref HEAD
   ```
   If the current branch is `$DEFAULT_BRANCH` (or `main`/`master`), stop: "Worktree is on a protected branch. Switch to a feature branch first."

4. **Tree state:**
   ```bash
   git status --porcelain
   ```
   Ignore `?? local` (the plans symlink `link-plans` creates). If anything else is listed, warn ("Worktree has uncommitted changes — the execution skill's implementers will likely commit them as part of execution") but continue.

5. **Execution skills available?** This command drives plans via the superpowers plugin. If neither `superpowers:executing-plans` nor `superpowers:subagent-driven-development` appears in the available-skills list, stop: "The superpowers plugin is required (https://github.com/obra/superpowers). Install it and re-run."

## Step 2 — Resolve the plan

This command executes against an **implementation plan**, not a design spec (suffix `-design.md`). The two are paired: the design captures rationale and decisions; the implementation captures the TDD-shaped steps the execution skill needs to drive. Implementation plans carry no fixed suffix — in practice they end in `-plan.md`, `-implementation.md`, or have no suffix at all. The only reliable discriminator is: same slug, not `-design.md`.

Resolve the plans dir first — both paths below need it. Per the plans-dir convention (`PLANS_DIR` env, else
`git config plans.dir`, else `local/plans/`), through any symlink: in
shared-plans worktree setups `local/` is a **symlink** to the main repo's
`local/`, and `find` does not descend into it.

```bash
PLANS_DIR="${PLANS_DIR:-$(git config --get plans.dir 2>/dev/null || echo local/plans)}"
PLANS_DIR="$(realpath "$PLANS_DIR" 2>/dev/null)"
```

Always operate on `$PLANS_DIR` (the realpath), never the raw configured path.

If `$ARGUMENTS` is non-empty, treat the first token as the plan path (absolute or relative to cwd). Require it to end in `.md` and exist. Resolve to absolute via `realpath` and skip to Step 3. (No suffix check — the user passed it explicitly, trust them.)

Otherwise auto-detect from the current branch:

1. Get the current branch name from Step 1.3.
2. Strip the branch prefix segment (everything up to and including the first `/`) to produce a slug. Example: `alice/replica-drift` → `replica-drift`.
3. List the candidates:
   ```bash
   ls -1 "$PLANS_DIR"/*"${slug}"*.md 2>/dev/null
   ```
4. Partition the matches: files ending in `-design.md` are **designs**; files ending in `-followups.md` (stubs that earlier versions of this command wrote) are skipped; every other match is an **implementation candidate** (whatever its suffix — `-plan.md`, `-implementation.md`, or none). Then decide:
   - **Exactly one implementation candidate** → use it.
   - **Multiple implementation candidates** → list them via `AskUserQuestion` (header "Plan", multi-select disabled). If the user picks nothing, stop.
   - **No implementation candidate, but ≥1 design** → stop with: "Found design for `<slug>` but no implementation plan. Run brainstorming → writing-plans to create one first."
   - **No match at all** → fall back to a generic picker over all `"$PLANS_DIR"/*.md`. This is the escape hatch for plans whose filename doesn't contain the branch slug.

Resolve the chosen path to absolute. Call it `PLAN_PATH`.

Read the plan file's first heading (the `# ` line) to extract a short title — call it `PLAN_TITLE` for use in commit messages and the PR body.

Also read the frontmatter `issue:` field (per the `plan-frontmatter` skill)
and normalize it to `ISSUE_REF`: a bare number `3178` becomes `#3178`; an
`org/repo#N` value is used as-is. If the field is absent or empty, fall back
to the plan body's header block (e.g. a "Root issue:" line); if a root issue
is found there, use it as `ISSUE_REF` and mention in the final report that
the frontmatter should have carried it. If none is found anywhere,
`ISSUE_REF` is empty.

Then scan the plan body for **slice headings** matching the regex
`^## PR ([0-9]+): (.+)$`. Collect matches in file order as `SLICES` — a list
of `(N, SLICE_TITLE)` pairs. Before the first slice heading, a line
matching `^PR ([0-9]+) closes: (.+)$` declares the issues slice N closes —
comma-separated `#N` or `org/repo#N` refs; collect them as `CLOSES[N]`
(empty when no line names slice N). (The slicing convention — when to
slice, heading format, cascade recipe, `PR N closes:` lines — is defined
in the `plan-frontmatter` skill.)

**Normalize each `SLICE_TITLE` to a strict Conventional-Commits title** —
it becomes the PR title verbatim, and semantic-PR-title CI (e.g.
amannn/action-semantic-pull-request) rejects titles without a parseable
release type. If the title matches `^<type>(<scope>)? — <desc>` (em-dash
after the type/scope — the legacy heading style), rewrite it to
`<type>(<scope>): <desc>`. Use the normalized form everywhere downstream
(PR titles, commit messages, Stack tables).

- **No matches** → single-PR mode. Continue with Steps 3–8 exactly as
  written below.
- **Matches** → stacked mode. Validate: slice numbers must be consecutive
  starting at 1 (`1..M`, no gaps, no duplicates). If malformed, stop:
  "Malformed slice headings in plan: expected consecutive `## PR 1:` ..
  `## PR M:`." A `PR N closes:` line naming a slice outside `1..M` stops
  too: "`PR <N> closes:` names a slice the plan lacks." Otherwise continue with Step 3 (the execution-skill choice is
  shared and decided once), then jump to the **Stacked execution** section —
  Steps 4–7 do not run in stacked mode.

## Step 3 — Choose the execution skill, then hand off

Two skills can drive a plan task-by-task:

- **`superpowers:subagent-driven-development`** (SDD) — dispatches each task to a fresh subagent (sequentially — it never runs implementers in parallel), reviews each task, then runs a whole-branch review. Higher quality, more tokens.
- **`superpowers:executing-plans`** — drives every task inline in this session. Simpler, lower token cost.

Do **not** ask the user. Decide:

1. If the plan pins a skill (a `REQUIRED SUB-SKILL:` line naming exactly one of the two), use that.
2. Otherwise use SDD when the `Agent` tool is available in this environment, else `executing-plans`. (This is SDD's own decision graph: plan exists, tasks mostly independent, staying in this session.)
3. If the chosen skill is not in the available-skills list, use the other one and say so in the one-line announcement.

Print one line naming the choice. Then **invoke the chosen skill** via the `Skill` tool, passing `PLAN_PATH` as the plan to execute plus this scope instruction — call it `FINISH_INSTRUCTION`:

> Ledger discovered work this run will not do, as you meet it — whoever finds it:
>
> - an implementer's `DONE_WITH_CONCERNS` observation you do not act on, or something you notice yourself (including work in other repos): `Task <N>: observation: <one-liner>`
> - follow-on work the plan itself defers (a "follow-ups" / "future work" list, or a step telling you to record follow-ups in the plan file — the plan file must not be edited, so ledger them instead): `Plan: observation: <one-liner>`. In a stacked slice after the first, ledger only such a step in this slice's tasks: slice 1 ledgered the plan's own list
> - a Minor finding from the final whole-branch review that is not fixed: `Final: minor (deferred): <one-liner>`
>
> Your human partner has decided how minors go: a Minor finding on code this branch changes, from a task review or the final review, enters the final review's fix pass with the Critical and Important ones, verified as your skill verifies those fixes (wording, docs and behaviour-preserving cleanups need only the green suite). Ledger it as `Final: minor (deferred)` only when it cannot be fixed here: the work is in another repo, the plan defers it, the code is not changed by this branch, or its fix did not go green. Fix minors last in the pass, one commit each, and revert a minor's commit that does not go green. Observations stay for your partner to read unless your skill confirms one as a real gap.
>
> Diff hygiene: read `${CLAUDE_PLUGIN_ROOT}/references/diff-hygiene.md` at setup and give its path to every implementer and reviewer you dispatch. A violation of its rules on code this branch changes is a Minor finding and goes through the fix pass above. For a new symbol with no production caller, the fix is to name its user when the plan or its issue identifies one: an issue number in its doc comment, or nothing in the code when the user is a later `## PR` slice of this plan (`/execute-plan` names it in that slice's PR body). Remove a symbol only when nobody can name a user for it, and ledger it as `Final: minor (deferred)` when removing it is out of this plan's scope.
>
> When you stop to ask your human partner and they decide, ledger the decision as `Task <N>: Ruling: (user) <decision> — <the question it answered> — <cost if wrong>` (keep the literal `Ruling:` so your "Rulings I made" collection picks it up). If they leave the question open, your stop rules still apply: continue only if the run can proceed safely without the answer, and then ledger `Task <N>: observation: open question — <question>`; otherwise stay stopped.
>
> Ledger a `Ruling:` line only for a decision that changes behaviour, scope or a design that a reviewer sees, or for the deferral of a real parked finding. A note about how the run did its work is not a ruling:
>
> - Another tool did the same check, such as a different install of the same release: ledger nothing.
> - A check could not run: `Task <N>: observation: <check> could not run — <why>`. When an implementer could not run a check, run it yourself before the final review. Ledger the line only when you cannot run it either. If your run of the check fails, the failure is a finding of the final review and enters its fix pass.
> - Do not skip a check that can run. Run it, or stop and ask your human partner.
>
> ADRs live in the repo's ADR directory (e.g. `docs/adr/`, or wherever its CLAUDE.md says; no ADR directory → skip this paragraph). At setup, list its file titles once; read an ADR only when a ruling's subject matches a title. When a ruling — yours or theirs — changes what an ADR states:
>
> - **An ADR file this plan's diff creates or modifies:** amend it in the same task — through the implementer or a fix round, never in the controller session — so it merges matching the code, and end the ruling's ledger line with `— ADR-<NNNN> updated`.
> - **Any other ADR:** do not edit it — changing a settled ADR is a planning decision. End the ruling's ledger line with `— ADR impact: ADR-<NNNN> <how the ruling bears on it>`. Ledger nothing else for it; the ruling carries it.
>
> In your Finish step, where you collect "Rulings I made" before deleting anything, also build a "Follow-ups" list from the ledger — before the workspace is deleted, never from memory. Then, when you reach the point where you would invoke `superpowers:finishing-a-development-branch`, do NOT — return control to `/execute-plan`, which opens the PR. Return your "Rulings I made" list verbatim in your final message; if you made no rulings, say so. Then return the "Follow-ups" list, built from every `minor (deferred)`, `observation`, and real-but-deferred `parked` ledger line, curated: merge lines that describe the same issue into one item; drop items a later fix closed; where a later review showed a line's description is wrong, correct it and mark it `(corrected: <what changed>)`. Each item keeps its source tags (e.g. `Task 3, Final`) and names its group, the first that fits: `other repo` (name the repo), `plan` (the plan defers it), `live test` (it can only be checked by running the changed thing), else `look` (an observation, an open question, a parked finding, or a minor whose fix did not go green). If there are none, say so.

Both skills end by invoking `finishing-a-development-branch`, which presents merge/PR/keep options that collide with Steps 5–7. The instruction above pre-empts that. Capture the returned rulings list as `RULINGS` and the follow-ups list as `FOLLOWUPS` (each empty if none), and set `ADR_IMPACTS` = the `RULINGS` entries ending in `— ADR impact: …`. A real-but-deferred `parked` finding appears in both lists: the Rulings entry records the deferral, the Follow-ups entry the work it leaves. Follow-ups are discovered work the run did not do; without this capture they die with the skill's workspace.

**Stacked mode exception:** do NOT invoke here — record the choice and jump to the Stacked execution section; the skill is invoked once per slice in S3 with a slice-scoped instruction.

Whichever skill runs owns TDD discipline, per-task review checkpoints, and intra-plan verification. Do not duplicate its work — let it run.

When it returns control, proceed to Step 4. If the skill aborts (user cancels, blocking question, etc.), stop with whatever message the skill produced.

## Step 4 — Verification (mandatory, halt-on-red)

Resolve the verify commands once (the verify convention): if the repo's CLAUDE.md declares test and lint commands, use those as `TEST_CMD` / `LINT_CMD`; otherwise default to `TEST_CMD="make test"`, `LINT_CMD="make lint"`. Both checks must pass before the PR is opened.

1. **Tests:** run `$TEST_CMD`. Capture exit code and the last ~20 lines of output as `TEST_TAIL`. If non-zero, **stop**: "Tests failed. Worktree preserved. Fix and re-run when ready." Do not attempt to fix forward — that's the user's call.

2. **Lint:** run `$LINT_CMD`. Capture exit code and the last ~20 lines of output as `LINT_TAIL`. If non-zero, stop: "Lint failed. Worktree preserved. Fix and re-run when ready." Do not fix forward.

If a resolved command does not exist (e.g. `make: *** No rule to make target` on the defaults), stop with: "No verify commands found. Declare the repo's test and lint commands in CLAUDE.md, or provide `make test` / `make lint` targets."

## Step 5 — Commit anything still staged

If `git status --porcelain` shows nothing but `?? local`, skip this step — the execution skill already committed everything.

Otherwise stage and commit pending changes, never the `local` plans symlink
(a `local/` gitignore entry does not match a symlink, so `git add -A` would
commit it and push a personal path). The subject is the Conventional-Commits
title Step 6 derives for the PR (derive it now) — a prose `PLAN_TITLE` fails
commit-message hooks, and `--no-verify` is not an option:

```bash
git add -A -- . ':(exclude)local'
git commit -m "<PR_TITLE>"
```

Use plain `git commit` — no `--no-verify`. Follow the repo's commit-message conventions.

## Step 5a — Plan-reference check (halt-on-hit)

Plans are reaped on merge, so a code comment that cites one dangles. Check the branch's added lines:

```bash
"${CLAUDE_PLUGIN_ROOT}/bin/check-plan-refs" "$(git merge-base "origin/$DEFAULT_BRANCH" HEAD)" "$PLANS_DIR"
```

It prints `file:line: text` for every added line, outside Markdown and the plans dir, that matches the plan-reference pattern in `references/diff-hygiene.md` (`PR 2`, `Phase 3`, `in a follow-up`; an issue number passes). Exit 0 → continue. Exit 1 → stop, like a red test: "Plan references in added code:" followed by the printed lines, then "Reword each to name the issue or what the code relies on, or mark a line that is not a plan reference (a fixture, a literal, vendored code) with `plan-refs: ok`. Worktree preserved. Fix and re-run when ready." Do not fix forward. Exit 2 → stop with its message.

## Step 6 — Push and open draft PR

1. **Push:**
   ```bash
   git push -u origin "$(git rev-parse --abbrev-ref HEAD)"
   ```
   No `--force`, no `--force-with-lease`. If the push is rejected, stop and ask the user — do not rewrite history.

2. **Open draft PR.** Body is constructed from `ISSUE_REF`, `PLAN_TITLE`, `TEST_TAIL`, `LINT_TAIL`. When `ISSUE_REF` is non-empty, the FIRST line of the body is `Closes <ISSUE_REF>` (followed by a blank line) so the merge auto-closes the root issue. When empty, omit that line entirely — never emit a bare "Closes".

   Filter `RULINGS` before you write the body. An entry stays in `## Rulings`
   only when it changed behaviour, scope or a design that a reviewer sees. An
   entry with an `ADR-NNNN updated` or `ADR impact: …` suffix stays, and so
   does the deferral of a parked finding. The filter applies to a `(user)`
   entry too, but a `(user)` entry that skips or narrows a check always
   stays. Each other entry is a process note: a tool substitution, a check
   that could not run, a note that work was done, the plan followed as
   written, a cosmetic item left as it is, or a copy of what the Summary says.
   "Cost if wrong: none" is a sign of a process note. Move a process note to
   `FOLLOWUPS` as a `look` item when it leaves work or a risk for the author,
   as a check that could not run does. When `FOLLOWUPS` already has an entry
   for the same gap, merge the note into that entry. Drop the other process
   notes.

   The PR title must be a strict Conventional-Commits title (`type(scope): description`). `PLAN_TITLE` usually isn't one ("Replica Drift Implementation Plan") — derive the title from the plan's dominant change type and scope (e.g. `feat(deployer): replica drift detection`); never pass a bare prose `PLAN_TITLE` as the title when the repo enforces semantic PR titles.

   ```bash
   gh pr create --draft --title "<PR_TITLE — the Conventional-Commits title derived above>" --body "$(cat <<'EOF'
   Closes <ISSUE_REF>

   ## Summary

   <2–4 sentences describing what the change does and why, written from the
   actual diff — public-facing, no plans-dir or personal-config references.
   For each symbol the diff adds with no production caller, name the issue
   or ADR that will use it, as the plan says>

   ## Rulings

   <first the legend line, exactly: *Legend:* `(auto)` = the executor decided it without asking; `(user)` = the author decided it when asked. To accept an `(auto)` ruling, edit it to `(user)`.
   Then one bullet per ruling that the filter above keeps, `- (auto) <ruling>`
   or `- (user) <ruling>` — what was decided, why, and what it costs if
   wrong. These are decisions made during execution, by the execution skill
   on the author's behalf or by the author when asked; the PR is where they
   become reviewable. The label is yours to set: an entry the execution skill returns marked `(user)` keeps `(user)`; every other entry gets `(auto)`. A `(user)` mark right after the skill's `Ruling:` moves to the front of the bullet, with no second copy. A `(user)` anywhere else in the entry is part of the ruling's text. Keep a ruling's
   `ADR-NNNN updated` or `ADR impact: …` suffix. Omit the whole section
   (legend too) when the filter keeps no ruling.>

   ## Follow-ups

   <FOLLOWUPS grouped for the reader, each group a bold label followed by
   its bullets (the one-liner and its source tags), in this order and
   only when non-empty:
   **Needs a look** — concerns and open questions from execution (`look`)
   **Needs a live test** — can only be checked by running it (`live test`)
   **Other repo** — bullets name the repo (`other repo`)
   **Deferred by the plan** (`plan`)
   No tool acts on the groups; they tell the author what to do next.
   Omit the whole section when FOLLOWUPS is empty.>

   ## Verification

   ### Tests (`$TEST_CMD`)
   ```
   <TEST_TAIL>
   ```

   ### Lint (`$LINT_CMD`)
   ```
   <LINT_TAIL>
   ```
   EOF
   )"
   ```

   Follow the repo's PR-description conventions.

3. **Capture the PR number** from `gh`'s output (it prints the URL on the last line). Extract the number from `https://github.com/<owner>/<repo>/pull/<N>`. Call it `PR_NUM`.

## Step 7 — Stamp the plan group with the PR number

Per the plan-lifecycle convention: every plans file of the effort must carry the PR number so `reap-plans` can archive the group after merge. Stamping is **per slug group** — the design doc and the implementation plan share a `slug` and BOTH get `pr: <N>`. Use the dedicated `stamp-plans` script (this plugin ships it in `bin/`; it must be on PATH):

1. **Has frontmatter** (first line is exactly `---`, closed by a later `---`) — run:
   ```bash
   stamp-plans -f "$PLAN_PATH" <PR_NUM>
   ```
   It reads the slug from `PLAN_PATH`, finds every sibling file with that slug, and sets `pr: <PR_NUM>` (bare YAML integer — no quotes, no `#`) in each one's frontmatter. It reports each stamped file; on a non-zero exit, surface the error and the files it did report — it stamps one file at a time, so earlier ones may already carry the number — and don't hand-edit around it. Do **not** touch `status` — leave whatever the plan carries (this command never edits the plan beyond `pr:`; `merged` is owned by `reap-plans`). Do not add a body `PR: #<N>` line — frontmatter is authoritative.
2. **No frontmatter** — stop: "Plan has no frontmatter — add it per the `plan-frontmatter` skill, then stamp with `stamp-plans -f <plan> <PR_NUM>`."
3. If the plans dir is gitignored (the default `local/` convention), the stamp needs no commit — `reap-plans` reads it from the filesystem in any worktree. If your plans dir is tracked in git, commit the stamped file(s) to the branch instead.

## Step 7a — Settle the follow-ups

The PR body is the only record of the follow-ups, and nothing prompts the
user to read them after the merge. So ask now, while the user still has the
run in mind.

**List.** Number the items: every `FOLLOWUPS` entry, then every
`ADR_IMPACTS` entry. An ADR impact is an item because changing a settled ADR
needs a plan of its own. An entry that already ends in ` → <issue ref>` is
settled: leave it out. If no item is left, skip the rest of this step.
Propose one action for each item:

- **Issue:** open an issue for it. Propose it for an `other repo` item (the
  issue goes to that repo), for an ADR impact, and for a `look` item that
  describes a defect or work to do.
- **Leave:** keep the entry in the PR body for the reviewers. Propose it for
  a `live test` item, a `plan` item, and a `look` item that is a question.
- **Fix:** fix it in this PR. Offer it only for a `look` item in this repo,
  and never propose it: the run already fixed what it could fix safely.
- **Drop:** remove the entry. Never propose it, and never offer it for an
  ADR impact: its entry is a ruling, which stays in the PR body.

Print the list:

```
Follow-ups of #<PR_NUM>:
1. [look] <one-liner>          → issue in <owner/repo>
2. [other repo] <one-liner>    → issue in <owner/repo>
3. [live test] <one-liner>     → leave
4. [ADR impact] <one-liner>    → issue in <owner/repo>
```

**Ask.** Use `AskUserQuestion` (header "Follow-ups"): "What should happen to
these <n> follow-ups?" with the options "Apply as listed (Recommended)",
"Decide one by one" and "Leave all".

- **Decide one by one:** ask one question per item, at most four questions
  in a call. An item's options are the actions that apply to it, the proposed
  one first.
- **A reply through Other** is a change to the list: apply it, print the list
  again and ask again.
- **No answer:** if no user is attached to the run, or the user gives no
  answer, leave every item.

**Act.**

Take the items marked issue one at a time:

1. **Issue.** Write the one-liner to a title file and the body to a body
   file, then run
   `gh issue create -R <owner/repo> --title "$(cat <title file>)" --body-file <body file>`.
   The files keep backticks and `$` in the text away from the shell. The
   body is the item in full, then `Found while working on <PR URL>.` It is
   public-facing: no plans-dir paths. If the item's repo does not resolve to
   an `owner/repo`, or the command fails, leave the item and say so in the
   report.
2. **Body.** Right after each issue is created, link it in the body, so a
   run that stops part-way never leaves an issue that the body does not
   name. Write the body as it is now to a file
   (`gh pr view <PR_NUM> --json body -q .body > <file>`), append
   ` → <issue ref>` to the item's entry (`#N` for this repo,
   `owner/repo#N` for another; for an ADR impact the entry is its bullet
   under `## Rulings`), and run `gh pr edit <PR_NUM> --body-file <file>`.
   If the edit fails, name the issue and its entry in the report, so the
   user can link it by hand.

Then remove the dropped entries in one more edit the same way: each dropped
entry, then a group label with no bullets left, then the `## Follow-ups`
heading when no entry is left.

Keep the items marked fix as `FIX_ITEMS`. Step 8 prints the command that fixes them.

## Step 8 — Report

Print one final message to chat:

```
Plan executed: <basename of PLAN_PATH>
PR: <PR URL> (#<PR_NUM>, draft)
$TEST_CMD: passed
$LINT_CMD: passed
Plan stamped with PR number.
Follow-ups: <n>: <a> issues (<refs>), <b> to fix, <c> dropped, <d> left in the PR body   # or "Follow-ups: none"
ADR impact: ADR-<NNNN> <how>          # one line per ADR_IMPACTS entry; omit when none
```

That's the entire output. No JSON sidecar, no aggregation.

When `FIX_ITEMS` is not empty, add one line to the report for the user to
run: `/plan-lifecycle:pr-fix <PR_NUM> Fix these Follow-ups entries: <the
one-liners of FIX_ITEMS>`. This command does not run it: `/pr-fix` posts
thread replies and, on a stack, `/restack` pushes with
`--force-with-lease`, which the Hard rules below forbid here. `/pr-fix`
fixes the entries, verifies, pushes and removes them from the body.

## Stacked execution (replaces Steps 4–7 when SLICES is non-empty)

Execute the plan slice-by-slice: one draft PR per slice, each based on the
previous slice's branch, each independently green. The execution skill chosen
in Step 3 is reused for every slice.

### S1 — Derive branch names

1. **Stack prefix.** `PREFIX` is the first letter of each word of the plan
   slug, capped at 3 letters (`on-demand-mode` → `odm`, `replica-drift` →
   `rd`). No confirmation: S1.3 prints it in the branch table.
2. **Slice slugs.** For each slice, take the Conventional-Commits scope from
   `SLICE_TITLE` (`feat(api) — …` or `feat(api): …` → `api`). If the title
   has no scope, kebab-case the first two descriptive words after the colon.
   If two slices produce the same slug, append a disambiguating word from the
   title (`api` → `api-db`).
3. **Branch names:** `BRANCH[N] = <ns>/<PREFIX>-<N>-<slice-slug>`, where
   `<ns>` is the namespace segment of the worktree's current branch
   (`alice/on-demand-mode` -> `alice`); if the branch has no `/`, omit the
   namespace (`BRANCH[N] = <PREFIX>-<N>-<slice-slug>`). Print the
   full table (N, branch, PR title, base) before executing anything — this is
   the plan of record for the loop. Base of slice 1 is `$DEFAULT_BRANCH`; base of slice
   N>1 is `BRANCH[N-1]`.

### S2 — Resume check

For each slice N = 1..M in order, the slice is **already done** iff both:

- `git ls-remote --heads origin "BRANCH[N]"` returns a ref, and
- `gh pr list --head "BRANCH[N]" --state open --json number` returns a PR —
  record its number as `PR_NUM[N]`.

For each done slice, read `RULINGS[N]` and `FOLLOWUPS[N]` back from its PR
body's `## Rulings` and `## Follow-ups` sections (empty when absent; skip the
legend line, keeping each entry's label as written; an entry's
bold group label gives its group), so S3's
de-duplication and S5's follow-ups step see every slice, not only this run's.

Let `R` be the first slice that is not already done (R = M+1 if all are done;
skip straight to S5). If R > 1, run `git checkout "BRANCH[R-1]"` so slice R
branches off the right base. Never re-execute, rebase, or push a slice that
is already done.

### S3 — Per-slice loop (N = R..M)

1. **Branch** — created per the Hard rules' stacked-mode branch rule:
   - If `BRANCH[N]` already exists locally (this is a resume of a slice that
     failed mid-way), just `git checkout "BRANCH[N]"` — partial work from the
     failed run is preserved on it.
   - Otherwise: `git checkout -b "BRANCH[N]"` — from the worktree's current
     branch for N = 1 (the placeholder the worktree was created with; any
     pre-work on it carries over), or on top of BRANCH[N-1] for N > 1
     (checked out at this point).
   - After creating `BRANCH[1]`, tidy the placeholder: if it has no upstream
     (`git rev-parse --abbrev-ref "<placeholder>@{u}"` fails), run
     `git branch -d "<placeholder>"` — lowercase `-d` refuses unmerged work,
     so it only removes a placeholder fully contained in BRANCH[1]. If it
     has an upstream or `-d` refuses, leave it alone silently and continue.
2. **Execute the slice.** Invoke the Step 3 execution skill with `PLAN_PATH`
   and this scope instruction: "Execute ONLY the tasks under the heading
   `## PR <N>: <SLICE_TITLE>`. Tasks of earlier slices are already
   implemented on this branch. Do not implement anything from later slices.
   The branch may already contain partial work for this slice from an
   earlier failed run — verify per-task state before redoing steps. For
   the final whole-branch review use `<BASE_N>` as MERGE_BASE (the single
   base rev for `review-package`). Keep the plan's workspace
   (`.superpowers/sdd/<plan basename>/`, as `sdd-workspace` resolves it) after the final review unless this is slice
   <M> of <M>; earlier slices' parked findings live there. Start every `Ruling:`,
   `observation`, `minor (deferred)` and `parked` line you ledger for this
   slice, including on a re-run after a failed run, with `PR <N> · `
   (e.g. `PR <N> · Task 2.1: observation: …`); write your skill's other lines,
   such as the ledger's first line and `Task <N>: complete`, as your skill
   says. A ruling recorded beside a table row also gets a tagged `Ruling:`
   line of its own. A symbol this slice adds for a later slice to call is
   groundwork with a named user: keep it, and name no slice in the code.
   Return the lists with their tags."
   followed by `FINISH_INSTRUCTION`. `<BASE_N>` is `BRANCH[N-1]` for N > 1;
   for N = 1 it is the SHA printed by
   `git merge-base "origin/$DEFAULT_BRANCH" HEAD` — the local
   `$DEFAULT_BRANCH` may have moved past the branch's fork point, and
   `review-package` rejects a base that is not an ancestor. The tag is needed because on a
   resume an entry `/pr-fix` removed from a done slice's body is still in the
   ledger, so subtracting body entries alone would bring it back. The skill
   may return every slice's lines (its own lists are exhaustive), so keep only
   the returned entries that carry the `PR <N> · ` tag, and remove that tag
   wherever it appears; the subtraction below is a backstop. Set
   `RULINGS[N]` = the kept rulings, tags removed, minus every entry
   already in `RULINGS[1..N-1]`, and `FOLLOWUPS[N]` = the kept follow-ups, tags
   removed, minus every entry already in `FOLLOWUPS[1..N-1]`. Compare entries
   without their label: drop a leading `(auto)` or `(user)`, and a `(user)`
   right after `Ruling:`. Here labels stay as written: the skill's
   entries get theirs when the body is built, below. `ADR_IMPACTS` for S5 is the
   `ADR impact` entries of `RULINGS[1..M]`.
3. **Verify** — identical to Step 4 (`$TEST_CMD`, `$LINT_CMD`, halt-on-red),
   capturing `TEST_TAIL[N]` / `LINT_TAIL[N]`. On red, stop: "Slice <N>
   failed <check>. Slices 1..<N-1> are pushed and green; worktree preserved
   on <BRANCH[N]>. Fix and re-run /execute-plan — the resume check will skip
   completed slices."
4. **Commit leftovers** — identical to Step 5, commit message from
   `SLICE_TITLE`. Then run Step 5a's check with `$(git merge-base "<BASE_N>" HEAD)` as the base
   (a lower slice may have gained commits since this branch was cut) and
   act on its exit as Step 5a says, except that exit 1 stops with:
   "Slice <N> adds plan references:" followed by the printed lines, then
   "Slices 1..<N-1> are pushed; worktree preserved on <BRANCH[N]>. Fix and
   re-run /execute-plan."
5. **Push and open draft PR.** When any slice declares `CLOSES`, those
   declarations are the whole `Closes` set: slice N's body opens with one
   `Closes <ref>` per entry of `CLOSES[N]`, joined by `, ` (`Closes #12,
   Closes #13`), and a slice without one carries none. Otherwise the
   `Closes` line goes on the **tip slice only** (N = M) and only when
   `ISSUE_REF` is non-empty: under the squash cascade the tip merges last,
   so tip-merged ⇔ effort done — an earlier slice closing the root issue
   would close it prematurely. Slices N < M then carry no `Closes` line.

   ```bash
   git push -u origin "BRANCH[N]"
   gh pr create --draft --title "<SLICE_TITLE>" --base "<DEFAULT_BRANCH or BRANCH[N-1]>" --body "$(cat <<'EOF'
   Closes <ISSUE_REF>   # ← per CLOSES[N] when declared; else tip slice (N = M) only

   ## Summary

   <2–4 sentences describing what THIS slice changes and why it is
   independently shippable (e.g. "dark: no caller yet" / "behind flag") —
   written from the slice's actual diff; public-facing, no plans-dir
   references. For each symbol the slice adds with no production caller,
   name what will use it, as the plan says: the issue, or the later slice
   by its title (its PR number is not known yet)>

   ## Rulings

   <first the legend line, exactly: *Legend:* `(auto)` = the executor decided it without asking; `(user)` = the author decided it when asked. To accept an `(auto)` ruling, edit it to `(user)`.
   Then one bullet per entry in RULINGS[N] that the Step 6 filter keeps, as in Step 6: an entry the execution skill returns marked `(user)` keeps `(user)`; every other entry gets `(auto)`. A `(user)` mark right after the skill's `Ruling:` moves to the front of the bullet, with no second copy. A `(user)` anywhere else in the entry is part of the ruling's text. A process note that the filter moves joins FOLLOWUPS[N]. Omit the
   section (legend too) when the filter keeps no ruling>

   ## Follow-ups

   <the entries of FOLLOWUPS[N], grouped as in Step 6; omit the section
   when empty>

   ## Stack

   (filled in after the last slice)

   ## Verification

   ### Tests (`$TEST_CMD`)
   ```
   <TEST_TAIL[N]>
   ```

   ### Lint (`$LINT_CMD`)
   ```
   <LINT_TAIL[N]>
   ```
   EOF
   )"
   ```

   Capture `PR_NUM[N]` from the printed URL. Same rules as Step 6: no
   force-push; a rejected push stops the command.

### S4 — Cross-link the stack

After the last slice's PR exists, link the PRs into a GitHub native stack so
`/pr-fix` and `/restack` read stack membership from GitHub and GitHub enforces
merge order:

```bash
REPO_URL="$(gh repo view --json url -q .url)"
gh stack link "$REPO_URL/pull/<PR_NUM[1]>" "$REPO_URL/pull/<PR_NUM[2]>" ... "$REPO_URL/pull/<PR_NUM[M]>"
STACK_NUM="$(gh api repos/{owner}/{repo}/pulls/<PR_NUM[1]> --jq '.stack.number // empty')"
```

Pass PR URLs, never bare numbers or branch names: `gh stack link` takes a
number that isn't an existing PR as a branch name, and a branch argument
makes it push and open a PR. A URL is always resolved as a PR, so a bad
`PR_NUM` fails the link instead. Never pass `--open` (the PRs stay drafts).
It needs no local `gh stack` tracking, and on a resumed run it adds missing
PRs to the existing stack. If `link` succeeded but `STACK_NUM` is empty, wait
a few seconds and query again — a new stack may not be readable yet. Once
`STACK_NUM` is non-empty, and not before, set
`STACK_URL="$REPO_URL/stack/$STACK_NUM"`. If
`gh stack` is not installed, `link` fails, or `STACK_NUM` is still empty, say
so in one line and continue without a native stack.

Then update every stack PR body via `gh pr edit <PR_NUM[N]> --body-file <file>`,
replacing only its `## Stack` section and preserving Summary, Rulings,
Follow-ups, and Verification untouched. Build the file from the body as it
is now (`gh pr view <PR_NUM[N]> --json body -q .body > <file>`), not as this
run wrote it: on a resumed run `/pr-fix` may have removed Follow-ups entries
since, and a file keeps the body's backticks and `$` away from the shell.
Before the edit, `diff --strip-trailing-cr` the fetched body and the new
file; if lines outside the `## Stack` section (any heading starting
`## Stack`) differ, skip that PR and say so in the report:

- **Native stack linked** — no table (the stack UI is authoritative and a
  hand-kept table drifts):

  ```markdown
  ## Stack

  Part <N> of <M> in [stack #<STACK_NUM>](<STACK_URL>).
  ```

- **No native stack** — the full table:

  ```markdown
  ## Stack (part <N> of <M>)

  | PR | Slice | Base |
  |----|-------|------|
  | #<PR_NUM[1]> | <slice 1 title> | <DEFAULT_BRANCH> |
  | #<PR_NUM[2]> | <slice 2 title> | <BRANCH[1]> |
  | ... | ... | ... |
  ```

`gh stack link` and these `gh pr edit` calls are the only sanctioned
mutations beyond PR creation, limited to PRs this run (or a resumed run of
the same stack) created.

### S5 — Stamp and report

Stamp the **tip PR only**, exactly per Step 7's procedure, with
`<PR_NUM[M]>` as the number (tip merges last under the squash cascade, so
tip-merged ⇔ whole stack merged; `reap-plans` unchanged).

Then settle the follow-ups per Step 7a over `FOLLOWUPS[1..M]` and the
`ADR_IMPACTS` of `RULINGS[1..M]` (done slices' entries were read back in S2).
Name each item's PR in the list, and edit the body of the PR that lists the
entry. When `FIX_ITEMS` is not empty, add the `/pr-fix` line to the final report
as Step 8 says, with the stack as the target: `STACK_URL` when it is set,
else the tip PR number.

Final report:

```
Stack opened (<M> draft PRs, native stack #<STACK_NUM> <STACK_URL>):   # or "no native stack"
#<PR_NUM[1]>  <slice 1 title>   base: <DEFAULT_BRANCH>  test/lint: passed
#<PR_NUM[2]>  <slice 2 title>   base: <BRANCH[1]>   test/lint: passed
...
Plan stamped with tip PR #<PR_NUM[M]>.
Follow-ups: <n>: <a> issues (<refs>), <b> to fix, <c> dropped, <d> left in the PR bodies   # or "Follow-ups: none"
ADR impact: ADR-<NNNN> <how>          # one line per ADR_IMPACTS entry; omit when none
Merging is a cascade: after each squash-merge, run /restack in this
worktree — it rebases the surviving branches, verifies the tip, and
retargets the next PR to `$DEFAULT_BRANCH`.
```

## Hard rules

- **Worktree only.** Refuse to run in the main checkout.
- **Never run on the default branch.** Pre-flight stops this.
- **Never push to the default branch.** Only pushes the current feature branch via `git push -u`.
- **No `--force` push, no `--force-with-lease`, no `--no-verify`.** Plain commits, plain pushes; the repo's conventions govern message format.
- **Halt-on-red.** Tests or lint red, or a Step 5a plan-reference hit, means stop. Do not fix forward, do not retry.
- **No GitHub mutations beyond `gh pr create --draft`, `gh pr view`/`gh pr list` (read-only), Step 7a's `gh issue create` for the items the user chose and its `gh pr edit` on this run's PR bodies, and — stacked mode only — the S4 `gh stack link` and `gh pr edit` on bodies of PRs this stack created.** No auto-merge, no comment posting, no thread resolution.
- **Plan file is read for execution but never rewritten except to stamp the PR number** (frontmatter `pr:` field). No content edits, and no new file in the plans dir.
- **Stop semantics:** print the indicated message and end the turn. Do not advance to subsequent steps.
- **Stacked mode:** slice branches are created only by the session
  running this command, which owns its dedicated worktree, never by a
  subagent it dispatches. Slice N's PR always bases on slice N−1's branch
  (slice 1 on `$DEFAULT_BRANCH`). Never open a PR for an unverified slice —
  halt-on-red halts the whole loop. Resume never rewrites already-pushed
  slices: no force-push, including on re-run.
- **PR bodies are public-facing** in both modes: no plans-dir paths,
  no personal-config references.
