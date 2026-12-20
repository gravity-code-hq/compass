"""Command -> list of OS input events. Pure, so dry-run and tests see exactly
what live mode would post."""

from __future__ import annotations

import math
from dataclasses import dataclass, field

from ..commands import Command
from .keys import KEY_CODES, MODIFIERS, flags_for
from .mapping import Mapping


@dataclass
class OSEvent:
    kind: str  # mouse_move | mouse_down | mouse_up | mouse_drag | key_down | key_up | scroll | unicode | sleep
    x: float | None = None
    y: float | None = None
    button: str = "left"
    click_state: int = 1
    keycode: int | None = None
    key: str | None = None
    flags: int = 0
    text: str | None = None
    dx: int = 0
    dy: int = 0
    ms: int = 0

    def describe(self) -> str:
        if self.kind in {"mouse_move", "mouse_down", "mouse_up", "mouse_drag"}:
            extra = f" {self.button}" if self.kind != "mouse_move" else ""
            cs = f" n={self.click_state}" if self.kind in {"mouse_down", "mouse_up"} and self.click_state > 1 else ""
            fl = f" flags=0x{self.flags:x}" if self.flags else ""
            where = "cursor" if self.x is None or self.y is None else f"{self.x:.1f},{self.y:.1f}"
            return f"{self.kind}({where}){extra}{cs}{fl}"
        if self.kind in {"key_down", "key_up"}:
            fl = f" flags=0x{self.flags:x}" if self.flags else ""
            return f"{self.kind}({self.key}=0x{self.keycode:02x}){fl}"
        if self.kind == "scroll":
            return f"scroll({self.x:.1f},{self.y:.1f} dx={self.dx} dy={self.dy})"
        if self.kind == "unicode":
            t = self.text or ""
            return f"unicode({t[:40]!r}{'...' if len(t) > 40 else ''})"
        if self.kind == "sleep":
            return f"sleep({self.ms}ms)"
        return self.kind


@dataclass
class HeldState:
    keys: list[str] = field(default_factory=list)  # in press order
    button: str | None = None

    @property
    def modifiers(self) -> list[str]:
        return [k for k in self.keys if k in MODIFIERS]

    @property
    def flags(self) -> int:
        return flags_for(self.modifiers)

    def describe(self) -> str:
        parts = list(self.keys)
        if self.button:
            parts.append(f"mouse:{self.button}")
        return ", ".join(parts) if parts else "none"


# Pixels per scroll "line" in the screenshot space the model sees.
SCROLL_PX_PER_LINE = 40
TYPE_CHUNK = 20  # CGEventKeyboardSetUnicodeString handles up to 20 UTF-16 units


# A drag moves in steps: DRAG_STEPS per leg with DRAG_STEP_MS between them.
# A timed drag (`ms=N`) shares one step per DRAG_STEP_MS of its time between
# the legs by their length, so the pointer keeps one speed along the path;
# every leg gets at least one step (each waypoint is reached exactly), and
# the whole drag at most MAX_DRAG_STEPS. The clients plan the same steps.
DRAG_STEPS = 8
DRAG_STEP_MS = 12
MAX_DRAG_STEPS = 600


