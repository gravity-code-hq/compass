"""Live mode on any planner model (live/planner.py): offline, a scripted
provider and a fake recognizer. No network, no real input."""

import array
import asyncio
import json
import math
from io import BytesIO
from unittest.mock import AsyncMock

import pytest
from PIL import Image

from compass.audio.stt import FakeSTT, OpenAITranscription
from compass.config import Config
from compass.live import LiveAgent, make_backend, planner_spec
from compass.live.gemini import GeminiLiveBackend
from compass.live.openai import OpenAIRealtimeBackend
from compass.live.planner import AUDIO_RATE, FORMAT, GO_ON, MAX_ROUNDS, PlannerLiveBackend, read_line
from compass.providers.fake import FakeProvider
from compass.server.session import Session
from compass.types import Frame


def tone(seconds, rate=AUDIO_RATE):
    n = int(seconds * rate)
    return array.array("h", (int(0.3 * 32767 * math.sin(2 * math.pi * 220 * i / rate)) for i in range(n))).tobytes()


def silence(seconds, rate=AUDIO_RATE):
    return b"\0" * (int(seconds * rate) * 2)


def frame(seq=1):
    b = BytesIO()
    Image.new("RGB", (64, 48), "black").save(b, "JPEG")
    return Frame(b.getvalue(), 64, 48, float(seq), seq=seq)


def backend(*scripts, heard="search for Jev"):
    provider = FakeProvider(script=list(scripts))
    return PlannerLiveBackend("fake:scripted", provider, FakeSTT(heard)), provider


async def speak(b, seconds=1.0):
    """One spoken request: a tone, then enough quiet for the VAD to close it."""
    for pcm in (tone(seconds), silence(0.8)):
        for i in range(0, len(pcm), 3200):  # 100 ms chunks, as a microphone sends them
            await b.send_audio(pcm[i : i + 3200], AUDIO_RATE)


async def drain(b, answers=None, until="turn_complete"):
    """The backend's events up to `until`; each tool call is answered from
    `answers` (name -> result), ok by default."""
    out = []
    async with asyncio.timeout(3):
        async for ev in b.events():
            out.append(ev)
            if ev.kind == "tool_call":
                await b.send_tool_result(ev.call_id, ev.name, (answers or {}).get(ev.name, {"ok": True}))
            if ev.kind == until:
                return out


# ------------------------------------------------------------------ the reply's lines


@pytest.mark.parametrize(
    ("line", "tool", "args"),
    [
        ('click @"search field"', "act", {"lines": ['click @"search field"']}),
        ("- click @t3 right", "act", {"lines": ["click @t3 right"]}),
        ('type "Jev"', "act", {"lines": ['type "Jev"']}),
        ("press cmd+a", "act", {"lines": ["press cmd+a"]}),
        ('hover @"File menu"', "act", {"lines": ['move @"File menu"']}),
        ('scroll @"results" 0 5', "act", {"lines": ['scroll @"results" 0 5']}),
        ("wait 300", "act", {"lines": ["wait 300"]}),
        ('find "second result"', "find", {"target": "second result"}),
        ('check "Is the list empty?"', "check", {"question": "Is the list empty?"}),
        ('say "Saved it."', "say", {"text": "Saved it."}),
        ('draw circle @"Save" 30', "draw", {"lines": ['circle @"Save" 30']}),
        ('task delegate "book the flight"', "task", {"op": "delegate", "text": "book the flight"}),
        ("task status", "task", {"op": "status"}),
    ],
)
def test_a_tool_line_becomes_a_tool_call(line, tool, args):
    assert read_line(line) == (tool, args)


@pytest.mark.parametrize(
    "line",
    [
        "Done.",
        "Press enter to confirm it.",
        "type your name here",
        "wait a moment",
        "Click the blue button when you are ready",
        "find the file you want",
        "task delegate",
        "open the settings and look",
    ],
)
def test_a_sentence_that_starts_with_a_tool_word_is_only_a_reply(line):
    assert read_line(line) == line


def test_empty_lines_and_code_fences_are_nothing():
    assert read_line("") is None and read_line("   ") is None and read_line("```") is None


# ------------------------------------------------------------------ one session


