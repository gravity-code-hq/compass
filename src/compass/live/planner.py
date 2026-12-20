"""A Live session on any planner model.

Gemini Live and OpenAI Realtime hear audio and call functions themselves.
Every other model (Claude, anything on OpenRouter, a model on this computer)
reads text and pictures and writes text. This backend gives such a model the
same always-on session, so Live mode does not depend on one company's
realtime API:

    mic PCM ─> EnergyVAD ─> end of speech ─> speech-to-text ─> the user's words
    screen frames ─> the newest one is kept
                                │
          the words + the newest frame ─> Provider.stream (any model)
                                │
          its reply, line by line: act lines, find/check/say/draw/task lines
          become tool calls for the LiveAgent; anything else is its reply
                                │
          the tools' results + a new frame ─> the model again, until it has
          nothing more to run

From the LiveAgent's side it is one more LiveBackend: the same events, the
same tools, the same safety gate. What differs is who notices the end of
speech (here, on this computer) and that the model sees one picture per
turn instead of a stream of them.

Talking over it works as on a full-duplex model: speech that starts while a
turn runs ends that turn, and the LiveAgent stops the tools still running.
"""

from __future__ import annotations

import asyncio
import json
import re
from contextlib import suppress
from typing import AsyncIterator, Sequence

from ..audio.stt import STT, make_stt, missing_key
from ..audio.vad import EnergyVAD
from ..commands import VERB_ALIASES, _unquote
from ..providers.base import Provider
from ..types import Frame, Message, ToolSpec
from .base import LiveEvent, Usage

# How a model without function calling uses the tools. Added to the Live prompt.
FORMAT = """

You cannot call functions in this session. To use a tool, write it on a line of its own, exactly like this:
  click @"search field"      (any act line: click, double, move, scroll, type, press, wait)
  find "target"
  check "question"
  say "text"
  draw circle @"target" 30   (the word draw, then any draw line)
  task delegate "text"       (also: task add "text", task status, task stop)
The lines run in the order you write them. When they have run you get their results and a new screenshot, and you write more lines or finish. Everything else you write is shown to the user as your reply: a few words, or nothing when the action speaks for itself. Never start a reply sentence with a tool word. You get what the user said as text, and one screenshot of the screen as it is now."""

AUDIO_RATE = 16_000
MAX_ROUNDS = 8  # model calls for one thing the user said
HISTORY = 24  # messages kept besides the system prompt
MAX_TOKENS = 500
RESULT_CHARS = 600
GO_ON = "The screenshot shows the screen now. Go on, or finish with a few words (or nothing) when it is done."

_NOISE = r"^\s*(?:[-*•>]+\s*|\d{1,2}[.)]\s+)?`*"
_WORD = re.compile(_NOISE + r"([A-Za-z_]+)\b[:]?[ \t]*(.*?)`*\s*$", re.S)
_REF = r"@(?:\"[^\"]+\"|'[^']+'|t\d+\b)"
# An act line only in its exact form, so a reply sentence that happens to
# start with "press" or "type" is never run as a command.
_ACT_FORMS = {
    "click": re.compile(rf"{_REF}(?:\s+(?:left|right|middle))?(?:\s+x\d)?"),
    "double": re.compile(_REF),
    "move": re.compile(_REF),
    "scroll": re.compile(rf"{_REF}\s+-?\d{{1,4}}\s+-?\d{{1,4}}"),
    "drag": re.compile(rf"{_REF}\s+{_REF}"),
    "type": re.compile(r"\"(?:[^\"\\]|\\.)*\"|'(?:[^'\\]|\\.)*'"),
    "press": re.compile(r"\S{1,40}"),
    "hold": re.compile(r"\S{1,40}(?:\s+(?:left|right|middle))?"),
    "release": re.compile(r"\S{1,40}(?:\s+(?:left|right|middle))?"),
    "wait": re.compile(r"\d{1,5}"),
    "open": re.compile(r"\"[^\"]+\"|'[^']+'"),
}
_QUOTED = re.compile(r"\"(?:[^\"\\]|\\.)*\"|'(?:[^'\\]|\\.)*'")
_TASK = re.compile(r"(delegate|add|status|stop)\b\s*(.*)", re.I | re.S)


