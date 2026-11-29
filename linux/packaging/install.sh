#!/bin/sh
# Installs Dragonfly for this user, no sudo: the app in ~/.local/lib/dragonfly, `dragonfly` in
# ~/.local/bin, the menu entry and icon in ~/.local/share. Run it again to update; --remove undoes it; --check only checks the libraries
# (records and AI keys stay in ~/.local/share/dragonfly and ~/.config/dragonfly).
set -e
src="$(cd "$(dirname "$0")" && pwd)"
lib="$HOME/.local/lib/dragonfly"; bin="$HOME/.local/bin"; share="$HOME/.local/share"
if [ "$1" = "--remove" ]; then
  rm -rf "$lib" "$bin/dragonfly" "$share/applications/ir.silversky.dragonfly.desktop" \
         "$share/icons/hicolor/scalable/apps/dragonfly.svg" \
         "$share/icons/hicolor/512x512/apps/dragonfly.png" \
         "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/ir.silversky.dragonfly.desktop"
  # Remove Start / Stop keyboard shortcuts if added in Settings (they would point to a removed binary).
  python3 - <<'PY' 2>/dev/null || true
from gi.repository import Gio
schema = "org.gnome.settings-daemon.plugins.media-keys"
if Gio.SettingsSchemaSource.get_default().lookup(schema, True):
    keys = Gio.Settings.new(schema)
    ours = {"/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/%s/" % n for n in ("dragonfly", "dragonfly-speak")}
    keys.set_strv("custom-keybindings", [p for p in keys.get_strv("custom-keybindings") if p not in ours])
    Gio.Settings.sync()
PY
  echo "Dragonfly removed."; exit 0
fi
missing=""
python3 -c 'import gi; gi.require_version("Gtk", "3.0"); from gi.repository import Gtk' 2>/dev/null || missing="$missing python3-gi gir1.2-gtk-3.0"
python3 -c 'import ctypes.util, sys; sys.exit(0 if ctypes.util.find_library("pulse-simple") else 1)' || missing="$missing libpulse0"
if [ -n "$missing" ]; then echo "Dragonfly needs:$missing  (sudo apt install$missing)"; exit 1; fi
# --check: only the checks above (an update runs the new version's before anything is replaced).
[ "$1" = "--check" ] && exit 0
rm -rf "$lib" && mkdir -p "$lib" "$bin" "$share/applications" "$share/icons/hicolor/scalable/apps" "$share/icons/hicolor/512x512/apps"
cp -R "$src/dragonfly" "$src/lproj" "$src/bin" "$lib/"
[ -f "$src/sample.wav" ] && cp "$src/sample.wav" "$lib/"
# Speaker ID: the voiceprint weights and libdragonfly-voice-<arch>.so (speakers.py looks for them here).
for d in models lib; do [ -d "$src/$d" ] && cp -R "$src/$d" "$lib/"; done
[ -f "$src/dragonfly.png" ] && cp "$src/dragonfly.png" "$lib/" && cp "$src/dragonfly.png" "$share/icons/hicolor/512x512/apps/dragonfly.png"
[ -f "$src/dragonfly.svg" ] && cp "$src/dragonfly.svg" "$lib/" && cp "$src/dragonfly.svg" "$share/icons/hicolor/scalable/apps/dragonfly.svg"
cp "$src/VERSION" "$lib/"     # read by dragonfly/__init__.py
ln -sf "$lib/bin/dragonfly" "$bin/dragonfly"
sed "s|@BIN@|$lib/bin/dragonfly|" "$src/ir.silversky.dragonfly.desktop" > "$share/applications/ir.silversky.dragonfly.desktop"
gtk-update-icon-cache -q "$share/icons/hicolor" 2>/dev/null || true
echo "Dragonfly installed: open it from the app grid (Dragonfly)."
