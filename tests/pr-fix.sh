#!/usr/bin/env bash
# shellcheck disable=SC2016  # the strings below are Markdown, backticks and all
# pr-fix's simplify pointer keeps the contract its callers rely on.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
cmd="${PR_FIX_CMD:-$root/commands/pr-fix.md}"
loop="${PR_FIX_LOOP_CMD:-$root/commands/pr-fix-loop.md}"
hygiene="${DIFF_HYGIENE:-$root/references/diff-hygiene.md}"
readme="$root/README.md"
fail=0
# check DESC CMD... — run CMD; on failure print FAIL: DESC.
check() { local d="$1"; shift; if ! "$@"; then echo "FAIL: $d"; fail=1; fi; }
# paragraph — the Simplify before merge paragraph: from its bold lead to the line that starts "Close the summary block".
paragraph() { awk '/^\*\*Simplify before merge\.\*\*/ { on = 1 } on && /^Close the summary block/ { exit } on' "$cmd"; }

para="$(paragraph)"
para="${para//$'\n'/ }"
looptxt="$(tr '\n' ' ' <"$loop" | tr -s ' ')"
check "(a) the summary template has a Simplify before merge section" grep -qxF '### Simplify before merge' "$cmd"
check "(a) a paragraph explains the section" [ -n "$para" ]
check "(b) only on the user's own PR" grep -qF 'only on the user'"'"'s own PR' <<<"$para"
check "(b) only in a run that planned no code fix" grep -qF 'planned no code fix: no Actionable, Self-note, Nit or inline Pre-existing row' <<<"$para"
check "(c) silent unless one thing has a file:line" grep -qF 'Say nothing unless you can name at least one of these with `file:line`' <<<"$para"
check "(c) at most three lines per PR" grep -qF 'at most three lines per PR' <<<"$para"
check "(c) generated code, migrations, vendored files and tests are not judged" grep -qF 'Generated code, migrations, vendored files and tests are not judged' <<<"$para"
check "(d) the pointer names the /simplify command with free-text focus" grep -qF '/simplify <paths as free-text focus>' "$cmd"
check "(d) the old /simplify range form is gone" bash -c '! grep -qF -e "<base>...<head> -- <path>" "$1" "$2"' _ "$cmd" "$readme"
check "(c) it counts fix commits" grep -qF 'Fix commits: <n>' "$cmd"
check "(c) it reads the owning slice's head in stack mode" grep -qF 'git show origin/<slice branch>:<path>' <<<"$para"
check "(c) the closing line says to commit and push the /simplify changes" grep -qF 'commit and push the `/simplify` changes' <<<"$para"
check "(d) stack mode says the slices above need a restack" grep -qF 'slices above need a restack' <<<"$para"
check "(d) the section closes with one review-stack line" grep -qF 'run `/plan-lifecycle:review-stack` once more' <<<"$para"
check "(b) it reads resolved threads too" grep -qF 'resolved ones included' <<<"$para"
check "(d) pr-fix never runs /simplify" grep -qF 'Do not run `/simplify`' <<<"$para"

check "(e) the loop adds the section in the clean round only" grep -qF 'is for the round you call clean' <<<"$looptxt"
check "(e) the loop's final summary repeats it" grep -qF 'The final summary repeats it' <<<"$looptxt"
check "(e) held rows do not block the section" grep -qF 'Held rows do not block it' <<<"$looptxt"
check "(e) the cap case judges the section after round 3" grep -qF 'has no findings beyond nits, judge the `### Simplify before merge` section then' <<<"$looptxt"
check "(e) a pointer never makes a round not clean" grep -qF 'A pointer is never a finding' <<<"$looptxt"

check "(f) diff-hygiene has rule 3, reuse before a new helper" grep -qE '^3\. \*\*Before a new helper, search for an existing one' "$hygiene"
check "(f) README lists the reuse rule" grep -qF 'a new helper reuses an existing one' "$readme"
check "(f) README says /pr-fix can point at /simplify" grep -qF 'points at `/simplify`' "$readme"

[ "$fail" -eq 0 ] && echo "pr-fix: all checks passed"
exit "$fail"