def read_line(line: str) -> tuple[str, dict] | str | None:
    """One line of the model's reply: (tool name, arguments) for a tool line,
    the text for a line of its reply, None for an empty line."""
    text = line.strip()
    if not text or set(text) <= {"`"}:
        return None
    m = _WORD.match(line)
    if not m:
        return text
    word, rest = m[1].lower(), m[2].strip()
    verb = VERB_ALIASES.get(word, word)
    form = _ACT_FORMS.get(verb)
    if form is not None and form.fullmatch(rest):
        return "act", {"lines": [f"{verb} {rest}"]}
    if word in ("find", "check", "say") and _QUOTED.fullmatch(rest):
        key = {"find": "target", "check": "question", "say": "text"}[word]
        return word, {key: _unquote(rest)}
    if word == "draw" and rest:
        return "draw", {"lines": [rest]}
    if word == "task" and (t := _TASK.fullmatch(rest)):
        op, arg = t[1].lower(), t[2].strip()
        if op in ("status", "stop") and not arg:
            return "task", {"op": op}
        if op in ("delegate", "add") and _QUOTED.fullmatch(arg):
            return "task", {"op": op, "text": _unquote(arg)}
    return text


class PlannerLiveBackend:
    max_fps = 2.0  # frames only replace the one kept here: nothing is sent until a turn
    burst_fps = 4.0
    audio_rate = AUDIO_RATE
    prefers_crops = False
    full_duplex = True  # no server tells us the user spoke: the LiveAgent stops its tools itself

    def __init__(self, spec: str, provider: Provider, stt: STT, *, silence_ms: int = 500):
        self.model = spec
        self.name = f"planner:{spec}"
        self.provider = provider
        self.stt = stt
        # Not below the VAD's measured floor (audio/vad.py): shorter cuts words off.
        self.vad = EnergyVAD(rate=AUDIO_RATE, hangover_ms=max(500, silence_ms))
        self.q: asyncio.Queue[LiveEvent] = asyncio.Queue()
        self.system = ""
        self.history: list[Message] = []
        self.frame: Frame | None = None
        self.frames_sent = 0
        self._turn: asyncio.Task | None = None
        self._hearing: set[asyncio.Task] = set()
        self._waiting: dict[str, asyncio.Future] = {}
        self._calls = 0
        self._closed = False

    # ------------------------------------------------------------ LiveBackend
    async def connect(self, system: str, tools: Sequence[ToolSpec]) -> None:
        if missing_key(self.stt):
            raise ValueError("Live on this model needs speech-to-text: add its key in Settings > Models")
        self.system = system + FORMAT

    async def send_audio(self, pcm: bytes, rate: int) -> None:
        for ev in self.vad.feed(pcm, emit_speech=False):
            if ev.kind == "start":
                await self._interrupt()
                await self.q.put(LiveEvent("activity", active=True))
            elif ev.kind == "end":
                await self.q.put(LiveEvent("activity", active=False))
                t = asyncio.create_task(self._heard(ev.pcm))
                self._hearing.add(t)
                t.add_done_callback(self._hearing.discard)

    async def send_frame(self, frame: Frame, note: str = "") -> bool:
        self.frame = frame
        self.frames_sent += 1
        return True

    async def send_text(self, text: str) -> None:
        """A note from Compass (a delegated task ended): the model answers it."""
        await self._interrupt()
        self._start(text)

    async def send_tool_result(self, call_id: str, name: str, result: dict) -> None:
        future = self._waiting.pop(call_id, None)
        if future is not None and not future.done():
            future.set_result(result)

    async def events(self) -> AsyncIterator[LiveEvent]:
        while True:
            ev = await self.q.get()
            yield ev
            if ev.kind == "closed":
                return

    async def close(self) -> None:
        if self._closed:
            return
        self._closed = True
        tasks = [t for t in (self._turn, *self._hearing) if t is not None and not t.done()]
        for t in tasks:
            t.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
        await self.q.put(LiveEvent("closed"))

    # ------------------------------------------------------------------ turns
    async def _interrupt(self) -> None:
        """The user started talking (or a newer request arrived): what the
        model was doing for the last one ends here."""
        turn, self._turn = self._turn, None
        if turn is None or turn.done():
            return
        turn.cancel()
        with suppress(asyncio.CancelledError, Exception):
            await turn
        await self.q.put(LiveEvent("interrupted"))

    async def _heard(self, pcm: bytes) -> None:
        try:
            text = (await self.stt.transcribe(pcm, AUDIO_RATE)).strip()
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            await self.q.put(LiveEvent("error", text=f"speech-to-text: {type(exc).__name__}: {exc}"[:200]))
            return
        if not text or self._closed:
            return
        await self.q.put(LiveEvent("transcript_in", text=text, final=True))
        await self._interrupt()
        self._start(text)

    def _start(self, text: str) -> None:
        self._turn = asyncio.create_task(self._run(text))

    async def _run(self, text: str) -> None:
        self.history.append(Message("user", text))
        try:
            for _ in range(MAX_ROUNDS):
                reply, results = await self._round()
                self.history.append(Message("assistant", reply or "(nothing)"))
                if not results:
                    break
                self.history.append(Message("user", "\n".join(results) + "\n" + GO_ON))
        except asyncio.CancelledError:
            # A turn cut short must not leave the history ending on the
            # model's side of a half-finished exchange.
            if self.history and self.history[-1].role == "assistant":
                self.history.append(Message("user", "(the user interrupted here)"))
            raise
        except Exception as exc:
            await self.q.put(LiveEvent("error", text=f"{type(exc).__name__}: {exc}"[:200]))
        finally:
            del self.history[:-HISTORY]
            while self.history and self.history[0].role != "user":
                del self.history[0]
        await self.q.put(LiveEvent("turn_complete"))

    async def _round(self) -> tuple[str, list[str]]:
        """One model call: its reply text, and the results of the tool lines
        in it (empty when it ran nothing)."""
        frame = self.frame
        messages = [Message("system", self.system), *self.history]
        lines: asyncio.Queue[str | None] = asyncio.Queue()
        said: list[str] = []

        async def read() -> None:
            buffer = ""
            try:
                async for chunk in self.provider.stream(
                    messages, images=[frame] if frame is not None else [], max_tokens=MAX_TOKENS
                ):
                    said.append(chunk)
                    buffer += chunk
                    while "\n" in buffer:
                        line, buffer = buffer.split("\n", 1)
                        lines.put_nowait(line)
                if buffer.strip():
                    lines.put_nowait(buffer)
            finally:
                lines.put_nowait(None)

        reader = asyncio.create_task(read())
        results: list[str] = []
        batch: tuple[str, dict] | None = None  # act or draw lines in a row run as one call
        failed = False

        async def flush() -> None:
            nonlocal batch, failed
            if batch is None:
                return
            (name, args), batch = batch, None
            result = await self._call(name, args)
            results.append(f"[result of {name}] {json.dumps(result, ensure_ascii=False)[:RESULT_CHARS]}")
            if result.get("ok") is False:
                failed = True

        try:
            while (line := await lines.get()) is not None:
                got = read_line(line)
                if got is None:
                    continue
                if failed:
                    # Written before the model knew the step above failed.
                    if not isinstance(got, str):
                        results.append(f"[not run, the step before it failed] {line.strip()[:200]}")
                    continue
                if isinstance(got, str):
                    await flush()
                    if not failed:
                        await self.q.put(LiveEvent("transcript_out", text=got + " "))
                    continue
                name, args = got
                if batch is not None and batch[0] == name and name in ("act", "draw"):
                    batch[1]["lines"].extend(args["lines"])
                    continue
                await flush()
                if failed:
                    results.append(f"[not run, the step before it failed] {line.strip()[:200]}")
                else:
                    batch = (name, args)
            await flush()
            await reader
        finally:
            if not reader.done():
                reader.cancel()
                with suppress(asyncio.CancelledError, Exception):
                    await reader
            t = getattr(self.provider, "timing", None)
            if t is not None:
                usage = Usage(in_text=t.input_tokens or 0, out_text=t.output_tokens or 0)
                self.q.put_nowait(LiveEvent("usage", usage=usage))
        return "".join(said).strip(), results

    async def _call(self, name: str, args: dict) -> dict:
        self._calls += 1
        call_id = f"p_{self._calls}"
        future = self._waiting[call_id] = asyncio.get_running_loop().create_future()
        try:
            await self.q.put(LiveEvent("tool_call", call_id=call_id, name=name, args=args))
            return await future
        finally:
            self._waiting.pop(call_id, None)


def create(model: str, config, silence_ms: int = 500, **kw) -> PlannerLiveBackend:
    """`model` is a whole planner spec: `anthropic:claude-haiku-5-5`."""
    from ..providers import get_provider

    if not model:
        model = config.provider
    return PlannerLiveBackend(model, get_provider(model, config), make_stt(config.stt, config), silence_ms=silence_ms)
