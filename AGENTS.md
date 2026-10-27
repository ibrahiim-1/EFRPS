# EFRPS project guidance

The Git root contains the application in `EFRPS/`. Use
`EFRPS/ai/runtime/` as the canonical Python runtime; sibling extract/copy
folders are not the application source.

## Milestone checkpoints

The user requires a checkpoint and local Git commit after every completed
small or large milestone. This is standing authorization to commit the
completed milestone and push each milestone commit to the configured GitHub
remote/branch; separate commit or ordinary push confirmation is not required.

- Record the completed behavior, focused verification, manual results,
  remaining limitations, and next boundary in the relevant project docs.
- Distinguish automated/mocked, live emulator, screenshot-supported, and
  user-reported evidence. Do not claim unperformed checks passed.
- Run checks appropriate to actual changes. Reuse unchanged evidence and
  do not rerun suites or rebuild solely to create a checkpoint.
- Inspect status and staged diff. Stage only the milestone's explicit file
  paths and run `git diff --cached --check` before committing.
- Preserve unrelated modifications, deletions, untracked files, running
  services, and saved emulator state. Do not reset, clean, or stash everything.
- Exclude credentials, tokens, proofs, generated APKs, logs, and emulator
  exports from commits. Synthetic test fixtures remain allowed.
- Before pushing, inspect the outgoing commit range for excluded content and
  preserve unrelated local work. Use an ordinary fast-forward push; do not
  force-push or rewrite history. Verify the remote branch matches the intended
  commit. If pushing fails, report that the checkpoint remains local.
- Report the commit hash, push result, scope, evidence, and remaining boundary.
- After completing a task or checkpoint, proactively explain the next
  concrete task, its purpose, and the immediate steps in simple Roman Urdu.
  Do not wait for the user to ask "next"; distinguish planned from completed work.
- Commit/push authorization does not authorize deployment, billing/IAM
  changes, credential access, FCM sends, or other external operations.
  Follow the user's current authorization for those actions.

The user performs browser and phone UI checks manually. Explain manual
steps in simple Roman Urdu when continuing that workflow.
