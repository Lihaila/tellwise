"""Qwen, Kimi, GLM, Doubao and DeepSeek resolve to OpenAI-compatible endpoints."""
import asyncio
import json

import httpx
import pytest

from freefall.brain.loop import format_ax_elements
from freefall.commands import NORM1000, PIXELS, model_space
from freefall.config import Config
from freefall.providers import _http, get_provider
from freefall.providers.base import Message
from freefall.types import Frame


@pytest.mark.parametrize("spec,env,host", [
    ("qwen:qwen-vl-max", "DASHSCOPE_API_KEY", "dashscope.aliyuncs.com"),
    ("kimi:kimi-k2.6", "MOONSHOT_API_KEY", "api.moonshot.cn"),
    ("glm:glm-4.6v", "ZHIPUAI_API_KEY", "open.bigmodel.cn"),
    ("doubao:doubao-seed-2-0-lite-260215", "ARK_API_KEY", "ark.cn-beijing.volces.com"),
    ("deepseek:deepseek-flash", "DEEPSEEK_API_KEY", "api.deepseek.com"),
])
def test_vendor_endpoint_and_key(monkeypatch, spec, env, host):
    monkeypatch.setenv(env, "k-test")
    p = get_provider(spec, Config())
    assert host in p.base_url
    assert p.headers()["authorization"] == "Bearer k-test"
    assert p.name == spec


def test_base_url_override(monkeypatch):
    monkeypatch.setenv("FREEFALL_QWEN_BASE_URL", "https://dashscope-intl.aliyuncs.com/compatible-mode/v1")
    assert "dashscope-intl" in get_provider("qwen:qwen-vl-max", Config()).base_url


def test_coordinate_space(monkeypatch):
    assert model_space("glm-4.6v") == NORM1000
    assert model_space("qwen3-vl-plus") == NORM1000
    assert model_space("doubao-seed-2-0-lite-260215") == NORM1000
    assert model_space("doubao-1-5-vision-pro-32k-250115") == NORM1000
    assert model_space("qwen-vl-max") == PIXELS
    assert model_space("kimi-k2.6") == PIXELS
    monkeypatch.setenv("ARK_API_KEY", "k-test")
    assert get_provider("doubao:ep-20260101-abcde", Config()).coordinate_space == NORM1000


def test_thinking_payload_tuning_and_400_fallback(monkeypatch):
    monkeypatch.setenv("ARK_API_KEY", "k-ark")
    monkeypatch.setenv("MOONSHOT_API_KEY", "k-kimi")
    monkeypatch.setenv("DASHSCOPE_API_KEY", "k-qwen")
    msgs = [Message("user", "click")]
    doubao = get_provider("doubao:doubao-seed-2-0-lite-260215", Config())
    assert doubao.payload(msgs, (), 600)["thinking"] == {"type": "disabled"}

    kimi = get_provider("kimi:kimi-k2.6", Config())
    kp = kimi.payload(msgs, (), 600)
    assert kp["thinking"] == {"type": "disabled"} and "temperature" not in kp

    qwen3 = get_provider("qwen:qwen3-vl-plus", Config())
    assert qwen3.payload(msgs, (), 600)["enable_thinking"] is False

    seen = []

    def handler(request):
        body = json.loads(request.content)
        seen.append(body)
        if "thinking" in body:
            return httpx.Response(400, json={"error": {"message": "unknown field: thinking"}})
        sse = 'data: {"choices":[{"delta":{"content":"done \\"ok\\"\\n"}}]}\n\ndata: [DONE]\n\n'
        return httpx.Response(200, content=sse.encode(), headers={"content-type": "text/event-stream"})

    c = httpx.AsyncClient(transport=httpx.MockTransport(handler))
    monkeypatch.setattr(_http, "client", lambda base_url="": c)

    async def collect():
        return "".join([chunk async for chunk in doubao.stream(msgs, max_tokens=200)])

    assert asyncio.run(collect()) == 'done "ok"\n'
    assert len(seen) == 2 and "thinking" in seen[0] and "thinking" not in seen[1]


def test_format_ax_elements_converts_pixels_and_norm1000():
    frame = Frame(b"jpg", 1000, 500, 0.0)
    els = [
        {"role": "AXButton", "title": "Search", "x": 100, "y": 50, "w": 100, "h": 50},
        {"role": "AXTextField", "placeholder": "Type here", "x": 400, "y": 200, "w": 200, "h": 40},
        {"role": "AXStaticText", "title": "Ignored static", "x": 10, "y": 10, "w": 20, "h": 20},
    ]
    px = format_ax_elements("Safari", els, frame, PIXELS)
    assert px[0] == "App: Safari"
    assert '- button "Search" at 150 75' in px
    assert '- text field "Type here" at 500 220' in px
    assert not any("Ignored static" in line for line in px)

    grid = format_ax_elements("Safari", els, frame, NORM1000)
    assert '- button "Search" at 150 150' in grid
    assert '- text field "Type here" at 500 440' in grid
