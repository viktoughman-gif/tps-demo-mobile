#!/usr/bin/env bash
# One-tap update for the Android build. Runs from Termux:Widget or a plain shell.
# Written to be safe when it is *copied* somewhere else (a symlink into
# /storage does not survive scoped storage, see tools/pull.md), so it finds the
# checkout by path instead of trusting $0.
REPO="/storage/emulated/0/Documents/Godot/tps-demo-mobile"
# Termux:Widget starts scripts with a bare environment: HOME can point at
# /data/local/tmp (git then fails to lock .gitconfig there) and PATH has no
# Termux bin (so less cannot be executed and `git log` aborts). Pin both.
export HOME="${HOME_TERMUX:-/data/data/com.termux/files/home}"
export PATH="/data/data/com.termux/files/usr/bin:$PATH"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
export PAGER=cat GIT_PAGER=cat
cd "$(dirname "$0")/.." 2>/dev/null || true
if [ ! -d "$PWD/.git" ]; then
	cd "$REPO" 2>/dev/null || { echo "!! project folder not found: $REPO"; exit 1; }
fi
# Godot rewrites project.godot when it opens a project from another engine build, and
# that rewrite alone aborts a --ff-only pull. Marking it skipped here is idempotent, so
# the update repairs itself instead of asking the user to remember an extra command.
git update-index --skip-worktree project.godot 2>/dev/null || true
echo "== pulling $(basename "$PWD") =="
if ! git pull --ff-only; then
	echo
	echo "!! pull failed. Close Godot first, then run: git status"
else
	echo
	echo "== now at =="
	git --no-pager log --oneline -3
fi
echo
echo "Close this window when done."
