"""The pooled httpx client must not cross event loops.

`_http.client()` pools one AsyncClient per base URL for the whole process.
The CLI runs several `asyncio.run()` blocks (doctor --ping, bench --provider),
so a client created in one loop used to be handed to the next loop, where
httpx fails with "Event loop is closed" before sending anything.
"""

import asyncio
import threading
import time
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

import pytest

from compass.providers._http import _origin, aclose_all, client, post_json, preconnect, sse_json


class _Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        self.rfile.read(int(self.headers.get("content-length", 0)))
        body = b'{"ok": true}'
        self.send_response(200)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


def test_only_loopback_clients_ignore_environment():
    async def check():
        try:
            for host in ("localhost", "127.0.0.2", "[::1]"):
                origin = _origin(f"http://{host}:8080/v1/chat?model=test")
                assert origin == f"http://{host}:8080"
                assert not client(origin).trust_env
            assert client("https://localhost.example.com/v1").trust_env
        finally:
            await aclose_all()

    asyncio.run(check())


def test_loopback_skips_proxy_but_remote_still_uses_it(monkeypatch):
    class Handler(_Handler):
        def do_POST(self):
            self.rfile.read(int(self.headers.get("content-length", 0)))
            # A proxy sees an absolute URL; the origin sees just the path.
            body = b'{"proxy":true}' if self.path.startswith("http://") else b'{"proxy":false}'
            if self.path.endswith("/stream"):
                body = b"data: " + body + b"\n\n"
            self.send_response(200)
            self.send_header("content-length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        local = f"http://127.0.0.1:{server.server_port}"
        for key in ("NO_PROXY", "no_proxy"):
            monkeypatch.delenv(key, raising=False)
        monkeypatch.setenv("http_proxy", local)

        async def check():
            try:
                assert await post_json(local + "/chat", headers={}, payload={}) == {"proxy": False}
                remote = "http://model.invalid/chat"
                assert await post_json(remote, headers={}, payload={}) == {"proxy": True}
                events = sse_json(local + "/stream", headers={}, payload={}, base_url=local)
                assert [event async for event in events] == [{"proxy": False}]
            finally:
                await aclose_all()

        try:
            asyncio.run(check())
        finally:
            server.shutdown()


def test_pooled_client_is_not_reused_across_event_loops():
    server = ThreadingHTTPServer(("127.0.0.1", 0), _Handler)
    server.daemon_threads = True
    server.block_on_close = False  # keep-alive handler threads outlive the test
    threading.Thread(target=server.serve_forever, daemon=True).start()
    url = f"http://127.0.0.1:{server.server_address[1]}/v1/chat"
    try:

        async def call():
            return await post_json(url, headers={}, payload={"q": 1})

        assert asyncio.run(call()) == {"ok": True}
        # A second asyncio.run() is a new loop: reusing the first client fails.
        assert asyncio.run(call()) == {"ok": True}
    finally:
        server.shutdown()
        server.server_close()


def test_loopback_forms_that_skip_the_proxy():
    from compass.config import _is_loopback, ws_proxy

    # IPv4-mapped IPv6 and a fully qualified "localhost." are this Mac too.
    for host in (
        "localhost",
        "LOCALHOST.",
        "localhost.",
        "127.0.0.1",
        "127.9.9.9",
        "::1",
        "[::1]",
        "::ffff:127.0.0.1",
        "[::ffff:127.0.0.1]",
    ):
        assert _is_loopback(host), host
    for host in ("", None, "localhost.example.com", "10.0.0.1", "::ffff:10.0.0.1", "8.8.8.8", "example.com."):
        assert not _is_loopback(host), host
    assert ws_proxy("wss://[::ffff:127.0.0.1]:9/v1") is None
    assert ws_proxy("wss://localhost.:9/v1") is None
    assert ws_proxy("wss://api.example/v1") is True

    # httpx clients follow the same rule: no proxy for these hosts.
    async def check():
        try:
            assert not client("http://[::ffff:127.0.0.1]:8080").trust_env
            assert not client("http://localhost.:8080").trust_env
        finally:
            await aclose_all()

    asyncio.run(check())


class _Streams(BaseHTTPRequestHandler):
    """Counts TCP connections; answers each provider's stream in its own shape."""

    protocol_version = "HTTP/1.1"
    opened: list = []
    heads: list = []
    linger = 0.0  # seconds the stream stays open after it said it was done

    def setup(self):
        super().setup()
        self.opened.append(self.client_address)

    def do_HEAD(self):
        self.heads.append(dict(self.headers))
        self.send_response(404)
        self.send_header("content-length", "0")
        self.end_headers()

    def do_POST(self):
        self.rfile.read(int(self.headers.get("content-length", 0)))
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.send_header("transfer-encoding", "chunked")
        self.end_headers()
        if self.path.endswith("/responses"):
            events = [
                '{"type": "response.output_text.delta", "delta": "click 1 2"}',
                '{"type": "response.completed", "response": {}}',
            ]
        elif self.path.endswith("/messages"):
            events = [
                '{"type": "content_block_delta", "delta": {"type": "text_delta", "text": "click 1 2"}}',
                '{"type": "message_stop"}',
            ]
        else:
            events = ['{"choices": [{"delta": {"content": "click 1 2"}}]}', "[DONE]"]
        for event in events:
            data = f"data: {event}\n\n".encode()
            self.wfile.write(b"%x\r\n%s\r\n" % (len(data), data))
            self.wfile.flush()
        time.sleep(self.linger)
        self.wfile.write(b"0\r\n\r\n")
        self.wfile.flush()

    def log_message(self, *args):
        pass


@contextmanager
def _streams(linger=0.0):
    handler = type("Handler", (_Streams,), {"opened": [], "heads": [], "linger": linger})
    server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    server.daemon_threads = True
    server.block_on_close = False  # keep-alive handler threads outlive the test
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        yield handler, f"http://127.0.0.1:{server.server_port}/v1"
    finally:
        server.shutdown()
        server.server_close()


def _planner(vendor, base):
    from compass.providers.anthropic import AnthropicProvider
    from compass.providers.openai_compatible import OpenAICompatibleProvider
    from compass.providers.openai_responses import OpenAIResponses

    if vendor == "openai":
        return OpenAIResponses("gpt-test", api_key="sk-test", base_url=base)
    if vendor == "anthropic":
        return AnthropicProvider("claude-test", "sk-test", base)
    return OpenAICompatibleProvider("test", "sk-test", base, vendor="openai-compatible")


async def _turn(provider):
    from compass.providers.base import Message

    return "".join([text async for text in provider.stream([Message("user", "hi")])])


@pytest.mark.parametrize("vendor", ["openai", "anthropic", "openai-compatible"])
def test_every_planning_turn_reuses_one_connection(vendor):
    """A stream that stops at its last event used to leave the reply partly
    unread, so httpx closed the connection and each turn paid a new handshake."""

    async def turns(base):
        try:
            provider = _planner(vendor, base)
            return [await _turn(provider) for _ in range(3)]
        finally:
            await aclose_all()

    with _streams() as (server, base):
        assert asyncio.run(turns(base)) == ["click 1 2"] * 3
        assert len(server.opened) == 1


@pytest.mark.parametrize("vendor", ["openai", "anthropic", "openai-compatible"])
def test_preconnect_opens_the_connection_the_first_request_uses(vendor):
    async def first_request(base):
        try:
            provider = _planner(vendor, base)
            await provider.preconnect()
            return await _turn(provider)
        finally:
            await aclose_all()

    with _streams() as (server, base):
        assert asyncio.run(first_request(base)) == "click 1 2"
        assert len(server.opened) == 1
        # The warm-up carries no key.
        (head,) = server.heads
        assert not {"authorization", "x-api-key"} & {name.lower() for name in head}


def test_preconnect_to_a_server_that_is_down_is_silent():
    async def check():
        try:
            await preconnect("http://127.0.0.1:9/v1")  # nothing listens on the discard port
            await preconnect("wss://example.invalid/v1")  # not an HTTP pool: skipped
        finally:
            await aclose_all()

    asyncio.run(check())


@pytest.mark.parametrize("vendor", ["openai", "anthropic", "openai-compatible"])
def test_a_stream_left_open_after_its_last_event_does_not_hold_the_turn(vendor):
    async def timed(base):
        try:
            start = time.monotonic()
            text = await _turn(_planner(vendor, base))
            return text, time.monotonic() - start
        finally:
            await aclose_all()

    with _streams(linger=3.0) as (_, base):
        text, took = asyncio.run(timed(base))
        assert text == "click 1 2"
        assert took < 1.5, f"the turn waited {took:.1f} s for a stream that was already done"
