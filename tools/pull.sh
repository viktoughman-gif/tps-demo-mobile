#!/usr/bin/env bash
# One-tap update for the Android build. Runs from Termux:Widget or a plain shell.
# Written to be safe when it is *copied* somewhere else (a symlink into
# /storage does not survive scoped storage, see tools/pull.md), so it finds the
# checkout by path instead of trusting $0.
REPO="/storage/emulated/0/Documents/Godot/tps-demo-mobile"
cd "$(dirname "$0")/.." 2>/dev/null || true
if [ ! -d "$PWD/.git" ]; then
	cd "$REPO" 2>/dev/null || { echo "!! project folder not found: $REPO"; exit 1; }
fi
echo "== pulling $(basename "$PWD") =="
if ! git pull --ff-only; then
	echo
	echo "!! pull failed. Close Godot first, then run: git status"
else
	echo
	echo "== now at =="
	git log --oneline -3
fi
echo
echo "Close this window when done."
