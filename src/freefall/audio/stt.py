"""Pluggable speech-to-text. Specs:

  openai:<model>      OpenAI /v1/audio/transcriptions (e.g. gpt-4o-mini-transcribe)
  groq:<model>        any OpenAI-compatible transcription endpoint via base_urls
  qwen:<model>        Qwen ASR on Alibaba Cloud Model Studio (e.g. qwen3-asr-flash)
  glm:<model>         Zhipu GLM-ASR /audio/transcriptions (e.g. glm-asr-2512)
  gemini:<model>      any Gemini model, asked for a verbatim transcript
  auto                the planner's own vendor if it can transcribe and has a
                      key, else the first of Qwen, OpenAI, Gemini, GLM with a key
  fake:<text>         returns fixed text (tests)

None of them is told the language: each detects it, so the transcript (and
the model's reply) stays in the language the user spoke.
"""
from __future__ import annotations

import base64
import io
import time
import wave
from typing import Protocol

import httpx

from ..config import Config, split_spec
from ..providers._http import client


class STT(Protocol):
    name: str

    async def transcribe(self, pcm: bytes, rate: int) -> str: ...


def pcm_to_wav(pcm: bytes, rate: int) -> bytes:
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(pcm)
    return buf.getvalue()


class OpenAITranscription:
    def __init__(self, model: str, api_key: str | None, base_url: str, vendor: str = "openai"):
        self.model = model
        self.name = f"{vendor}:{model}"
        self._key = api_key
        self.base_url = base_url
        self.vendor = vendor
        self.last_ms = 0.0

    async def transcribe(self, pcm: bytes, rate: int) -> str:
        if not self._key:
            raise RuntimeError(f"no API key for STT {self.name}")
        t0 = time.perf_counter()
        resp = await client(self.base_url).post(
            f"{self.base_url}/audio/transcriptions",
            headers={"authorization": f"Bearer {self._key}"},
            data={"model": self.model, **({"response_format": "json"} if self.vendor == "openai" else {})},
            files={"file": ("audio.wav", pcm_to_wav(pcm, rate), "audio/wav")},
            timeout=httpx.Timeout(30.0),
        )
        self.last_ms = (time.perf_counter() - t0) * 1000
        if resp.status_code >= 400:
            raise RuntimeError(f"STT HTTP {resp.status_code}: {resp.text[:200]}")
        return (resp.json().get("text") or "").strip()


def wav_data_url(pcm: bytes, rate: int) -> str:
    return "data:audio/wav;base64," + base64.b64encode(pcm_to_wav(pcm, rate)).decode()


class QwenASR:
    """qwen3-asr-flash through the OpenAI-compatible chat endpoint (audio in, text out)."""

    def __init__(self, model: str, api_key: str | None, base_url: str):
        self.model = model
        self.name = f"qwen:{model}"
        self._key = api_key
        self.base_url = base_url
        self.last_ms = 0.0

    def payload(self, pcm: bytes, rate: int) -> dict:
        audio = {"type": "input_audio", "input_audio": {"data": wav_data_url(pcm, rate)}}
        return {"model": self.model, "messages": [{"role": "user", "content": [audio]}], "stream": False}

    async def transcribe(self, pcm: bytes, rate: int) -> str:
        if not self._key:
            raise RuntimeError(f"no API key for STT {self.name}")
        t0 = time.perf_counter()
        resp = await client(self.base_url).post(
            f"{self.base_url}/chat/completions",
            headers={"authorization": f"Bearer {self._key}", "content-type": "application/json"},
            json=self.payload(pcm, rate),
            timeout=httpx.Timeout(30.0),
        )
        self.last_ms = (time.perf_counter() - t0) * 1000
        if resp.status_code >= 400:
            raise RuntimeError(f"STT HTTP {resp.status_code}: {resp.text[:200]}")
        content = ((resp.json().get("choices") or [{}])[0].get("message") or {}).get("content") or ""
        if isinstance(content, list):  # some gateways return parts
            content = "".join(p.get("text", "") for p in content if isinstance(p, dict))
        return content.strip()


