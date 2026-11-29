#!/bin/bash
# Inside the VM's session (vmctl.sh ssh): the focus test. A maximized native-Wayland "meeting app"
# (focus_probe.py) has focus; Dragonfly's notes window is shown; real clicks (click.py, uinput) land on
# the notes window's body and on its subtitles link. Then type from the host (vmctl.sh type ok) and read
# /tmp/focus-probe.log: the probe must never go inactive and must get the text.
bin="$(cd "$(dirname "$0")" && pwd)"
pkill -f "focus_probe[.]py" ; pkill -f "python3 -m dragonfly[.]app"; sleep 1
rm -f /tmp/focus-probe.log
python3 - <<'PY'
import json, os
p = os.path.expanduser("~/.config/dragonfly-dev/settings.json")
s = json.load(open(p)) if os.path.exists(p) else {}
s.update(onboarded=True, view="notes")
os.makedirs(os.path.dirname(p), exist_ok=True)
open(p, "w").write(json.dumps(s))
PY
setsid -f python3 "$bin/focus_probe.py" >/dev/null 2>&1 </dev/null; sleep 2
setsid -f "$bin/dragonfly" --dev >/tmp/dragonfly-app.out 2>&1 </dev/null; sleep 4
"$bin/dragonflyctl" show notes; sleep 1
geo="$("$bin/dragonflyctl" windows)"; echo "$geo"
read -r x y w <<<"$(python3 -c 'import json,sys; n=json.loads(sys.argv[1])["notes"]; print(n["x"], n["y"], n["w"])' "$geo")"
sudo python3 "$bin/click.py" $((x + w / 2)) $((y + 340)); sleep 0.5      # the notes body
sudo python3 "$bin/click.py" $((x + w - 112)) $((y + 34)); sleep 1.5     # switch-to-subtitles icon, third from the right
"$bin/dragonflyctl" state | python3 -c 'import json,sys; print("view:", json.load(sys.stdin)["view"])'
# Dragging moves it (the app moves the window itself: the WM won't move a notification window).
"$bin/dragonflyctl" view notes >/dev/null; sleep 1
before="$("$bin/dragonflyctl" windows | python3 -c 'import json,sys; n=json.load(sys.stdin)["notes"]; print(n["x"], n["y"])')"
read -r x y <<<"$before"
sudo python3 "$bin/click.py" $((x + 200)) $((y + 300)) --to $((x - 400)) $((y + 350)); sleep 1
echo "drag: $before -> $("$bin/dragonflyctl" windows | python3 -c 'import json,sys; n=json.load(sys.stdin)["notes"]; print(n["x"], n["y"])')"
