#!/usr/bin/env bash
# shellcheck disable=SC2016  # the strings below are Markdown, backticks and all
# pr-fix's command text keeps the contract its callers rely on.
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
cmd="$root/commands/pr-fix.md"
fail=0
# check DESC CMD... — run CMD; on failure print FAIL: DESC.
check() { local d="$1"; shift; if ! "$@"; then echo "FAIL: $d"; fail=1; fi; }
# shellcheck disable=SC2329  # runs through check
not() { ! "$@"; }
# section HEADING — the lines of "## HEADING" up to the next "## " heading.
section() { awk -v h="## $1" '$0 == h { on = 1; next } on && /^## / { exit } on' "$cmd"; }

# Resolving review-stack threads: the one sanctioned thread resolution
rules="$(section 'Hard rules')"
check "Hard rules allow Step 4c's thread resolves" grep -qF "except thread replies, Step 4c's thread resolves" <<<"$rules"
check "Hard rules limit resolution to review-stack threads this command fixed" grep -qF 'The one sanctioned thread resolution is Step 4c'"'"'s `resolveReviewThread` on a `review-stack` thread this command fixed' <<<"$rules"
check "Hard rules no longer ban all thread resolution" not grep -qF 'no thread resolution' <<<"$rules"

# Step 4c: when a thread is resolved
check "4c resolves only a thread whose first comment has the marker" grep -qF 'its first comment carries `<!-- plan-lifecycle:review-stack -->`' "$cmd"
check "4c needs the thread to be open" grep -qF 'it is still open (`isResolved` false)' "$cmd"
check "4c needs a Fixed in reply from the user's login" grep -qF 'a `Fixed in <sha>` reply from the user'"'"'s own login' "$cmd"
check "4c checks the fix is in the pushed head" grep -qF 'git merge-base --is-ancestor <sha> <headRefOid>' "$cmd"
check "4c reads the head again after the last push" grep -qF '`headRefOid` read again after the last push and restack' "$cmd"
check "4c resolves with resolveReviewThread" grep -qF 'resolveReviewThread(input:{threadId:$id})' "$cmd"

# Step 4c: what stays open, and what a failed resolve does
check "4c lists the threads that stay open" grep -qF 'Leave open a thread that has no such `Fixed in` reply and has a Pushback,' "$cmd"
check "an earlier Fixed in reply goes straight to the resolve" grep -qF 'Do not bucket it or reply to it again' "$cmd"
check "4c leaves human-reviewer threads to the user" grep -qF 'every thread of a human' "$cmd"
check "4c keeps a failed resolve as a failed row" grep -qF 'If a resolve fails, keep its row as' "$cmd"

# Summary
check "summary has a Resolved threads section" grep -qx '### Resolved threads' "$cmd"
check "summary counts resolved threads and those from an earlier run" grep -qF -- '- resolved: <n> review-stack threads (<k> fixed in an earlier run)' "$cmd"
check "summary lists failed resolves" grep -qF -- '- failed: <file:line> [<reviewer>]: <error>' "$cmd"

exit "$fail"