def drag_steps(path: list[tuple[float, float]], ms: int | None) -> tuple[list[int], int]:
    """(steps for each leg of `path`, pause after each step in ms)."""
    legs = len(path) - 1
    if ms is None:
        return [DRAG_STEPS] * legs, DRAG_STEP_MS
    # Spelled out so every planner computes the same doubles: dx * dx (not
    # ** 2), and a plain left-to-right sum (the built-in sum() compensates).
    lengths = [math.sqrt((bx - ax) * (bx - ax) + (by - ay) * (by - ay)) for (ax, ay), (bx, by) in zip(path, path[1:])]
    total = 0.0
    for length in lengths:
        total += length
    budget = min(MAX_DRAG_STEPS, max(legs, ms // DRAG_STEP_MS))
    # floor(x + 0.5), not round(): the Swift and Rust planners round the same way.
    steps = [max(1, math.floor(budget * length / total + 0.5)) if total > 0 else 1 for length in lengths]
    return steps, max(1, ms // sum(steps))


def glide_steps(start: tuple[float, float], end: tuple[float, float], ms: int) -> tuple[list[tuple[float, float]], int]:
    """A timed move (`move X Y ms=N`): (the points the pointer passes, the
    pause before each in ms). The same steps as one leg of a timed drag, so
    the same DRAG_STEP_MS and MAX_DRAG_STEPS; the last point is `end` itself.
    The clients plan the same points (EventPlan.swift `glideSteps`)."""
    (n,), pause = drag_steps([start, end], ms)
    (ax, ay), (bx, by) = start, end
    # (b - a) * i / n, in that order, so every planner computes the same doubles.
    points = [(ax + (bx - ax) * i / n, ay + (by - ay) * i / n) for i in range(1, n)]
    return [*points, end], pause


def plan_events(
    cmd: Command, mapping: Mapping | None, held: HeldState, pointer: tuple[float, float] | None = None
) -> list[OSEvent]:
    """Translate one command. Mutates `held` for hold/release.

    `pointer`: where the pointer is now (global points), when the caller
    knows. Only a timed move starts from it; without it that move jumps."""
    a = cmd.args
    f = held.flags
    v = cmd.verb
    if v in {"move", "click", "double", "scroll", "drag"} and mapping is None:
        raise ValueError("pointer command without a frame mapping")

    if v == "move":
        x, y = mapping.to_global(a["x"], a["y"])
        # Moving with a held button is a drag.
        kind, button = ("mouse_drag", held.button) if held.button else ("mouse_move", "left")
        if a.get("ms") is None or pointer is None:
            return [OSEvent(kind, x, y, button=button, flags=f)]
        # `move X Y ms=N`: wait, step, wait, step... and arrive after N ms.
        points, pause = glide_steps(pointer, (x, y), a["ms"])
        evs = []
        for px, py in points:
            evs.append(OSEvent("sleep", ms=pause))
            evs.append(OSEvent(kind, px, py, button=button, flags=f))
        return evs

    if v in {"click", "double"}:
        x, y = mapping.to_global(a["x"], a["y"])
        button = a.get("button", "left")
        count = 2 if v == "double" else a.get("count", 1)
        evs = [OSEvent("mouse_move", x, y, flags=f)]
        for n in range(1, count + 1):
            evs.append(OSEvent("mouse_down", x, y, button=button, click_state=n, flags=f))
            evs.append(OSEvent("mouse_up", x, y, button=button, click_state=n, flags=f))
        return evs

    if v == "drag":
        points = [(a["x1"], a["y1"]), *(tuple(p) for p in a.get("via", ())), (a["x2"], a["y2"])]
        path = [mapping.to_global(x, y) for x, y in points]
        (x1, y1), (x2, y2) = path[0], path[-1]
        evs = [OSEvent("mouse_move", x1, y1, flags=f), OSEvent("mouse_down", x1, y1, flags=f), OSEvent("sleep", ms=50)]
        steps, pause = drag_steps(path, a.get("ms"))
        for (ax, ay), (bx, by), n in zip(path, path[1:], steps):
            for i in range(1, n + 1):
                evs.append(OSEvent("mouse_drag", ax + (bx - ax) * i / n, ay + (by - ay) * i / n, flags=f))
                evs.append(OSEvent("sleep", ms=pause))
        evs.append(OSEvent("mouse_up", x2, y2, flags=f))
        return evs

    if v == "scroll":
        x, y = mapping.to_global(a["x"], a["y"])
        # Model gives pixel deltas in screenshot space (positive dy = content moves
        # down the page, i.e. scroll down). CGEvent line units: negative = down.
        lines_y = -round(a["dy"] / SCROLL_PX_PER_LINE) if a["dy"] else 0
        lines_x = -round(a["dx"] / SCROLL_PX_PER_LINE) if a["dx"] else 0
        if a["dy"] and lines_y == 0:
            lines_y = -1 if a["dy"] > 0 else 1
        if a["dx"] and lines_x == 0:
            lines_x = -1 if a["dx"] > 0 else 1
        return [OSEvent("mouse_move", x, y, flags=f), OSEvent("scroll", x, y, dx=lines_x, dy=lines_y, flags=f)]

    if v == "type":
        text = a["text"]
        evs = []
        for i in range(0, len(text), TYPE_CHUNK):
            evs.append(OSEvent("unicode", text=text[i : i + TYPE_CHUNK], flags=f))
        return evs

    if v == "press":
        keys = a["keys"]
        mods = [k for k in keys if k in MODIFIERS]
        mains = [k for k in keys if k not in MODIFIERS] or []
        flags = f | flags_for(mods)
        evs = []
        acc = f
        for m in mods:
            acc |= flags_for([m])
            evs.append(OSEvent("key_down", keycode=KEY_CODES[m], key=m, flags=acc))
        for k in mains:
            evs.append(OSEvent("key_down", keycode=KEY_CODES[k], key=k, flags=flags))
            evs.append(OSEvent("key_up", keycode=KEY_CODES[k], key=k, flags=flags))
        for m in reversed(mods):
            acc &= ~flags_for([m]) | f
            evs.append(OSEvent("key_up", keycode=KEY_CODES[m], key=m, flags=acc))
        return evs

    if v == "hold" and a["key"] == "mouse":
        if held.button:
            return []
        held.button = a.get("button", "left")
        return [OSEvent("mouse_down", button=held.button, flags=f)]

    if v == "release" and a["key"] == "mouse":
        if not held.button:
            return []
        button, held.button = held.button, None
        return [OSEvent("mouse_up", button=button, flags=f)]

    if v == "hold":
        k = a["key"]
        if k in held.keys:
            return []
        held.keys.append(k)
        return [OSEvent("key_down", keycode=KEY_CODES[k], key=k, flags=held.flags)]

    if v == "release":
        k = a["key"]
        if k == "all":
            return release_all(held)
        if k not in held.keys:
            return []
        held.keys.remove(k)
        return [OSEvent("key_up", keycode=KEY_CODES[k], key=k, flags=held.flags)]

    if v == "wait":
        return [OSEvent("sleep", ms=a["ms"])]

    return []  # say, done, note, task, inspect: no OS input


def release_all(held: HeldState) -> list[OSEvent]:
    evs = []
    if held.button:
        evs.append(OSEvent("mouse_up", button=held.button))
        held.button = None
    while held.keys:
        k = held.keys.pop()
        evs.append(OSEvent("key_up", keycode=KEY_CODES[k], key=k, flags=held.flags))
    return evs
