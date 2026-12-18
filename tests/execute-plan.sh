#!/usr/bin/env bash
# shellcheck disable=SC2016  # the strings below are Markdown, backticks and all
# execute-plan's command text keeps the contract its callers rely on.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
cmd="$root/commands/execute-plan.md"
fail=0
# check DESC CMD... — run CMD; on failure print FAIL: DESC.
check() { local d="$1"; shift; if ! "$@"; then echo "FAIL: $d"; fail=1; fi; }

legend='*Legend:* `(auto)` = the executor decided it without asking; `(user)` = the author decided it when asked. To accept an `(auto)` ruling, edit it to `(user)`.'
rule='an entry the execution skill returns marked `(user)` keeps `(user)`; every other entry gets `(auto)`'

# (a) every ruling carries a label, in single-PR and stacked bodies
check "(a) the legend line appears in both bodies" [ "$(grep -cF -- "$legend" "$cmd")" -eq 2 ]
check "(a) the assignment rule appears in both bodies" [ "$(grep -cF -- "$rule" "$cmd")" -eq 2 ]
check "(a) a ruling bullet starts with its label" grep -qF -- '- (auto) <ruling>' "$cmd"

check "(a) a returned (user) mark moves to the front" [ "$(grep -cF -- 'moves to the front of the bullet, with no second copy' "$cmd")" -eq 2 ]

# (b) a stack's read-back and de-duplication keep the label
check "(a) only a (user) mark right after Ruling: moves" [ "$(grep -cF -- "right after the skill's \`Ruling:\` moves to the front" "$cmd")" -eq 2 ]
check "(b) de-duplication ignores a mid-entry (user) mark" grep -qF 'and a `(user)`' "$cmd"
check "(b) read-back keeps the label" grep -qF 'keeping each entry'"'"'s label as written' "$cmd"
check "(b) de-duplication keeps the label" grep -qF 'labels stay as written' "$cmd"

exit "$fail"
