#!/data/data/com.termux/files/usr/bin/bash
# Keep your own project.godot: the file stays on disk and stays editable, but git
# stops comparing it, so a newer Godot rewriting config/features can never block a
# pull again. Does not delete or rewrite anything of yours.
#
#   bash tools/ignore_editor_churn.sh      # run once per clone
#   git update-index --no-skip-worktree project.godot   # undo
export HOME="${HOME:-/data/data/com.termux/files/home}"
export PATH="/data/data/com.termux/files/usr/bin:$PATH"
export GIT_CONFIG_GLOBAL="$HOME/.gitconfig"
export PAGER=cat
cd "$(dirname "$0")/.." || exit 1
if [ ! -d .git ]; then
	cd /storage/emulated/0/Documents/Godot/tps-demo-mobile || exit 1
fi
git update-index --no-skip-worktree project.godot 2>/dev/null || true
git update-index --skip-worktree project.godot || exit 1
echo "== project.godot is now skipped =="
echo "git will no longer report it as modified. It is still on disk, still editable."
echo
echo "files git still sees as changed:"
git --no-pager status --short | head -20