GEMINI_STT_PROMPT = ("Transcribe this speech exactly as spoken, in its original language. "
                     "Reply with the transcript only, no quotes or notes. If there is no speech, reply with nothing.")


class GeminiTranscription:
    def __init__(self, model: str, api_key: str | None, base_url: str):
        self.model = model
        self.name = f"gemini:{model}"
        self._key = api_key
        self.base_url = base_url
        self.last_ms = 0.0

    def payload(self, pcm: bytes, rate: int) -> dict:
        audio = {"inline_data": {"mime_type": "audio/wav", "data": base64.b64encode(pcm_to_wav(pcm, rate)).decode()}}
        return {"contents": [{"role": "user", "parts": [audio, {"text": GEMINI_STT_PROMPT}]}],
                "generationConfig": {"temperature": 0}}

    async def transcribe(self, pcm: bytes, rate: int) -> str:
        if not self._key:
            raise RuntimeError(f"no API key for STT {self.name}")
        t0 = time.perf_counter()
        resp = await client(self.base_url).post(
            f"{self.base_url}/models/{self.model}:generateContent",
            headers={"x-goog-api-key": self._key, "content-type": "application/json"},
            json=self.payload(pcm, rate),
            timeout=httpx.Timeout(30.0),
        )
        self.last_ms = (time.perf_counter() - t0) * 1000
        if resp.status_code >= 400:
            raise RuntimeError(f"STT HTTP {resp.status_code}: {resp.text[:200]}")
        parts = ((resp.json().get("candidates") or [{}])[0].get("content") or {}).get("parts") or []
        return "".join(p.get("text", "") for p in parts).strip()


# Vendor -> transcription spec, for `auto`. Order of the fallback list matters.
STT_FOR_VENDOR = {
    "openai": "openai:gpt-4o-mini-transcribe",
    "qwen": "qwen:qwen3-asr-flash",
    "dashscope": "qwen:qwen3-asr-flash",
    "gemini": "gemini:gemini-3.1-flash-lite",
    "google": "gemini:gemini-3.1-flash-lite",
    "glm": "glm:glm-asr-2512",
}
STT_FALLBACK = ["qwen", "openai", "gemini", "glm"]


class NoSTT(RuntimeError):
    """No cloud transcriber has a key: the app transcribes on the Mac instead."""


def auto_stt(config: Config) -> str:
    planner_vendor = split_spec(config.provider)[0] if getattr(config, "provider", "") else ""
    for vendor in [planner_vendor, *STT_FALLBACK]:
        spec = STT_FOR_VENDOR.get(vendor)
        if spec and config.api_key(split_spec(spec)[0]):
            return spec
    raise NoSTT("no key for a cloud transcriber (Qwen, OpenAI, Gemini or GLM)")


class FakeSTT:
    def __init__(self, text: str = ""):
        self.text = text
        self.name = "fake"
        self.calls = 0

    async def transcribe(self, pcm: bytes, rate: int) -> str:
        self.calls += 1
        # Partial transcripts grow with audio length, like a real recognizer.
        words = self.text.split()
        secs = len(pcm) / 2 / rate
        n = max(1, min(len(words), int(secs * 3)))
        return " ".join(words[:n])


def make_stt(spec: str, config: Config) -> STT:
    if spec == "auto":
        spec = auto_stt(config)
    vendor, model = split_spec(spec)
    if vendor == "fake":
        return FakeSTT(model)
    if vendor == "qwen":
        return QwenASR(model, config.api_key("qwen"), config.base_url("qwen"))
    if vendor in {"gemini", "google"}:
        return GeminiTranscription(model, config.api_key("gemini"), config.base_url("gemini"))
    if vendor in {"openai", "groq", "openai-compatible", "glm"}:
        return OpenAITranscription(model, config.api_key(vendor), config.base_url(vendor), vendor)
    raise ValueError(f"unknown STT {spec!r}")
