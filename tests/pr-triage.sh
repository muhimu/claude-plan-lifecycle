#!/usr/bin/env bash
# shellcheck disable=SC2016  # the strings below are Markdown, backticks and all
# pr-triage's brief keeps the contract its callers rely on.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
brief="$root/references/pr-triage-brief.md"
fail=0
# check DESC CMD... — run CMD; on failure print FAIL: DESC.
check() { local d="$1"; shift; if ! "$@"; then echo "FAIL: $d"; fail=1; fi; }
# shellcheck disable=SC2329  # runs through check
not() { ! "$@"; }

# (a) rulings no human made: listed, not settled, and no outcome of their own
check "(a) the template has an Auto rulings section" grep -qx '## Auto rulings' "$brief"
check "(a) Auto rulings sits after For a human" awk '/^## For a human$/{a=NR} /^## Auto rulings$/{b=NR} END{exit !(a && b && a<b)}' "$brief"
check "(a) it is left out when there are none" grep -qF 'Leave it out when there are none.' "$brief"
check "(a) an unlabelled ruling is shown as unlabelled and treated as (auto)" grep -qF 'treated as `(auto)`' "$brief"
check "(a) step g may question an (auto) ruling" grep -qF 'its choice may be' "$brief"
check "(a) only a (user) ruling is settled" grep -qF 'a `(user)` ruling or a known gap' "$brief"
check "(a) Auto rulings is rebuilt every run, never carried" grep -qF 'rebuild `## Auto rulings` from the current PR description' "$brief"
check "(a) an (auto) ruling alone changes no outcome" grep -qF 'ruling alone changes no outcome' "$brief"
check "(a) one in a Decisions area is also a decision" grep -qF 'is also a decision in For a human' "$brief"
check "(a) the label is the bullet's first token" grep -qF "A ruling's label is the first token" "$brief"
check "(a) the other area does not count for a ruling" grep -qF 'except its `other` area' "$brief"
check "(a) a ruling's For a human decision is never carried" grep -qF 'human decisions that come from a ruling (step g)' "$brief"
check "(r) a failed claim alone does not make risk high" grep -qF 'A failed claim does not raise the risk to high on its own' "$brief"
check "(r) a small change with a failed claim is medium" grep -qF 'small change with a failed claim about behaviour' "$brief"
check "(r) a failed claim is not always a finding" not grep -qF 'claim is a finding and sets the outcome' "$brief"
check "(r) the high bullet no longer lists a failed claim" not grep -qF 'behaviour failed, key claims' "$brief"
check "(a) the old blanket rule is gone" not grep -qF "Never argue with the ruling's choice." "$brief"

exit "$fail"
