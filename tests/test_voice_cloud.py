"""Cloud transcription and spoken language settings."""

import asyncio
from pathlib import Path

import httpx
import pytest

from compass.audio.stt import OpenAITranscription, language_name, make_stt, normalize_language
from compass.brain.prompt import system_prompt
from compass.cli import build_parser, main, serve_notes
from compass.config import Config
from compass.decide.local import LocalDecider, risk_level
from compass.decide import base as dq


def test_language_codes_normalize_and_reject_junk():
    assert normalize_language("") == "" and normalize_language("auto") == ""
    assert normalize_language("ES") == "es" and normalize_language("pt-BR") == "pt"
    assert normalize_language("pt_BR") == "pt" and normalize_language("zh-Hans") == "zh"
    assert language_name("es") == "Spanish" and language_name("hi") == "Hindi"
    for bad in ("--provider", "español", "e", "es es", "12"):
        with pytest.raises(ValueError):
            normalize_language(bad)
    with pytest.raises(SystemExit):
        main(["doctor", "--stt-language", "--bad--"])


def test_planner_prompt_names_the_language_and_keeps_commands_english():
    plain = system_prompt()
    assert "any language" in plain and "Language: the user speaks" not in plain
    es = system_prompt(language="es")
    assert "the user speaks Spanish" in es and "Command words stay in English" in es
    assert system_prompt(language="ja").count("Japanese") >= 2


def test_cloud_transcription_gets_the_language_too(monkeypatch):
    seen = {}

    def handler(request: httpx.Request):
        seen["body"] = request.read()
        seen["url"] = str(request.url)
        return httpx.Response(200, json={"text": "hola"})

    urls = []

    def fake_client(base_url=""):
        urls.append(base_url)
        return httpx.AsyncClient(transport=httpx.MockTransport(handler))

    monkeypatch.setattr("compass.audio.stt.client", fake_client)
    monkeypatch.setenv("OPENAI_API_KEY", "sk-test-0000000000000000")
    cfg = Config(stt="openai:gpt-4o-mini-transcribe", stt_language="pt-BR")
    cfg.stt_language = normalize_language(cfg.stt_language)
    stt = make_stt(cfg.stt, cfg)
    assert isinstance(stt, OpenAITranscription)
    assert asyncio.run(stt.transcribe(b"\0\0" * 1600, 16000)) == "hola"
    assert stt.last_request["language"] == "pt"
    assert b'name="language"\r\n\r\npt\r\n' in seen["body"]
    assert seen["url"].endswith("/audio/transcriptions") and urls == ["https://api.openai.com/v1"]


def test_gemini_transcription_names_the_language_in_its_prompt():
    from compass.audio.stt import GeminiTranscription

    es = make_stt("gemini:gemini-3.5-flash-lite", Config(stt_language="es"))
    assert isinstance(es, GeminiTranscription) and es.prompt.startswith("The speaker uses Spanish.")
    assert make_stt("gemini:x", Config()).prompt == GeminiTranscription._PROMPT


def test_offline_decider_hears_requests_and_risk_in_other_languages():
    d = LocalDecider()

    def addressed(text):
        return asyncio.run(d.decide([dq.addressed_to_agent()], text=text))[0].probability

    for text in (
        "abre una pestaña nueva",
        "ouvre un nouvel onglet",
        "öffne einen neuen Tab",
        "abra uma nova aba",
        "открой новую вкладку",
        "افتح علامة تبويب جديدة",
        "नया टैब खोलो",
        "打开一个新标签页",
        "新しいタブを開いて",
        "새 탭 열어줘",
    ):
        assert addressed(text) > 0.5, text
    assert addressed("yeah see you tomorrow") < 0.5
    assert addressed("we had such a nice day") < 0.5
    for text in ("I'll procure the parts", "they formed a clique", "I've a feeling it will rain"):
        assert addressed(text) < 0.5, text
    for text in (
        "envía el correo",
        "supprime le fichier",
        "lösche alles",
        "pague a conta",
        "удали файл",
        "احذف الملف",
        "फ़ाइल हटाओ",
        "删除文件",
        "ファイルを削除",
        "파일 삭제",
    ):
        assert risk_level(text) == 4.0, text


# ------------------------------------------------- the done checks, offline
def _fake_capture(monkeypatch):
    from PIL import Image

    from compass.types import DisplayGeometry

    class Backend:
        name = "test"

        def grab(self, display, max_edge):
            return Image.new("RGB", (320, 200), "white")

    display = DisplayGeometry(1, 0, 0, 320, 200, 1.0)
    monkeypatch.setattr("compass.capture.backends.make_backend", lambda *a, **k: Backend())
    monkeypatch.setattr("compass.capture.displays.pick_display", lambda *a, **k: display)
    monkeypatch.setattr("compass.capture.displays.cursor_position", lambda: (10.0, 10.0))


I18N = Path(__file__).resolve().parents[1] / "docs" / "i18n"  # dev repo only, not exported


@pytest.mark.skipif(not I18N.is_dir(), reason="translated quick starts live in the dev repo docs/")
@pytest.mark.parametrize("code", ["es", "fr", "de", "pt-BR", "ar", "hi", "zh", "ja", "ko", "ru"])
def test_translated_quick_starts_match_the_product(code):
    import re

    text = (I18N / f"{code}.md").read_text()
    assert f"--stt-language {code}" in text
    assert "Settings > Voice > Language >" in text and "(../voice.md)" in text and "Esc" in text
    assert "make app" in text and "dry run" in text
    request = re.search(r'--text "([^"]+)"', text).group(1)
    assert asyncio.run(LocalDecider().decide([dq.addressed_to_agent()], text=request))[0].probability > 0.5
    name = re.search(r"Language > ([A-Za-z ()]+?)[.。]", text).group(1)
    assert name in {
        "Spanish",
        "French",
        "German",
        "Portuguese (Brazil)",
        "Arabic",
        "Hindi",
        "Chinese",
        "Japanese",
        "Korean",
        "Russian",
    }
    assert f"[{code}.md]({code}.md)" in (I18N / "README.md").read_text()


def test_cli_flags_exist():
    for argv in (
        ["run", "--stt-language", "es"],
        ["serve", "--stt-language", "fr"],
        ["doctor", "--stt", "deepseek:asr"],
    ):
        assert build_parser().parse_args(argv).stt_language in {"es", "fr", None}


@pytest.mark.parametrize("spec", ["openai-compatible:local", "unknown:offline"])
def test_unsupported_transcription_services_are_rejected(spec, monkeypatch):
    monkeypatch.setenv("DEEPSEEK_API_KEY", "test")
    cfg = Config(provider="deepseek:test", stt=spec)
    with pytest.raises(ValueError, match="unknown STT"):
        make_stt(spec, cfg)
    with pytest.raises(ValueError, match="unknown STT"):
        serve_notes(cfg)


def test_cloud_transcription_cannot_be_redirected_to_a_local_server(monkeypatch):
    monkeypatch.setenv("COMPASS_OPENAI_BASE_URL", "http://127.0.0.1:8000/v1")
    with pytest.raises(ValueError, match="default OpenAI endpoint"):
        make_stt(Config().stt, Config())


def test_invalid_service_prevents_starting_with_an_unexpected_recipient(capsys):
    assert main(["serve", "--stt", "unknown:offline"]) == 2
    assert "speech-to-text: unknown STT" in capsys.readouterr().err
