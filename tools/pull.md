# Pulling updates on Android

The project lives in a plain git checkout, so nothing pulls by itself: Godot has no
git inside it and the editor never looks at a remote. Pick one of the two taps
below and the update becomes a single press.

## 1. Termux:Widget (one tap on the home screen)

1. Install `Termux:Widget` (same source as your Termux install).
2. In Termux:

```bash
mkdir -p ~/.shortcuts
ln -sf /storage/emulated/0/Documents/Godot/tps-demo-mobile/tools/pull.sh ~/.shortcuts/pull-tps-demo.sh
```

3. Long press the home screen -> Widgets -> Termux:Widget -> add `pull-tps-demo`.
   Every tap runs `git pull --ff-only` and prints the last three commits.

## 2. MGit (no terminal at all)

1. Install MGit (F-Droid).
2. Add repository -> paste `https://github.com/viktoughman-gif/tps-demo-mobile`.
3. Clone into `Documents/Godot`, then every update is the *Pull* button in the repo
   list. MGit also shows what changed before you pull.

## Always close Godot before pulling

The editor keeps its import cache (`.godot/`) open. Pulling while the project is
loaded leaves the cache pointing at files that changed underneath it, and the
import step has to be redone anyway. Close the project, pull, then open it again.
