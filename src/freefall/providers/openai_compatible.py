"""OpenAI-compatible Chat Completions streaming: Ollama, LM Studio, vLLM, any
server that speaks /v1/chat/completions. OpenRouter subclasses this."""
from __future__ import annotations

from typing import AsyncIterator, Sequence

from ..commands import NORM1000, model_space
from ._http import sse_json
from .base import Frame, Message, ProviderError, StreamTiming, ToolSpec

_LOCAL_VENDORS = {"ollama", "lmstudio", "vllm", "openai-compatible"}
_OPTIONAL_KEYS = ("thinking", "enable_thinking", "stream_options", "reasoning", "temperature")


def build_payload(model: str, messages: list[Message], images: Sequence[Frame], max_tokens: int) -> dict:
    out: list[dict] = [{"role": m.role, "content": m.content} for m in messages]
    if images:
        if not out or out[-1]["role"] != "user":
            out.append({"role": "user", "content": ""})
        text = out[-1]["content"]
        parts: list[dict] = [{"type": "image_url", "image_url": {"url": f.data_url()}} for f in images]
        if text:
            parts.append({"type": "text", "text": text})
        out[-1]["content"] = parts
    return {
        "model": model,
        "messages": out,
        "stream": True,
        "max_tokens": max_tokens,
        "temperature": 0.2,
        "stream_options": {"include_usage": True},
    }


class OpenAICompatibleProvider:
    supports_images = True
    supports_audio_in = False
    vendor = "openai-compatible"

    def __init__(self, model: str, api_key: str | None, base_url: str, vendor: str | None = None):
        if vendor:
            self.vendor = vendor
        self.model = model
        self.name = f"{self.vendor}:{model}"
        self._key = api_key
        self.base_url = base_url
        self.timing = StreamTiming()
        self._minimal_payload = False
        # One endpoint, many vendors' models: Gemini, Qwen3-VL, GLM-V, Doubao
        # vision/Seed (and Volcengine Ark custom endpoints `ep-...`) point on a
        # 0-1000 grid; the rest answer in pixels.
        if self.vendor == "doubao" and model.lower().startswith("ep-"):
            self.coordinate_space = NORM1000
        else:
            self.coordinate_space = model_space(model)

    def headers(self) -> dict[str, str]:
        h = {"content-type": "application/json"}
        if self._key:
            h["authorization"] = f"Bearer {self._key}"
        return h

    def payload(self, messages: list[Message], images: Sequence[Frame], max_tokens: int) -> dict:
        p = build_payload(self.model, messages, images, max_tokens)
        m = self.model.lower()
        # Turn off slow deep-reasoning traces by default on multimodal thinking
        # models so command lines stream immediately instead of spending 5-10 s
        # inside reasoning_content (auto-stripped on HTTP 400 if unsupported).
        if self.vendor in {"doubao", "glm"}:
            p["thinking"] = {"type": "disabled"}
        elif self.vendor == "kimi":
            p["thinking"] = {"type": "disabled"}
            # Moonshot locks temperature per model (e.g. 0.6/1.0 on kimi-k2.5/2.6)
            # and rejects custom temperature=0.2 with HTTP 400.
            p.pop("temperature", None)
        elif self.vendor == "qwen":
            # DashScope hosts Qwen3, Qwen3.5, Kimi, GLM, DeepSeek, etc. and uses
            # enable_thinking=False across its thinking-capable models.
            p["enable_thinking"] = False
        elif self.vendor == "openai-compatible" and any(
            k in m for k in ("kimi", "glm", "seed", "doubao", "qwen3", "thinking", "r1")
        ):
            p["enable_thinking"] = False
        return p

    async def stream(
        self,
        messages: list[Message],
        *,
        images: Sequence[Frame] = (),
        tools: Sequence[ToolSpec] = (),
        max_tokens: int = 800,
    ) -> AsyncIterator[str]:
        if not self.base_url:
            raise ProviderError(f"no base URL for {self.vendor}")
        if not self._key and self.vendor not in _LOCAL_VENDORS:
            raise ProviderError(f"no {self.vendor} API key configured")
        while True:
            self.timing = StreamTiming()
            body = self.payload(messages, images, max_tokens)
            if self._minimal_payload:
                for key in _OPTIONAL_KEYS:
                    body.pop(key, None)
            yielded = False
            try:
                async for ev in sse_json(
                    f"{self.base_url}/chat/completions",
                    headers=self.headers(),
                    payload=body,
                    timing=self.timing,
                    base_url=self.base_url,
                ):
                    if "error" in ev:
                        err = ev["error"]
                        msg = err.get("message", "") if isinstance(err, dict) else str(err)
                        raise ProviderError(f"{self.vendor} error: {msg[:200]}")
                    for choice in ev.get("choices") or []:
                        text = (choice.get("delta") or {}).get("content")
                        if text:
                            self.timing.mark_token()
                            yielded = True
                            yield text
                    usage = ev.get("usage")
                    if usage:
                        self.timing.input_tokens = usage.get("prompt_tokens")
                        self.timing.output_tokens = usage.get("completion_tokens")
            except ProviderError as exc:
                # Some OpenAI-compatible models/gateways reject optional fields
                # (thinking, enable_thinking, stream_options, temperature) with
                # HTTP 400; strip them once and retry automatically.
                if not self._minimal_payload and not yielded and "HTTP 400" in str(exc):
                    self._minimal_payload = True
                    continue
                raise
            self.timing.mark_done()
            return


def create(model: str, config, vendor: str = "openai-compatible") -> OpenAICompatibleProvider:
    key_vendor = vendor if vendor in config.key_envs else "openai-compatible"
    return OpenAICompatibleProvider(model, config.api_key(key_vendor), config.base_url(vendor), vendor=vendor)
