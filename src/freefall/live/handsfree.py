"""Hands-free continuous Live agent that works with any planner provider.

Streams microphone audio through an energy VAD, transcribes each completed
utterance with the configured cloud STT (Qwen ASR, OpenAI, Gemini, or GLM),
and runs the user's chosen planner against the live screen frames.
"""
from __future__ import annotations

import asyncio
from collections import deque
from dataclasses import dataclass

from ..audio.stt import make_stt
from .agent import voiced


@dataclass
class _HandsFreeBackendInfo:
    name: str
    model: str
    max_fps: float = 1.0


class HandsFreeLiveAgent:
    """Drop-in sibling to LiveAgent for providers without a realtime WebSocket."""

    def __init__(
        self,
        session,
        *,
        silence_ms: int = 550,
        min_speech_ms: int = 180,
        max_utterance_s: float = 25.0,
        threshold: float = 0.008,
    ):
        self.s = session
        self.stt = make_stt(session.cfg.stt, session.cfg)
        self.backend = _HandsFreeBackendInfo(
            name=f"handsfree:{session.cfg.provider}",
            model=session.cfg.provider,
        )
        self.silence_s = max(0.35, silence_ms / 1000.0)
        self.min_speech_s = max(0.15, min_speech_ms / 1000.0)
        self.max_utterance_s = max_utterance_s
        self.threshold = threshold
        self.audio_q: asyncio.Queue[bytes | None] = asyncio.Queue(maxsize=500)
        self._loop_task: asyncio.Task | None = None
        self._inflight: asyncio.Task | None = None
        self.closed = False

    async def start(self) -> None:
        self._loop_task = asyncio.create_task(self._audio_loop())

    async def close(self) -> None:
        self.closed = True
        self.cancel_tools()
        if self._loop_task is not None:
            self._loop_task.cancel()
            await asyncio.gather(self._loop_task, return_exceptions=True)
            self._loop_task = None

    def cancel_tools(self) -> None:
        if self._inflight is not None and not self._inflight.done():
            self._inflight.cancel()

    def feed_audio(self, pcm: bytes) -> None:
        try:
            self.audio_q.put_nowait(pcm)
        except asyncio.QueueFull:
            pass

    async def _audio_loop(self) -> None:
        pre_roll: deque[bytes] = deque(maxlen=12)
        buf = bytearray()
        speaking = False
        speech_s = 0.0
        silence_s = 0.0

        while not self.closed:
            pcm = await self.audio_q.get()
            if pcm is None:
                return
            # Pause capturing new utterances while a task or transcription is active.
            busy = (
                (self.s.job is not None and not self.s.job.done())
                or (self._inflight is not None and not self._inflight.done())
            )
            if busy:
                buf.clear()
                pre_roll.clear()
                speaking = False
                speech_s = 0.0
                silence_s = 0.0
                continue

            dur = len(pcm) / 2 / 24000.0
            is_voiced = voiced(pcm, threshold=self.threshold)

            if not speaking:
                pre_roll.append(pcm)
                if is_voiced:
                    speaking = True
                    speech_s = dur
                    silence_s = 0.0
                    buf.clear()
                    for chunk in pre_roll:
                        buf.extend(chunk)
                    pre_roll.clear()
                    await self.s.emit("live.activity", who="user", active=True)
            else:
                buf.extend(pcm)
                if is_voiced:
                    speech_s += dur
                    silence_s = 0.0
                else:
                    silence_s += dur
                total_s = len(buf) / 2 / 24000.0
                if (silence_s >= self.silence_s and speech_s >= self.min_speech_s) or total_s >= self.max_utterance_s:
                    audio = bytes(buf)
                    buf.clear()
                    speaking = False
                    speech_s = 0.0
                    silence_s = 0.0
                    await self.s.emit("live.activity", who="user", active=False)
                    self._inflight = asyncio.create_task(self._handle_utterance(audio))

    async def _handle_utterance(self, pcm: bytes) -> None:
        s = self.s
        try:
            await s.label("Thinking")
            text = (await self.stt.transcribe(pcm, 24000)).strip()
            if not text or s.guard_tripped() or self.closed:
                await s.label("Listening")
                return
            await s.emit("live.transcript", role="user", text=text[-400:], final=True)
            await s.start(text)
            if s.job is not None:
                await asyncio.gather(s.job, return_exceptions=True)
            if not self.closed and s.live is self:
                await s.label("Listening")
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            s.last_error = f"{type(exc).__name__}: {exc}"[:300]
            await s.emit("error", code="live", message=f"Voice error: {str(exc)[:160]}")
            if not self.closed and s.live is self:
                await s.label("Listening")
