#!/usr/bin/env bash
# Test bin/prune-worktrees on throwaway git repos with a fake gh. It needs no network.
set -u

REPO=$(cd "$(dirname "$0")/.." && pwd -P)
WORK=$(mktemp -d)
fail=0
ok() { echo "ok   - $1"; }
bad() { echo "FAIL - $1"; fail=1; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1 (got '$2', want '$3')"; fi; }
trap 'rm -rf "$WORK"' EXIT

export CODE_DIR="$WORK/code"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
mkdir -p "$CODE_DIR" "$WORK/bin" "$WORK/origin.git"

# Fake gh. PR 7 is merged with head $PR7_HEAD. PR 8 is open. Other PRs and branches do not exist.
cat >"$WORK/bin/gh" <<'GH'
#!/usr/bin/env bash
case "$1 $2" in
  "auth status") exit 0 ;;
  "pr view")
    case "$3" in
      7) echo "MERGED $PR7_HEAD" ;;
      8) echo "OPEN 0000000" ;;
      *) exit 1 ;;
    esac ;;
  "pr list") ;;
esac
exit 0
GH
chmod +x "$WORK/bin/gh"
export PATH="$WORK/bin:$PATH"

git init -q --bare -b main "$WORK/origin.git"
git clone -q "$WORK/origin.git" "$CODE_DIR/proj" 2>/dev/null
cd "$CODE_DIR/proj" || exit 1
git checkout -q -b main
echo a >f && git add f && git commit -qm one
git push -q origin main
git remote set-head origin main >/dev/null 2>&1
C1=$(git rev-parse HEAD)
echo b >f && git commit -qam two
git push -q origin main

# A commit that is on no remote branch.
git checkout -q -b scratch
echo z >g && git add g && git commit -qm scratch
OFFBASE=$(git rev-parse HEAD)
git checkout -q main
export PR7_HEAD="$OFFBASE"

git worktree add -q --detach "$CODE_DIR/proj-pr7-review" "$OFFBASE"
git worktree add -q --detach "$CODE_DIR/proj-pr8-review" "$OFFBASE"
git worktree add -q --detach "$CODE_DIR/proj-misc" "$OFFBASE"
git worktree add -q --detach "$CODE_DIR/proj-onbase" "$C1"
git worktree add -q --detach "$CODE_DIR/proj-pr7-dirty" "$OFFBASE"
echo x >"$CODE_DIR/proj-pr7-dirty/untracked"
git worktree add -q --detach "$CODE_DIR/proj-pr99-review" "$OFFBASE"
git worktree add -q -b fresh "$CODE_DIR/proj-fresh" "$C1"
git worktree add -q -b ahead "$CODE_DIR/proj-ahead" "$OFFBASE"

cd "$WORK" || exit 1
out=$("$REPO/bin/prune-worktrees" --no-prompt 2>&1)

has() { printf '%s\n' "$out" | grep -qF -- "$1" && echo yes || echo no; }
gone() { [ -d "$CODE_DIR/$1" ] && echo no || echo yes; }

check "removes a detached worktree whose named PR merged at the same commit" "$(gone proj-pr7-review)" "yes"
check "removes a clean detached worktree that sits on the base branch" "$(gone proj-onbase)" "yes"
check "keeps a detached worktree whose named PR is open" "$(gone proj-pr8-review)" "no"
check "keeps a detached worktree with no PR and off the base branch" "$(gone proj-misc)" "no"
check "keeps a detached worktree whose PR does not exist" "$(gone proj-pr99-review)" "no"
check "keeps a dirty detached worktree" "$(gone proj-pr7-dirty)" "no"
check "lists the dirty one as needing confirmation" "$(has 'proj: proj-pr7-dirty (uncommitted changes)')" "yes"
check "names the unmatched worktree in the skip line" "$(has 'skip proj-misc (detached HEAD, no matching PR')" "yes"
check "reports the removed commit" "$(has "proj: proj-pr7-review was $(git -C "$CODE_DIR/proj" rev-parse --short "$OFFBASE")")" "yes"

check "keeps a branch worktree with no PR that sits on the base branch" "$(gone proj-fresh)" "no"
check "lists it for confirmation with the reason" "$(has 'proj: fresh (no PR, and no commits beyond origin/main)')" "yes"
check "keeps its branch" "$(git -C "$CODE_DIR/proj" branch --list fresh | wc -l | tr -d ' ')" "1"
check "skips a branch worktree with own commits and no PR" "$(has 'skip ahead (no PR)')" "yes"

# Merged PR with a different head: asks first.
git -C "$CODE_DIR/proj" worktree add -q --detach "$CODE_DIR/proj-pr7-moved" "$OFFBASE"
git -C "$CODE_DIR/proj-pr7-moved" commit -q --allow-empty -m extra
out=$("$REPO/bin/prune-worktrees" --no-prompt 2>&1)
check "keeps a merged-PR worktree when HEAD differs from the PR head" "$(gone proj-pr7-moved)" "no"
check "explains the head mismatch" "$(has 'local commits differ from the merged PR head')" "yes"

exit "$fail"
