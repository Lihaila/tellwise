"""Voice picks a transcriber from the keys the user has."""
import base64

import pytest

from freefall.audio.stt import GeminiTranscription, NoSTT, OpenAITranscription, QwenASR, auto_stt, make_stt
from freefall.config import Config

KEYS = ["OPENAI_API_KEY", "DASHSCOPE_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "ZHIPUAI_API_KEY", "ZAI_API_KEY"]


@pytest.fixture
def no_keys(monkeypatch):
    for k in KEYS:
        monkeypatch.delenv(k, raising=False)
    return monkeypatch


def cfg(provider):
    c = Config()
    c.provider = provider
    return c


def test_prefers_the_planner_vendor(no_keys):
    no_keys.setenv("OPENAI_API_KEY", "a")
    no_keys.setenv("DASHSCOPE_API_KEY", "b")
    assert auto_stt(cfg("openai:gpt-6-luna")) == "openai:gpt-4o-mini-transcribe"
    assert auto_stt(cfg("qwen:qwen-vl-max")) == "qwen:qwen3-asr-flash"


def test_borrows_another_key_when_the_planner_cannot_transcribe(no_keys):
    no_keys.setenv("ZHIPUAI_API_KEY", "z")
    assert auto_stt(cfg("deepseek:deepseek-flash")) == "glm:glm-asr-2512"
    no_keys.setenv("DASHSCOPE_API_KEY", "q")
    assert auto_stt(cfg("kimi:kimi-k2.6")) == "qwen:qwen3-asr-flash"


def test_no_key_means_on_device(no_keys):
    with pytest.raises(NoSTT):
        auto_stt(cfg("ollama:qwen2.5vl:7b"))
    with pytest.raises(NoSTT):
        make_stt("auto", cfg("ollama:qwen2.5vl:7b"))


def test_backends_and_payloads(no_keys):
    no_keys.setenv("DASHSCOPE_API_KEY", "q")
    no_keys.setenv("GEMINI_API_KEY", "g")
    no_keys.setenv("ZHIPUAI_API_KEY", "z")
    c = Config()
    q = make_stt("qwen:qwen3-asr-flash", c)
    assert isinstance(q, QwenASR) and "dashscope.aliyuncs.com" in q.base_url
    part = q.payload(b"\0\0" * 240, 24000)["messages"][0]["content"][0]
    assert part["type"] == "input_audio" and part["input_audio"]["data"].startswith("data:audio/wav;base64,")
    g = make_stt("gemini:gemini-3.1-flash-lite", c)
    assert isinstance(g, GeminiTranscription)
    wav = base64.b64decode(g.payload(b"\0\0" * 240, 24000)["contents"][0]["parts"][0]["inline_data"]["data"])
    assert wav[:4] == b"RIFF"
    z = make_stt("glm:glm-asr-2512", c)
    assert isinstance(z, OpenAITranscription) and "open.bigmodel.cn" in z.base_url and z.vendor == "glm"
