---
name: plan-frontmatter
description: Use when writing any implementation plan or design doc to the repo's plans dir — defines the YAML frontmatter (title/slug/status/pr/issue) every plan must carry and the rule that a design and its implementation plan share one slug.
---

# Plan Frontmatter

Every plan or design doc written to the plans dir (resolved per the plans-dir
convention: `PLANS_DIR` env, else `git config plans.dir`, else default
`local/plans/`) starts with YAML frontmatter:

```yaml
---
title: <human-readable name of the effort>
slug: <kebab-case key, SHARED across all files of one effort>
issue: <root issue — bare number for same-repo, org/repo#N for cross-repo>
status: draft
pr:
---
```

## Fields

- **title** — human-readable name. Informational only; no tooling reads it.
- **slug** — the grouping key. A design doc and its implementation plan (and any
  follow-up docs) for the SAME unit of work carry the SAME slug. `reap-plans`
  groups files by slug and reaps a whole group together. Pick the slug once
  (kebab-case, e.g. `split-state-enum`) and reuse it verbatim on every related
  file. A `-followups.md` stub that an earlier version of `/execute-plan`
  wrote carries its parent's `slug`, `issue` and `pr` too, so `reap-plans`
  moves it with its parent and names it.
- **issue** — the root issue the effort addresses. Bare number (`issue: 3178`)
  for an issue in the same repo; `org/repo#N` form for cross-repo. Shared
  across the slug group like `title`. Leave empty (`issue:`) only when the
  work genuinely traces to no issue. When set, two things follow:
  1. The plan body's header block states the root issue with a one-line
     mechanism summary — a reader must not need to open GitHub to know what
     problem the plan solves.
  2. The PR that ships the plan MUST include `Closes #<N>` (or
     `Closes org/repo#N`) on the first line of its body, so the merge
     auto-closes the issue. For stacked PRs, ONLY the tip PR carries the
     `Closes` line — under the squash cascade the tip merges last, so
     tip-merged ⇔ effort done; an earlier slice must not close the issue
     prematurely. `/execute-plan` enforces this when it opens PRs. The
     exception is a stack whose slices finish separate issues: there each
     slice declares the issues it closes with a `PR N closes:` line (see PR
     slicing), and `issue:` is the one the tip closes.
- **status** — one of `draft` | `merged` | `abandoned`. A bare plain scalar —
  no quotes (`status: draft`, not `status: "draft"`). It records only how a
  plan ended: it stays `draft` from creation until `reap-plans` archives the
  plan. Whether work has started or a PR is open is not in `status`: read
  `pr:` and the PR's state on GitHub.
- **pr** — the PR number once a PR is opened, as a bare number (`pr: 2297`) — it
  is a YAML integer, so no quotes and no `#`. Leave empty (`pr:`, parses as null)
  until then. (`reap-plans` tolerates a stray quote or leading `#`, but the clean
  form is the bare number.) `/pr-triage` reads this field too. It finds the plan
  of a PR by the PR's own number, or else by the first slice above it that a
  plan names.

## Status ownership

| Value | You (Claude) set it | When |
|---|---|---|
| `draft` | yes | at plan creation |
| `merged` | **NO — never write this** | `reap-plans` owns it; it stamps `merged` just before archiving |
| `abandoned` | yes | only when the user says the work is dropped or superseded |

Never write `status: merged` yourself. That value is owned solely by
`reap-plans`, which sets it from GitHub merge state so it cannot drift.
Nothing else changes `status`: `/execute-plan` and `stamp-plans` write only
`pr:`, so a plan with an open PR still says `draft`. There is no
`in-progress` value; no script or command reads one.

## When to fill `pr`

Stamp `pr: <N>` as soon as the PR is opened (the PR is created at the end of
implementation, so the number does not exist until then). Stamping is **per
slug group**: every file sharing the slug — the design doc AND the
implementation plan — gets the number, so the whole group carries the join key
`reap-plans` uses to check merge state.

Don't hand-edit the frontmatter — run the dedicated `stamp-plans` script
(this plugin ships it in `bin/`; it must be on PATH):

