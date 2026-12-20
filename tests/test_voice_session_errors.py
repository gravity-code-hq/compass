"""Push-to-talk errors should say which part failed, even in the 40-character overlay."""

import asyncio
from unittest.mock import AsyncMock, patch

import httpx
import pytest

from compass.audio import stt
from compass.config import Config
from compass.server.session import Session

SPEECH = b"\x00\x10\x00\xf0" * 80


@pytest.fixture
def session(monkeypatch):
    monkeypatch.setenv("OPENAI_API_KEY", "test-key")
    s = Session(Config())
    s.emit = AsyncMock()
    yield s
    asyncio.run(s.close())


@pytest.mark.parametrize(
    ("failure", "reason"),
    [
        (503, "HTTP 503"),
        (httpx.ReadTimeout("private address"), "timed out"),
        (httpx.ConnectError("private address"), "reach"),
        (httpx.ReadError("private address"), "connection"),
        (RuntimeError("private provider detail"), "Transcription failed"),
    ],
)
def test_transcription_failure_and_retry(session, monkeypatch, failure, reason):
    session.start = AsyncMock()
    replies = iter([failure, 200])

    def respond(request):
        reply = next(replies)
        if isinstance(reply, Exception):
            raise reply
        return httpx.Response(reply, json={"text": "try again"} if reply == 200 else {"error": "private response"})

    async def run():
        async with httpx.AsyncClient(transport=httpx.MockTransport(respond)) as client:
            monkeypatch.setattr(stt, "client", lambda _: client)
            await session.listen(SPEECH)
            session.start.assert_not_awaited()
            session.emit.assert_awaited_once()
            message = session.emit.await_args.kwargs["message"]
            assert reason in message[:40] and "private" not in message

            await session.listen(SPEECH)
            session.start.assert_awaited_once()
            assert session.start.await_args.args[0] == "try again"

    asyncio.run(run())


@pytest.mark.parametrize(
    ("text", "action", "message"),
    [
        ("private", "start", "Speech recognized. Task did not start."),
        ("stop", "stop", "Heard stop. Could not stop the task."),
    ],
)
def test_error_after_transcription_does_not_blame_speech(session, text, action, message):
    session.cfg.stt = f"fake:{text}"
    with patch.object(session, action, side_effect=RuntimeError("HTTP 503 private planner error")) as attempt:
        asyncio.run(session.listen(SPEECH))
        attempt.assert_awaited_once()
    session.emit.assert_awaited_once_with("error", code="audio", message=message)
