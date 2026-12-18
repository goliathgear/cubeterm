#!/bin/bash
# Push a reviewed main branch and keep the optional private mirror in step.
set -euo pipefail
cd "$(dirname "$0")/.."
test "$(git branch --show-current)" = main
test "$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}')" = origin/main
test -z "$(git status --porcelain)"
head="$(git rev-parse HEAD)"
test "$head" = "${1:-$head}"
git fetch --no-tags origin refs/heads/main:refs/remotes/origin/main
git merge-base --is-ancestor origin/main "$head"
git log --oneline --stat "origin/main..$head"
git diff --check "origin/main..$head"
git push origin "$head:refs/heads/main"
test "$(git ls-remote --exit-code origin refs/heads/main | cut -f1)" = "$head"
backup="$(git config --local --get cubeterm.backupRemote || true)"
if [[ -n "$backup" ]]; then
    git push "$backup" "$head:refs/heads/github-main"
    test "$(git ls-remote --exit-code "$backup" refs/heads/github-main | cut -f1)" = "$head"
fi
git status --short --branch
