---
description: Run /pr-fix in an autonomous loop — apply fixes, push, wait for the automated review workflow to post a new review, repeat until the review is clean or 3 rounds have run. Accepts a PR or stack number or URL.
argument-hint: "[PR or stack number or URL — optional, auto-detects from the current branch or this session's PRs] [free-text guidance, passed through to pr-fix]"
---

# PR Fix Loop

Drive `/plan-lifecycle:pr-fix` rounds autonomously until the PR review is clean. This command only sets up the loop — do not run pr-fix directly from here.

If the first token of `$ARGUMENTS` is not a PR target (a number, PR or stack URL or `OWNER/REPO#N`), resolve one now with `"${CLAUDE_PLUGIN_ROOT}/bin/resolve-target" target --command pr-fix-loop --needs head --pushes --moves -- '<first token>'` — adding, before the `--`, one `--candidate OWNER/REPO#N` for each PR this conversation opened or worked on, in any repo, most recent first, and `--checkout <path>` for each checkout of another repo the session used; on `stop` or `ask` do what the JSON's `message` says — and put its `target` (`OWNER/REPO#N`) in front of `$ARGUMENTS` — whether it came from the current branch or the session — so every round targets the same PR: a stack round can leave a different branch checked out, and later rounds never ask again.

Invoke the `loop` skill via the `Skill` tool now, with **no interval** (self-paced), passing exactly this prompt as its args (with `$ARGUMENTS` substituted):

```
/plan-lifecycle:pr-fix $ARGUMENTS — run autonomously:

- Don't wait for my approval on the plan table. Apply your recommended bucket for
  each item — my guidance in the arguments above takes precedence over your own
  classification and holds for every round. A self-note the verifier
  rejected stays a Self-note and is fixed; list it with its `rejected:`
  evidence in the summary so I can revert it. A row marked `(follow-up: …)`
  is held unless my guidance names its entry: no fix, no reply. It stays in
  the round summary's `### Follow-ups` list as `⚠ raised by …`, carried
  through every round; a later comment restating it joins that line. This overrides
  the restatement rule below. Every
  Pre-existing row is held too, unless my guidance names its route, because
  no route is taken without me: no code change, no reply. A row whose route
  my guidance names takes that route. A later comment
  restating a held Pre-existing row joins that row, with no reply. This too
  overrides the restatement rule below. Held rows are left
  out of the clean/stop judgment, so a round with only pre-existing and nit
  findings is clean. The final summary repeats the full list of held rows,
  each Pre-existing row with its recommended route, and every
  `also seen, not fixed` instance. Carry each round's
  `### Fix at the source` drafts to the final summary, merged by defect
  class. Like pr-fix, never apply them: they stay drafts for me. Reply in bot and my own threads
  as pr-fix's Step 4c says; replies to human reviewers stay as drafts in the
  summary — don't post them, and don't ask me about them: end the round on
  the summary. All of pr-fix's hard rules still apply (no other
  GitHub mutations, no force push, no auto-merge).
- The `### Simplify before merge` section is for the round you call clean, so
  leave it out of every other round's summary. In that round, add it as
  pr-fix describes. Held rows do not block it: the loop calls that round
  clean. The final summary repeats it. A pointer is never a
  finding: it does not make a round count as not clean and it does not
  start another round.
- Stacked PRs: under this loop /restack aborts where its push gate would
  ask (its Step 5.2). That, or any other /restack stop (genuine conflict,
  red tip, lease failure), ends the loop; report it.
- After pushing, wait for the repo's automated review workflow (e.g. claude-review)
  to post NEW feedback before starting the next round. It may arrive as a plain PR
  comment, not a review — poll `gh pr view <N> -R OWNER/REPO --json comments,reviews` (the pinned PR's repo) and only
  proceed once the workflow has posted something with a timestamp later than your
  push. Also wait until every run of the review workflow in
  `gh run list -R OWNER/REPO --commit <head sha> -L 100 --json status,workflowName` has status
  `completed`, for each PR you pushed or restacked and each whose body Step 4d edited
  (that edit can start a second review run on the same head). If the review workflow
  also runs on an event that records another commit (`issue_comment`, `workflow_dispatch`),
  wait as well on its runs created since the push
  (`gh run list -R OWNER/REPO --workflow <its name> --created ">=<push time>" --json status`). If one is still not completed 30 minutes after
  the push, stop as for a missing review. Then take all feedback newer than the push
  as one round.
  Ignore every review and comment whose author is you
  (`gh api user --jq .login`): your Step 4c replies show up under `reviews`
  too, as COMMENTED reviews dated after the push. In stack mode, wait on EVERY PR whose branch was pushed or restacked this
  round — a restack retriggers CI and review on the slices above. Never re-process
  feedback you already handled in an earlier round. Feedback on a PR other than
  the pinned one is not this loop's to fix: list it in the round summary as
  `#<M>: <one line on what it reports> — run /plan-lifecycle:pr-fix <M>` and leave it out of the
  clean/stop judgment.
- Automated reviewers almost always find *something* — before classifying, judge
  whether the new feedback is substantive at all. Raise the bar each round: from
  round 2, only clear correctness, security, or data-loss issues count as
  actionable; taste-level nits, restatements of earlier feedback, and
  churn-for-churn's-sake get a drafted pushback reply instead of a code change.
- Track the round number across iterations. Stop the loop and notify me when:
  - a round produces no substantive actionable items (review is effectively
    clean — nit-only rounds count as clean), or
  - 3 rounds have completed, or
  - no new review has appeared, or a review run is still not completed, 30+
    minutes after a push (workflow likely
    missing or stuck — report what you observed).
  After round 3's push, wait for its review once more, as between rounds.
  Verify the new feedback as pr-fix's Step 2 says, but do not fix it or
  reply to it. When the review has no findings beyond nits, judge the
  `### Simplify before merge` section then, as pr-fix describes, and put it
  in the final summary. When substantive findings are still open, do not only say
  that the cap was hit. List the open findings. When they sit in one area
  or are one class of defect, say that the approach there may be the
  problem, and name the area.
- When the loop stops clean on a draft PR, read the review workflow's
  `on.pull_request.types`. If they include `ready_for_review`, say in the
  final summary that marking the PR ready starts a new review run on the
  same commit, so I should run /plan-lifecycle:pr-fix-loop again after I
  mark it ready.
```

While waiting for the review workflow, pace wakeups to how long the workflow usually takes to run — don't poll every minute.
