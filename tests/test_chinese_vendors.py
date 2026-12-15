"""Qwen, Kimi, GLM, Doubao and DeepSeek resolve to OpenAI-compatible endpoints."""
import pytest

from freefall.commands import NORM1000, PIXELS, model_space
from freefall.config import Config
from freefall.providers import get_provider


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


def test_coordinate_space():
    assert model_space("glm-4.6v") == NORM1000
    assert model_space("qwen3-vl-plus") == NORM1000
    assert model_space("doubao-seed-2-0-lite-260215") == NORM1000
    assert model_space("qwen-vl-max") == PIXELS
    assert model_space("kimi-k2.6") == PIXELS
