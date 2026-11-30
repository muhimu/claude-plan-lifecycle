#!/usr/bin/env bash
# check-plan-refs reports added lines that cite a plan or PR sequence, with
# their file and line, and passes issue numbers, Markdown, the plans dir,
# removed lines and ordinary words like "query plan".
set -u
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
fail=0
# check DESC CMD... — run CMD; on failure print FAIL: DESC.
check() { local d="$1"; shift; if ! "$@"; then echo "FAIL: $d"; fail=1; fi; }
# hit LINE — the output has exactly this line.
# shellcheck disable=SC2329  # runs through check
hit() { grep -qxF -- "$1" "$tmp/out"; }
# none TEXT — no output line contains TEXT.
# shellcheck disable=SC2329  # runs through check
none() { ! grep -qF -- "$1" "$tmp/out"; }

repo="$tmp/repo"
mkdir -p "$repo/src" "$repo/docs/plans"
cd "$repo" || exit 1
git init -q
git config user.email t@example.com
git config user.name t
printf 'keep 1\n// see PR 1 plan §Goals\nkeep 3\n' > src/a.go
git add -A
git commit -qm base
base="$(git rev-parse HEAD)"

# Committed: the cited line above is removed, plan references and clean lines added.
cat > src/a.go <<'EOF'
keep 1
// PR 2's recovery path
keep 3
// new in Phase 3
// wired in a follow-up
// this PR does not introduce retries
// Task 2.1 adds the cache
// Slice 2 wires this
// retries per #123, see org/repo#45
// the query plan is cached
status := pod.Status.Phase
// copy this slice before sorting
// in a follow-up request the token is reused
// two-phase commit: phase 1 prepares
EOF
printf '// see PR 1 plan\n' > README.md
mkdir -p .github/workflows
printf '# CI has already built and tested this PR.\n' > .github/workflows/ci.yml
printf '// see PR 1 plan\n' > docs/plans/notes.txt
git add -A
git commit -qm change
# Uncommitted change to a tracked file counts too.
printf 'x := 1 // in a later PR\n' > src/b.go
git add src/b.go
git commit -qm b
printf 'x := 1 // in a later PR\ny := 2 // see the plan §Rollout\n' > src/b.go

"$root/bin/check-plan-refs" "$base" docs/plans > "$tmp/out" 2>&1
rc=$?
check "exit 1 on hits (got $rc)" [ "$rc" -eq 1 ]
check "PR ordinal, line 2" hit "src/a.go:2: // PR 2's recovery path"
check "Phase" hit "src/a.go:4: // new in Phase 3"
check "follow-up at sentence end" hit "src/a.go:5: // wired in a follow-up"
check "Task N.M" hit "src/a.go:7: // Task 2.1 adds the cache"
check "Slice N" hit "src/a.go:8: // Slice 2 wires this"
check "in a later PR (committed)" hit "src/b.go:1: x := 1 // in a later PR"
check "plan § (uncommitted)" hit "src/b.go:2: y := 2 // see the plan §Rollout"
check "this PR passes" none "this PR does not"
check "workflow this PR passes" none ".github"
check "issue numbers pass" none "#123"
check "query plan passes" none "query plan"
check "Status.Phase passes" none "Status.Phase"
check "this slice passes" none "this slice"
check "follow-up request passes" none "follow-up request"
check "lowercase phase passes" none "two-phase"
check "Markdown skipped" none "README.md"
check "plans dir skipped" none "docs/plans"
check "removed line skipped" none "PR 1 plan §Goals"
check "seven hits" [ "$(wc -l < "$tmp/out" | tr -d ' ')" -eq 7 ]

# Without the plans dir argument the plans-dir file is checked.
"$root/bin/check-plan-refs" "$base" > "$tmp/out" 2>&1
check "plans dir checked when not given" hit "docs/plans/notes.txt:1: // see PR 1 plan"

# Clean diff exits 0.
git checkout -q -- src/b.go
"$root/bin/check-plan-refs" HEAD > "$tmp/out" 2>&1
rc=$?
check "exit 0 with no hits (got $rc)" [ "$rc" -eq 0 ]

"$root/bin/check-plan-refs" no-such-ref > "$tmp/out" 2>&1
rc=$?
check "exit 2 on a bad base (got $rc)" [ "$rc" -eq 2 ]

[ "$fail" -eq 0 ] || { echo "check-plan-refs output:"; cat "$tmp/out"; }
exit "$fail"