```bash
stamp-plans -f <any-file-of-the-group.md> <pr-number>   # slug read from the file — use this
stamp-plans <pr-number>                                 # slug = branch name after the first '/'
stamp-plans -n ...                                      # dry run
```

The bare form only matches a plan whose `slug:` equals the branch name after its
first `/` — never on a stacked slice branch (`alice/odm-2-api`), and not when you
picked a different slug. Prefer `-f`.

It stamps `pr: <N>` as a bare YAML integer into every frontmatter-bearing
member of the slug group and errors if it finds none. It ends with a `hint:`
line when `reap-plans -n` finds plans in the plans dir that can be archived;
pass that on to the user. It moves nothing itself.

## PR slicing (stacked PRs)

Large plans ship as a stack of small PRs, not one big one. Slicing is decided
when WRITING the implementation plan — never carved post-hoc from a finished
branch. Reviewability is the goal: AI-generated code lives or dies by whether
a human can hold each diff in their head.

**Whether to slice — size only.** Slice into `## PR N:` groups when the plan
exceeds ~6 tasks or the estimated non-generated diff exceeds ~500 lines
(i.e. a single PR would be too big to review well). Layer count alone is
NEVER a reason to slice — in a layered backend almost any persisted field
touches api + db + service; a thin change touching many layers stays one PR.
The one exception: a plan that implements several issues (an epic's child
issues stacked in one plan) gives each issue one or more slices of its own,
so each issue closes on its own PR, then slices further by size.

**Where to cut — layer boundaries.** Once slicing is warranted, cut so each
slice is independently green and shippable, ordered dark → wire → activate:
dark api/db first, then service (API live, runtime-inert), then wiring, then
activation (behind a flag). Example stack: `feat(api)` dark schema/DAO →
`feat(service)` handling (API live, runtime-inert) → `feat(integration)`
wiring → `feat(routing)` activation behind a flag.

