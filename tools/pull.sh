#!/usr/bin/env bash
# One-tap update for the Android build: double tap this from Termux:Widget, or run
# it from a terminal. It never merges by hand — a diverged working copy stops and
# tells you instead of leaving conflict markers inside the Godot project.
cd "$(dirname "$0")/.." || exit 1
echo "== pulling $(basename "$PWD") =="
if ! git pull --ff-only; then
	echo
	echo "!! pull failed. Close Godot first, then run: git status"
	echo
else
	echo
	echo "== now at =="
	git log --oneline -3
fi
echo
echo "Close this window when done."
