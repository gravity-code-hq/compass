"""The keys this user has for macOS system shortcuts.

System Settings > Keyboard > Keyboard Shortcuts stores them in
`com.apple.symbolichotkeys.plist`: one entry per shortcut id, with whether
it is on and its key (`parameters`: character, virtual key code, modifier
flags). `shortcut NAME` (extras.py) presses what is stored here, so a user
who moved Mission Control to another key, or turned Spotlight's key off,
does not get the factory chord pressed at them.

Only the names and the key chords are read. A shortcut with no entry in the
file keeps the chord macOS ships with (extras.SHORTCUTS).
"""

from __future__ import annotations

import plistlib
from functools import lru_cache
from pathlib import Path

from ..act.keys import KEY_CODES, MODIFIERS

PLIST = Path("~/Library/Preferences/com.apple.symbolichotkeys.plist")

# Shortcut name (extras.SHORTCUTS) -> its id in AppleSymbolicHotKeys.
IDS = {
    "focus_menu_bar": 7,
    "focus_dock": 8,
    "focus_toolbar": 10,
    "focus_floating_window": 11,
    "toggle_zoom": 15,
    "zoom_in": 17,
    "zoom_out": 19,
    "invert_screen": 21,
    "next_window": 27,
    "screenshot": 28,
    "screenshot_to_clipboard": 29,
    "screenshot_region": 30,
    "screenshot_region_to_clipboard": 31,
    "mission_control": 32,
    "application_windows": 33,
    "show_desktop": 36,
    "toggle_dock_autohide": 52,
    "focus_status_items": 57,
    "previous_input_source": 60,
    "next_input_source": 61,
    "spotlight": 64,
    "spotlight_window": 65,
    "look_up_word": 70,
    "space_left": 79,
    "space_right": 81,
    "help": 98,
    "launchpad": 160,
    "notification_center": 163,
    "screenshot_options": 184,
}

# Modifier flags as the file stores them, in the order a chord is written.
# The fn and keypad bits macOS sets by itself on arrows and F-keys are not keys to press.
_FLAGS = (("cmd", 0x100000), ("ctrl", 0x40000), ("alt", 0x80000), ("shift", 0x20000))
_KEY_NAMES = {
    code: name
    for name, code in KEY_CODES.items()
    if name not in MODIFIERS and name not in ("+", "capslock", "volumeup", "volumedown", "mute")
}
# A reply line may be wrapped in backticks, so the parser strips one at its end.
_KEY_NAMES[KEY_CODES["`"]] = "backtick"
_NO_KEY = 0xFFFF


def chord(parameters: object) -> str | None:
    """`[character, key code, flags]` -> "ctrl+up", or None when it is not a
    chord the `press` command can write."""
    if not isinstance(parameters, list) or len(parameters) < 3:
        return None
    _, code, flags = parameters[:3]
    if not isinstance(code, int) or not isinstance(flags, int) or isinstance(code, bool) or code == _NO_KEY:
        return None
    key = _KEY_NAMES.get(code)
    if key is None:
        return None
    return "+".join([name for name, bit in _FLAGS if flags & bit] + [key])


def read(path: Path) -> dict[str, str | None]:
    """Shortcut name -> the user's chord, or None when the user turned it
    off. A name the file does not list is left out. Never raises: a file
    that is missing or cannot be read gives {}."""
    try:
        with open(path, "rb") as f:
            entries = plistlib.load(f).get("AppleSymbolicHotKeys")
    except Exception:
        return {}
    if not isinstance(entries, dict):
        return {}
    out: dict[str, str | None] = {}
    for name, key_id in IDS.items():
        entry = entries.get(str(key_id))
        if not isinstance(entry, dict):
            continue
        if entry.get("enabled") is False:
            out[name] = None
            continue
        value = entry.get("value")
        keys = chord(value.get("parameters")) if isinstance(value, dict) else None
        if keys:
            out[name] = keys
    return out


@lru_cache(maxsize=1)
def load() -> dict[str, str | None]:
    """This user's shortcuts, read once per run."""
    return read(PLIST.expanduser())