def test_speech_becomes_words_then_tool_calls_then_a_reply():
    async def run():
        b, provider = backend('click @"search field"\ntype "Jev"\npress enter\n', "Searching for Jev.\n")
        await b.connect("SYSTEM", [])
        await b.send_frame(frame(7))
        await speak(b)
        events = await drain(b)
        await b.close()
        return b, provider, events

    b, provider, events = asyncio.run(run())
    kinds = [e.kind for e in events if e.kind != "usage"]
    assert kinds == ["activity", "activity", "transcript_in", "tool_call", "transcript_out", "turn_complete"]
    assert (events[0].active, events[1].active) == (True, False)
    heard = next(e for e in events if e.kind == "transcript_in")
    assert heard.final and heard.text and "search for Jev".startswith(heard.text)
    call = next(e for e in events if e.kind == "tool_call")
    # Lines in a row run as one act call, in the order they were written.
    assert (call.name, call.args) == ("act", {"lines": ['click @"search field"', 'type "Jev"', "press enter"]})
    assert next(e for e in events if e.kind == "transcript_out").text.strip() == "Searching for Jev."
    # The model got the format, the words, the newest frame, then the results.
    first, second = provider.calls
    assert first["messages"][0].content == "SYSTEM" + FORMAT
    assert first["messages"][-1].content == heard.text and first["images"] == 1
    assert '[result of act] {"ok": true}' in second["messages"][-1].content and GO_ON in second["messages"][-1].content
    assert [m.role for m in b.history] == ["user", "assistant", "user", "assistant"]


def test_lines_after_a_failed_step_do_not_run_and_the_model_is_told():
    async def run():
        b, provider = backend('click @"Send"\nsay "Sent."\npress enter\nAll done.\n', "It was blocked.\n")
        await b.connect("S", [])
        await speak(b)
        events = await drain(b, answers={"act": {"ok": False, "error": "denied: sending needs your OK"}})
        await b.close()
        return provider, events

    provider, events = asyncio.run(run())
    assert [(e.name, e.args) for e in events if e.kind == "tool_call"] == [("act", {"lines": ['click @"Send"']})]
    # Its own "All done." was written before it knew: not shown.
    assert [e.text.strip() for e in events if e.kind == "transcript_out"] == ["It was blocked."]
    told = provider.calls[1]["messages"][-1].content
    assert "denied: sending needs your OK" in told
    assert '[not run, the step before it failed] say "Sent."' in told
    assert "[not run, the step before it failed] press enter" in told


def test_talking_over_it_ends_the_turn_and_starts_the_new_one():
    async def run():
        b, provider = backend('click @"A"\n', "Second answer.\n")
        await b.connect("S", [])
        await speak(b)
        seen = []
        async with asyncio.timeout(3):
            async for ev in b.events():
                seen.append(ev)
                if ev.kind == "tool_call":
                    break  # never answered: the user starts talking instead
        await speak(b)
        seen += await drain(b)
        await b.close()
        return b, provider, seen

    b, provider, seen = asyncio.run(run())
    kinds = [e.kind for e in seen if e.kind != "usage"]
    assert kinds.count("interrupted") == 1 and kinds.index("interrupted") > kinds.index("tool_call")
    assert kinds[-2:] == ["transcript_out", "turn_complete"]
    assert not b._waiting
    # The history never has two model turns in a row, or starts on one.
    roles = [m.role for m in b.history]
    assert roles[0] == "user" and all(a != b_ or a == "user" for a, b_ in zip(roles, roles[1:]))


def test_a_model_that_keeps_calling_tools_is_stopped_after_a_few_rounds():
    async def run():
        b, provider = backend(*["press tab\n"] * (MAX_ROUNDS + 5))
        await b.connect("S", [])
        await speak(b)
        events = await drain(b)
        await b.close()
        return provider, events

    provider, events = asyncio.run(run())
    assert len(provider.calls) == MAX_ROUNDS
    assert sum(e.kind == "tool_call" for e in events) == MAX_ROUNDS


def test_a_failed_model_call_is_an_error_event_and_the_session_lives_on():
    class Broken(FakeProvider):
        async def stream(self, *a, **kw):
            raise RuntimeError("no route to host")
            yield ""

    async def run():
        b = PlannerLiveBackend("fake:x", Broken(), FakeSTT("hello"))
        await b.connect("S", [])
        await speak(b)
        events = await drain(b)
        b.provider = FakeProvider(script=["Hi.\n"])
        await speak(b)
        events += await drain(b)
        await b.close()
        return events

    events = asyncio.run(run())
    assert any(e.kind == "error" and "no route to host" in e.text for e in events)
    assert [e.text.strip() for e in events if e.kind == "transcript_out"] == ["Hi."]


