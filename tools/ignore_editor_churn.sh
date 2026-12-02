#!/data/data/com.termux/files/usr/bin/bash
# Godot rewrites project.godot (config/features) every time it opens a project made
# by another engine version, and every one of those rewrites blocks a --ff-only pull.
# This marks the file as "mine, never mine to compare": git stops reporting it as
# modified, so pulls go through, and the editor keeps whatever it wrote.
#
# Run once inside the checkout. Undo with:
#   git update-index --no-skip-worktree project.godot
export HOME="${HOME:-/data/data/com.termux/files/home}"
export PATH="/data/data/com.termux/files/usr/bin:$PATH"
cd "$(dirname "$0")/.." || exit 1
if [ ! -d .git ]; then
	cd /storage/emulated/0/Documents/Godot/tps-demo-mobile || exit 1
fi
git update-index --skip-worktree project.godot
echo "project.godot is now skipped: engine-version rewrites no longer block pull."
git status --short | head
