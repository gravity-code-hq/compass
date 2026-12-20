"""The request queue: what the user asks while a task runs waits its turn,
unless it corrects the running task (`steers`): that one changes its course.

Pure helpers for the session: a short name for a waiting request, and the few
spoken or typed phrases that manage the queue without a model.

Every control phrase names the queue ("queue" or "queued"). A request that
only starts with "cancel" or "skip" ("cancel the 3 pm meeting") is therefore
never taken for one, and none is read as control while nothing waits.
English only: in another language the queue is managed from the task list.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

# Requests waiting behind the running task. One more is refused: a longer
# list is a plan the user should give as one request.
MAX_QUEUED = 8
NAME_WORDS = 3
NAME_CHARS = 32

_FILLER = frozenset(
    "a an the to of in on at for my me please and then can could you would will i it this that with as from about into up".split()
)
_WORD = re.compile(r"[^\W_]+(?:['’][^\W_]+)?")
_ORDINALS = {
    "next": 0,
    "first": 0,
    "1st": 0,
    "second": 1,
    "2nd": 1,
    "third": 2,
    "3rd": 2,
    "fourth": 3,
    "4th": 3,
    "last": -1,
}
_DROP = r"(?:cancel|skip|drop|remove|delete|dismiss)"
_RUN = r"(?:do|run|start)"
_NOUN = r"(?:task|tasks|request|requests|one|ones|thing|things|item|items)"
_CLEAR = re.compile(
    rf"(?:clear|empty|cancel|drop|stop) (?:the |my |whole |entire )*queue"
    rf"|{_DROP} (?:all |every |everything )?(?:the |my )?queued(?: {_NOUN})?"
    rf"|{_DROP} (?:all |every |everything )(?:the |my )?(?:{_NOUN} )?(?:in|from) (?:the |my )?queue"
)
_DISMISS = re.compile(rf"{_DROP} (?P<ref>.+)")
_PROMOTE = re.compile(rf"{_RUN} (?P<ref>.+?) (?P<when>now|next|first)")

# A request that opens with one of these is about the task that is running,
# not a new one: "actually use the blue one", "no, the second tab", "wait,
# not that file", "make it bold instead". It goes to the running task. Any
# other request waits its turn as before. English only, like the phrases
# above: in another language a correction waits, or the user stops the task.
_STEER = re.compile(
    r"(?:actually|no|nope|wait|hold on|instead|rather|sorry|oops|wrong|i meant?|i said|"
    r"not (?:that|this|the|there|here)|(?:make|change|do|try|use|put|move|keep|leave|call|name) (?:it|that|this|them)|"
    r"(?:the )?other one|go back|undo (?:that|it|this)|try again|scroll (?:up|down|back)? ?(?:more|further|again))\b"
)
_STEER_END = re.compile(r".*\b(?:instead|not that|i meant?)")


def steers(text: str) -> bool:
    """Is `text`, said while a task runs, a correction for that task?"""
    said = " ".join(words(text))
    if said.startswith("please "):
        said = said[len("please ") :]
    return bool(said) and bool(_STEER.match(said) or _STEER_END.fullmatch(said))


class NoMatch(ValueError):
    """A queue phrase that names no waiting request, or more than one."""


@dataclass(frozen=True)
class Control:
    """clear: dismiss every waiting request. dismiss: only `ids`.
    front: `ids` run next. now: `ids` run now, in place of the running task."""

    op: str
    ids: tuple[int, ...] = ()


def words(text: str) -> list[str]:
    return [w.lower().replace("’", "'") for w in _WORD.findall(text)]


def short_name(title: str) -> str:
    """A few words to call a waiting request by: its first NAME_WORDS words
    that carry meaning ("Export the report as a PDF" -> "export report pdf")."""
    all_words = words(title)
    kept = [w for w in all_words if w not in _FILLER] or all_words
    return " ".join(kept[:NAME_WORDS])[:NAME_CHARS].strip()


def listing(queued: list[tuple[int, str]]) -> str:
    """`1. export report pdf; 2. email sam`: the waiting requests, in run order."""
    return "; ".join(f"{i}. {short_name(title) or 'request'}" for i, (_, title) in enumerate(queued, 1))


def _reference(ref: str) -> tuple[str, bool]:
    """(`ref` without its queue words, whether it had any): `the queued
    export one`, `export from the queue` and `the next queued task` all name
    the queue; `the export one` does not."""
    out, n = re.subn(r"\b(?:(?:that is |that's )?(?:in|from|of) (?:the |my )?queue|queued)\b", " ", ref)
    return " ".join(out.split()), n > 0


def _resolve(ref: str, queued: list[tuple[int, str]]) -> int:
    said = [w for w in words(ref) if w not in _FILLER and not re.fullmatch(_NOUN, w)]
    if not said or (len(said) == 1 and said[0] in _ORDINALS):
        at = _ORDINALS[said[0]] if said else 0
        if not -len(queued) <= at < len(queued):
            raise NoMatch(f"Only {len(queued)} waiting: {listing(queued)}.")
        return queued[at][0]
    hits = [key for key, title in queued if set(said) <= set(words(title))]
    if len(hits) != 1:
        which = "No waiting request matches" if not hits else "More than one waiting request matches"
        raise NoMatch(f"{which} “{' '.join(said)[:60]}”. Waiting: {listing(queued)}.")
    return hits[0]


def control(text: str, queued: list[tuple[int, str]]) -> Control | None:
    """The queue action `text` asks for, or None when it is an ordinary
    request. `queued`: (task id, title) of the waiting requests in run order.
    Raises NoMatch when the phrase is about the queue but names nothing in it."""
    if not queued:
        return None
    said = " ".join(words(text))
    if said.startswith("please "):
        said = said[len("please ") :]
    if _CLEAR.fullmatch(said):
        return Control("clear", tuple(key for key, _ in queued))
    if m := _PROMOTE.fullmatch(said):
        ref, named = _reference(m["ref"])
        if named:
            return Control("now" if m["when"] == "now" else "front", (_resolve(ref, queued),))
    if m := _DISMISS.fullmatch(said):
        ref, named = _reference(m["ref"])
        if named:
            return Control("dismiss", (_resolve(ref, queued),))
    return None
