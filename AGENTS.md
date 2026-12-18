# CubeTerm

Use `bash Packaging/test.sh` for the complete suite, plus checks specific to the change. Review the working tree and the exact staged diff, run `git diff --cached --check`, and keep secrets, private hostnames, credentials, and local build products out of commits. Never bypass the pre-push hook or force a push.

## Maintainer checkout

On the maintainer's Mac, the local Git setting `cubeterm.publishUpdates=true` records the owner's opt-in to the commit-and-push-iteration workflow. Other clones do not inherit this permission. Honor any instruction to keep a change local.

For an authorized update on main, first verify that origin is the official goliathgear/cubeterm GitHub repository, main tracks origin/main, and the checkout has no unrelated outgoing work. Commit only the tested changes. Fetch and inspect all outgoing commits. Run `bash Packaging/push.sh` to fast-forward GitHub and the configured backup. Verify the remote revisions, check local status and report the commit and tests. If a check fails, the histories diverge or the destination is unclear, preserve the work and report what is pending.

## Releases

Source changes alone do not authorize publication of binaries. Only for a requested release, follow [Packaging/README.md](Packaging/README.md) on the signing Mac. Preview with `python3 Packaging/publish.py X.Y.Z`, then use `--publish`. Do not manually bump versions. Use `--resume` for the same interrupted release. Verify the GitHub release tag, public downloads, Pages site, signed update feed, and backup. Report the links and commit.
