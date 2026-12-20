"""Planner commands that exist only in the brain.

The clients parse every line the brain sends them, and the Rust parser
follows commands.py line for line (tests/test_lines_parity_fixture.py), so
the wire grammar stays as it is. The lines below are read here, before that
parser. Each one becomes a line of the wire grammar or is handled in the
brain; none of them reaches a client as written.

    shortcut NAME        a macOS system shortcut by name: sent as `press KEYS`
    confirm "why"        the next acting line of this reply asks the user first
    recall "text"        search earlier tasks and notes; matches come back as feedback
    keep NAME "text"     a named note shown in full every turn; the same NAME
                         replaces it, `keep NAME ""` removes it
    move X Y SPEED       slow, normal or fast: sent as `move X Y ms=N`
    move +DX -DY [SPEED] from where the pointer is now: sent as `move X Y`

A line is one of these only in its exact form (a known shortcut name, a
quoted text). Anything else falls through to the wire parser, where a line
that does not start with a verb is prose, as before.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from ..commands import Command, LineParser, Parsed, Rejected, _unquote

# macOS system shortcuts by name, as the keys macOS assigns them out of the
# box (System Settings > Keyboard > Keyboard Shortcuts). The user's own keys
# for them (hotkeys.py) win over these: a changed one is pressed as they set
# it, one they turned off is refused. They are ordinary `press` lines after
# this point: the gate and the mode rules treat them like any other chord.
SHORTCUTS = {
    "mission_control": "ctrl+up",
    "application_windows": "ctrl+down",
    "show_desktop": "f11",
    "space_left": "ctrl+left",
    "space_right": "ctrl+right",
    "spotlight": "cmd+space",
    "spotlight_window": "cmd+alt+space",
    "screenshot": "cmd+shift+3",
    "screenshot_region": "cmd+shift+4",
    "screenshot_to_clipboard": "cmd+ctrl+shift+3",
    "screenshot_region_to_clipboard": "cmd+ctrl+shift+4",
    "screenshot_options": "cmd+shift+5",
    "next_window": "cmd+backtick",
    "focus_menu_bar": "ctrl+f2",
    "focus_dock": "ctrl+f3",
    "focus_toolbar": "ctrl+f5",
    "focus_floating_window": "ctrl+f6",
    "focus_status_items": "ctrl+f8",
    "zoom_in": "cmd+alt+=",
    "zoom_out": "cmd+alt+-",
    "toggle_zoom": "cmd+alt+8",
    "invert_screen": "cmd+ctrl+alt+8",
    "look_up_word": "cmd+ctrl+d",
    "character_viewer": "cmd+ctrl+space",
    "next_input_source": "ctrl+alt+space",
    "previous_input_source": "ctrl+space",
    "toggle_dock_autohide": "cmd+alt+d",
    "help": "cmd+shift+/",
}
# `move X Y SPEED`: how long the pointer takes to get there. slow is for
# menus and hover cards that close when the pointer jumps or rushes past.
SPEED_MS = {"slow": 900, "normal": 400, "fast": 150}
MAX_WHY_CHARS = 200
MAX_RECALL_CHARS = 80
MAX_KEPT_CHARS = 600  # one named note
MAX_KEPT = 6  # named notes of one task
RECALL_LIMIT = 8  # matches handed back

# The same leading noise the wire parser forgives: a bullet, a number, a backtick.
_LINE = re.compile(
    r"^\s*(?:[-*•]\s+|\d{1,2}[.)]\s+)?`?(shortcut|confirm|recall|keep|move|hover)\b[ \t]*(.*?)`?\s*$", re.I | re.S
)
_MOVE = re.compile(r"([+-]?)(\d{1,5})[ ,]+([+-]?)(\d{1,5})(?:\s+(slow|normal|fast|ms=\d{1,6}))?", re.I)
_SHORTCUT_NAME = re.compile(r"[A-Za-z][A-Za-z0-9_-]{0,47}")
_KEEP = re.compile(r"([A-Za-z][A-Za-z0-9_.-]{0,31})\s+(.+)", re.S)
_QUOTES = {0x201C: '"', 0x201D: '"', 0x2018: "'", 0x2019: "'"}


@dataclass
class Directive:
    """A line handled in the brain. `raw` is the line as the model wrote it."""

    kind: str  # confirm | recall | keep
    text: str
    raw: str
    name: str = ""
    index: int = 0


def _quoted(text: str) -> str | None:
    """The text inside a complete pair of quotes, or None."""
    s = text.strip().translate(_QUOTES)
    if len(s) >= 2 and s[0] == s[-1] and s[0] in "\"'":
        return _unquote(s)
    return None


def shortcut_names(keys: dict[str, str | None] | None = None) -> list[str]:
    """The shortcut names that have a key: the ones macOS ships with plus the
    ones this user assigned (`keys`, from hotkeys.py), less the ones they
    turned off."""
    merged = {**SHORTCUTS, **(keys or {})}
    return [name for name, chord in merged.items() if chord]


def _move(rest: str, raw: str, cursor: tuple[int, int] | None, bounds: tuple[int, int] | None) -> None | str | Rejected:
    """`move X Y SPEED` and `move +DX -DY [SPEED]` as the wire line they
    stand for. None for every other move line: the wire parser reads it."""
    m = _MOVE.fullmatch(rest)
    if not m:
        return None
    sx, x, sy, y, how = m[1], int(m[2]), m[3], int(m[4]), (m[5] or "").lower()
    if bool(sx) != bool(sy):
        return Rejected(raw, "a relative move signs both numbers: move +0 -40")
    if not sx and not how.isalpha():
        return None  # plain `move X Y` and `move X Y ms=N` are wire lines already
    if sx:
        if cursor is None:
            return Rejected(raw, "the pointer position is not known this turn; use move X Y")
        x = cursor[0] + (x if sx == "+" else -x)
        y = cursor[1] + (y if sy == "+" else -y)
        if x < 0 or y < 0 or (bounds is not None and (x > bounds[0] or y > bounds[1])):
            return Rejected(
                raw, f"that move ends outside the screenshot ({x} {y}); the pointer is at {cursor[0]} {cursor[1]}"
            )
    timed = f" ms={SPEED_MS[how]}" if how in SPEED_MS else (f" {how}" if how else "")
    return f"move {x} {y}{timed}"


def read(
    line: str,
    *,
    shortcuts: bool = False,
    keys: dict[str, str | None] | None = None,
    cursor: tuple[int, int] | None = None,
    bounds: tuple[int, int] | None = None,
) -> None | str | Directive | Rejected:
    """One reply line: None when it is not one of the lines above, the wire
    line it stands for (`press ctrl+up`), a Directive for the brain, or a
    Rejected with the reason the model should read. `keys` is this user's
    own keys for the shortcuts (name -> chord, None for one turned off).
    `cursor` is where the pointer is and `bounds` the largest X and Y, both
    in the numbers the model writes (pixels, or the 0-1000 grid)."""
    m = _LINE.match(line)
    if not m:
        return None
    verb, rest, raw = m[1].lower(), m[2].strip(), line.strip()
    if verb in ("move", "hover"):
        return _move(rest, raw, cursor, bounds)
    if verb == "shortcut":
        if not _SHORTCUT_NAME.fullmatch(rest):
            return None
        name = rest.lower().replace("-", "_")
        if not shortcuts:
            return Rejected(raw, "shortcut is not available here; use press KEY+KEY")
        merged = {**SHORTCUTS, **(keys or {})}
        if name not in merged:
            return Rejected(raw, f"unknown shortcut {name!r}; known: {', '.join(shortcut_names(keys))}")
        if not merged[name]:
            return Rejected(raw, f"the user has the {name} shortcut turned off; do it another way")
        return f"press {merged[name]}"
    if verb == "keep":
        k = _KEEP.fullmatch(rest)
        text = _quoted(k[2]) if k else None
        if k is None or text is None:
            return None
        if len(text) > MAX_KEPT_CHARS:
            return Rejected(raw, f"a kept note takes at most {MAX_KEPT_CHARS} characters")
        return Directive("keep", " ".join(text.split()), raw, name=k[1].lower())
    text = _quoted(rest)
    if text is None:
        return None
    text = " ".join(text.split())
    if verb == "recall":
        if not text:
            return Rejected(raw, 'recall needs the text to look for: recall "invoice"')
        return Directive("recall", text[:MAX_RECALL_CHARS], raw)
    return Directive("confirm", text[:MAX_WHY_CHARS], raw)


@dataclass
class PlannerParser(LineParser):
    """LineParser for the planner's reply: the lines above are read first.
    A Directive comes back in its place among the commands, so the brain
    handles it in the order the model wrote it."""

    extras: bool = True
    shortcuts: bool = False
    keys: dict[str, str | None] | None = None  # the user's own shortcut keys (hotkeys.py)
    cursor: tuple[int, int] | None = None  # the pointer, in the numbers the model writes ("Cursor at:")

    def _line(self, line: str) -> list[Parsed]:
        got = None
        if self.extras:
            grid = self.space != "pixels"
            bounds = (
                (1000, 1000) if grid else ((self.width - 1, self.height - 1) if self.width and self.height else None)
            )
            got = read(line, shortcuts=self.shortcuts, keys=self.keys, cursor=self.cursor, bounds=bounds)
        if got is None:
            return super()._line(line)
        if isinstance(got, str):
            out = super()._line(got)
            for p in out:
                if isinstance(p, Command):
                    p.source = line.strip()  # shown back to the model as it wrote it
            return out
        got.index = self.count
        self.count += 1
        return [got]


def prompt_section(*, shortcuts: bool, recall: bool, keys: dict[str, str | None] | None = None) -> str:
    """The lines the system prompt adds for these commands."""
    lines = [
        "",
        "More commands:",
        'confirm "why"             (the user is asked before your next acting line in this reply runs; '
        "use it for a step you are not sure they want)",
        'keep NAME "text"          (a named note you see in full every turn, for a plan or a value you need '
        'later: keep plan "1 open the sheet 2 copy totals"; the same NAME replaces it, keep NAME "" removes it)',
        "move X Y slow|normal|fast (the pointer glides there at that speed instead of jumping; slow for a menu or a "
        "hover card that closes when the pointer rushes past)",
        'move +DX -DY              (from where the pointer is now, only on a turn that lists "Cursor at:": '
        "move +0 -40 is 40 up, move -120 +0 slow is 120 left, slowly)",
    ]
    if recall:
        lines.append(
            'recall "text"             (search your earlier tasks and notes for text; the matches come back next turn)'
        )
    if shortcuts:
        lines.append(
            "shortcut NAME             (a macOS system shortcut, pressed for you with the keys this user "
            "has set for it: " + ", ".join(shortcut_names(keys)) + ")"
        )
    return "\n".join(lines) + "\n"