**Groundwork names its user.** A slice that adds something with no caller
in that slice (a dark field, a helper, a package) says in its task which
later slice or which issue will use it. The executor carries that into the
PR body, or as an issue number into the symbol's doc comment; code never
names a slice or PR ordinal (the plugin's `references/diff-hygiene.md`).

**Declaration format.** Group the implementation plan's tasks under slice
headings:

    ## PR 1: feat(api): proto, migration, entity, DAO (dark)
    ### Task 1.1 ...
    ### Task 1.2 ...
    ## PR 2: feat(deployer): service wiring (API live, runtime-inert)
    ### Task 2.1 ...

- Detection regex (used by `/execute-plan`): `^## PR ([0-9]+): (.+)$` —
  numbers consecutive from 1.
- Put no prose between a slice's last task and the next `## PR` heading, and
  number tasks `N.M`. SDD's `task-brief` cuts a task at the next `Task`
  heading, so the next slice's `## PR` heading line always ends a slice's
  last brief (harmless), and any prose before it would land there too. It
  matches the task ID as a whole string, so two slices that each had a
  `Task 1` would both land in one brief.
- The text after the first colon is the PR title **verbatim**, so it must be
  a strict Conventional-Commits title: `type(scope): description` — colon
  right after the type/scope, NEVER an em-dash (`feat(api) — …` fails
  semantic-PR-title CI like amannn/action-semantic-pull-request with "No
  release type found").
- Slices execute in heading order; each must leave the repo's test + lint
  verify commands green standalone on top of the previous slices.
- No task in slice N may depend on code written in slice N+1.
- When the slices finish separate issues (an epic's child issues stacked in
  one plan), declare which slice completes each issue in the plan header,
  before the first `## PR` heading — never under a slice heading, where it
  would land in the previous slice's last task brief:

      PR 1 closes: #12
      PR 2 closes: #13, #14

  `^PR ([0-9]+) closes: (.+)$` takes comma-separated `#N` or `org/repo#N`
  refs. Once any such line exists, `/execute-plan` closes exactly the
  declared issues, each on its slice's PR, instead of putting the
  frontmatter `issue` on the tip; the tip's line names that issue itself.
  Without these lines the tip-only rule holds.
- No `## PR N:` headings ⇒ `/execute-plan` runs its normal single-PR flow.
- Branches are named `<ns>/<prefix>-<N>-<slice-slug>` (`<ns>` = your branch
  namespace, prefix derived from the plan slug, slice slug from the heading's
  Conventional-Commits scope).

**Stamping a stack.** Stamp ONLY the tip (last) PR number into `pr:` — under
the squash-merge cascade the tip merges last, so tip-merged ⇔ whole stack
merged, and `reap-plans` needs no changes.

**Merge cascade — run `/restack`.** After PR K squash-merges to the default branch, run
`/restack` in the stack's worktree: it discovers the stack from GitHub,
cascade-rebases the surviving branches, verifies the tip (test + lint), force-with-lease pushes — asking first only when the rebase was not clean or rebased the bottom onto a moved trunk — and
retargets the new bottom PR to the default branch. Force-with-lease is sanctioned only
inside `/restack` after its push gate, or by hand via the manual
recipe below.

Manual recipe (reference — what `/restack` automates). After PR K
squash-merges to the default branch:

1. `git fetch origin`
2. `git rebase --onto origin/<default-branch> <old-base-branch> <branch-K+1>`
3. `gh pr edit <K+1> --base <default-branch>`
4. Push the rebased branch with `--force-with-lease`.
5. Repeat up the stack in order.

## Spec — what the executor reads

`superpowers:writing-plans` puts a `**Spec:**` line in every plan header and
`superpowers:subagent-driven-development` treats that spec as the binding
authority for every ruling it makes; a plan with no reachable spec gets all
its rulings marked provisional. So **`**Spec:**` must point at the design
doc sharing the slug** (path relative to the repo root or absolute — the
executor must be able to open it from the worktree). Never leave it as
placeholder text. No design doc ⇒ write `**Spec:** none — rulings are
provisional`.

(Do not put the slicing rules above into `## Global Constraints` — SDD hands
that section to per-task reviewers as spec values to check against a single
task's diff, and reviewers cannot verify cross-slice properties from one
diff. `/execute-plan` enforces the slice rules itself.)

## Relationship to writing-plans

This skill does not replace `superpowers:writing-plans` — it adds the
frontmatter block above the standard plan header and the `**Spec:**`
requirement above. Apply it whenever a plan or design doc is written,
after the plan body is drafted.

**Execution handoff.** A plan written under this plugin is executed by
`/execute-plan`. At `writing-plans`' execution handoff, do not offer
Native vs Subagent-driven. Ask only whether the plan captures what the user
wants. `/execute-plan` chooses the execution skill. A
`REQUIRED SUB-SKILL:` line that names exactly one of the two execution
skills pins it. When the user already asked for one of them, narrow that
line in the plan header to that skill.

After the user approves, when the session is in the main checkout or on the
default branch, `/execute-plan` cannot run there. It needs a worktree on a
branch named after the plan slug (`<ns>/<slug>`). Run `git fetch origin`
and base the branch on `origin/<default-branch>`, because the checkout's
HEAD can be another branch or a stale default branch.

- **When a tool that starts a Claude session in a worktree of its own is
  available** (which one, if any, depends on the user's setup): start a
  session on that branch, from that base. Brief it to run `link-plans` and
  then `/plan-lifecycle:execute-plan <absolute plan path>`. Such a tool
  creates the worktree itself and may not link the plans dir.
- **Otherwise** create the worktree and run `link-plans <worktree-path>`.
  Then give the user a handoff prompt (the `handoff-prompt` skill) for a
  fresh session there. Its "Start by" is
  `/plan-lifecycle:execute-plan <absolute plan path>` on the existing
  branch.

`link-plans` changes nothing when the link is already there. If it fails
because the worktree has a real directory where the link goes, stop and
tell the user. When the plans dir is tracked in git, `link-plans` links
nothing and the new worktree does not have the uncommitted plan. Move the
files of the plan's slug into the worktree's plans dir first, and pass that
path.