def test_silence_or_unheard_audio_starts_nothing():
    async def run():
        b, provider = backend("Hi.\n", heard="")
        await b.connect("S", [])
        await b.send_audio(silence(2.0), AUDIO_RATE)
        await speak(b)  # heard, but the recognizer returns no words
        await asyncio.sleep(0.05)
        await b.close()
        return provider, [e async for e in b.events()]

    provider, events = asyncio.run(run())
    assert provider.calls == []
    assert [e.kind for e in events] == ["activity", "activity", "closed"]


# ------------------------------------------------------------------ which backend


def test_any_planner_spec_is_a_live_provider_and_realtime_ones_stay(monkeypatch):
    monkeypatch.setenv("OPENAI_API_KEY", "k")
    monkeypatch.setenv("GEMINI_API_KEY", "k")
    cfg = Config(stt="fake:hello")
    for spec, inner in [
        ("anthropic:claude-haiku-5-5", "anthropic:claude-haiku-5-5"),
        ("openrouter:anthropic/claude-haiku-5.5", "openrouter:anthropic/claude-haiku-5.5"),
        ("ollama:qwen3-vl:4b-instruct", "ollama:qwen3-vl:4b-instruct"),
        ("planner:openai:gpt-6-luna", "openai:gpt-6-luna"),
    ]:
        assert planner_spec(spec) == inner
        b = make_backend(spec, cfg)
        assert isinstance(b, PlannerLiveBackend) and b.name == f"planner:{inner}" and b.full_duplex
    for spec in ("gemini-live:gemini-live-1", "openai-realtime:gpt-realtime-2.1", "fake:fixture", None):
        assert planner_spec(spec) is None
    assert isinstance(make_backend("gemini-live:gemini-live-1", cfg), GeminiLiveBackend)
    assert isinstance(make_backend("openai-realtime:gpt-realtime-2.1", cfg), OpenAIRealtimeBackend)
    with pytest.raises(ValueError, match="unknown live provider"):
        make_backend("nosuch:model", cfg)


def test_live_without_a_way_to_hear_says_so_at_connect():
    async def run():
        stt = OpenAITranscription("gpt-4o-mini-transcribe", None, "https://api.openai.com/v1")
        b = PlannerLiveBackend("fake:x", FakeProvider(), stt)
        with pytest.raises(ValueError, match="speech-to-text"):
            await b.connect("S", [])

    asyncio.run(run())


# ------------------------------------------------------------------ with the LiveAgent


def test_the_live_agent_runs_its_tools_and_shows_its_reply():
    async def run():
        s = Session(Config(provider="fake:scripted", decider="local", grounder=""), ws=AsyncMock())
        b, provider = backend('say "Hello there."\n', "Anything else?\n", heard="say hello")
        agent = LiveAgent(s, b, None, None)
        await agent.start()
        try:
            await speak(b)
            async with asyncio.timeout(3):
                while len(provider.calls) < 2 or b._turn is None or not b._turn.done():
                    await asyncio.sleep(0.01)
            await asyncio.sleep(0.05)
        finally:
            await agent.close()
            await s.close()
        return agent, provider, [json.loads(c.args[0]) for c in s.ws.send.await_args_list if isinstance(c.args[0], str)]

    agent, provider, sent = asyncio.run(run())
    assert [c["name"] for c in agent.metrics.tool_calls] == ["say"]
    assert "[result of say]" in provider.calls[1]["messages"][-1].content
    transcripts = [
        (e["data"]["role"], e["data"]["text"].strip(), e["data"]["final"])
        for e in sent
        if e["type"] == "live.transcript"
    ]
    assert ("user", "say hello", True) in transcripts
    assert ("agent", "Anything else?", True) in transcripts
    assert any(e["type"] == "say" and e["data"]["text"] == "Hello there." for e in sent)


def test_another_client_may_pick_live_only_on_a_planner_the_user_configured():
    from compass.server.session import LiveStartError

    async def run(spec):
        cfg = Config(provider="fake:scripted", decider="local", grounder="", stt="fake:hello")
        s = Session(cfg, ws=AsyncMock())
        s.owner = False
        try:
            await s.live_start(provider=spec)
            return s.live.backend.name if s.live else None
        finally:
            await s.close()

    assert asyncio.run(run("planner:fake:scripted")) == "planner:fake:scripted"
    with pytest.raises(LiveStartError, match="not allowed"):
        asyncio.run(run("planner:anthropic:claude-haiku-5-5"))
    with pytest.raises(LiveStartError, match="not allowed"):
        asyncio.run(run("openrouter:anthropic/claude-haiku-5.5"))
