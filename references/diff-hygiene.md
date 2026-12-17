# Diff hygiene

Rules for the code a branch adds or changes. `/execute-plan` gives this file
to its execution skill, whose reviews treat a violation on the branch's code
as a Minor finding, and `bin/check-plan-refs` greps the branch's added lines
for the plan-reference pattern below before the PR opens.

Plans are scratch: `reap-plans` archives them once the PR merges. Code must
make sense without them. The rules cover code and its comments, not Markdown,
ADRs or PR bodies.

## Rules

1. **No reference to a plan, task, phase, slice or PR ordinal** in code or
   comments: not `see PR 1 plan §Goals`, `PR 2's recovery`, `new in Phase 3`,
   `(Task 3)`, `wired in a follow-up`. An issue number (`#123`,
   `org/repo#123`) is fine. Say what the code relies on, or point to the
   issue.
2. **A new symbol with no production caller names what will use it.**
   Groundwork is legitimate: a field, helper or package may land before its
   first caller. Something durable must name that caller: an issue number in
   the symbol's doc comment or in the PR body, an ADR, or a later slice of
   the same stack (named in the PR body, never in code, by rule 1). A symbol
   nobody can name a user for is removed. Tests are not production callers.
3. **Before a new helper, search for an existing one.** If the codebase
   already has a function that does the same thing, use it. Add a new helper
   only when none fits, and say in the PR body why the existing one does not.

## Plan-reference pattern

Rule 1, as a POSIX extended regular expression (`grep -E`, case-sensitive).
`bin/check-plan-refs` reads the first line of the block below; keep the
pattern on that one line. It matches `PR 2`, `Phase 3`, `Slice 2`,
`Task 1.2`, `plan §`, `next PR`, `later PRs` and their kin, and
`in a follow-up` at the end of a sentence. It misses `#123`, `PR #123` (a
real PR, cited like an issue), `PR3`, lowercase `phase 2`, `query plan`,
`this slice`, `in a follow-up request`, and `this PR`, which CI workflows
use for the PR being built.

The check skips Markdown files (`.md`, `.mdx`, `.markdown`, any case) and
the plans dir; other docs, such as `.rst` or `.adoc` ADRs, are checked. It
skips a line whose text the diff also removes, since a moved or re-indented
line is not new. A line that matches but is not a plan reference (a test
fixture, a string literal, vendored code) passes when it carries
`plan-refs: ok`, usually in a trailing comment.

```text
(^|[^[:alnum:]_])((PR|Phase|Slice|Task) [0-9]|[Pp]lan §|(next|previous|later|earlier|follow[- ]up|future|subsequent|upcoming|separate) PRs?([^[:alnum:]]|$)|in a (follow-up|later|future) (PR|change|slice)|in a follow-up *([^[:alnum:] _-]|$))
```
