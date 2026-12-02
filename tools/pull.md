# Pulling updates on Android

The project lives in a plain git checkout, so nothing pulls by itself: Godot has no
git inside it and the editor never looks at a remote. Pick one of the two taps
below and the update becomes a single press.

## 1. Termux:Widget (one tap on the home screen)

1. Install `Termux:Widget` (same source as your Termux install).
2. In Termux, create a *real* script in `~/.shortcuts` (not a symlink: Android's
   scoped storage stops the widget from resolving links into `/storage`, and the
   list then says "No files in $HOME/.shortcuts/"):

```bash
mkdir -p ~/.shortcuts
cat > ~/.shortcuts/pull-tps-demo.sh <<'EOS'
#!/data/data/com.termux/files/usr/bin/bash
cd /storage/emulated/0/Documents/Godot/tps-demo-mobile || exit 1
git pull --ff-only
git log --oneline -3
sleep 1
EOS
chmod +x ~/.shortcuts/pull-tps-demo.sh
ls -l ~/.shortcuts
```

3. Long press the home screen -> Widgets -> Termux:Widget -> add `pull-tps-demo.sh`.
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
