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

A line is one of these only in its exact form (a known shortcut name, a
quoted text). Anything else falls through to the wire parser, where a line
that does not start with a verb is prose, as before.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from ..commands import Command, LineParser, Parsed, Rejected, _unquote

# macOS system shortcuts by name, as the keys macOS assigns them out of the
# box (System Settings > Keyboard > Keyboard Shortcuts). A user who changed
# one gets whatever those keys do now. They are ordinary `press` lines after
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
MAX_WHY_CHARS = 200
MAX_RECALL_CHARS = 80
MAX_KEPT_CHARS = 600  # one named note
MAX_KEPT = 6  # named notes of one task
RECALL_LIMIT = 8  # matches handed back

# The same leading noise the wire parser forgives: a bullet, a number, a backtick.
_LINE = re.compile(
    r"^\s*(?:[-*•]\s+|\d{1,2}[.)]\s+)?`?(shortcut|confirm|recall|keep)\b[ \t]*(.*?)`?\s*$", re.I | re.S
)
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


def read(line: str, *, shortcuts: bool = False) -> None | str | Directive | Rejected:
    """One reply line: None when it is not one of the lines above, the wire
    line it stands for (`press ctrl+up`), a Directive for the brain, or a
    Rejected with the reason the model should read."""
    m = _LINE.match(line)
    if not m:
        return None
    verb, rest, raw = m[1].lower(), m[2].strip(), line.strip()
    if verb == "shortcut":
        if not _SHORTCUT_NAME.fullmatch(rest):
            return None
        name = rest.lower().replace("-", "_")
        if not shortcuts:
            return Rejected(raw, "shortcut is not available here; use press KEY+KEY")
        keys = SHORTCUTS.get(name)
        if keys is None:
            return Rejected(raw, f"unknown shortcut {name!r}; known: {', '.join(SHORTCUTS)}")
        return f"press {keys}"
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

    def _line(self, line: str) -> list[Parsed]:
        got = read(line, shortcuts=self.shortcuts) if self.extras else None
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


def prompt_section(*, shortcuts: bool, recall: bool) -> str:
    """The lines the system prompt adds for these commands."""
    lines = [
        "",
        "More commands:",
        'confirm "why"             (the user is asked before your next acting line in this reply runs; '
        "use it for a step you are not sure they want)",
        'keep NAME "text"          (a named note you see in full every turn, for a plan or a value you need '
        'later: keep plan "1 open the sheet 2 copy totals"; the same NAME replaces it, keep NAME "" removes it)',
    ]
    if recall:
        lines.append(
            'recall "text"             (search your earlier tasks and notes for text; the matches come back next turn)'
        )
    if shortcuts:
        lines.append(
            "shortcut NAME             (a macOS system shortcut, pressed for you: " + ", ".join(SHORTCUTS) + ")"
        )
    return "\n".join(lines) + "\n"
