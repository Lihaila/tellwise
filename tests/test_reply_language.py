"""The model answers in the language of the user's request."""
from freefall.brain.prompt import system_prompt
from freefall.live.agent import LIVE_PROMPT


def test_planner_prompt_mirrors_request_language():
    for space in ("pixels", "norm1000"):
        p = system_prompt(space)
        assert "language of the user's request" in p
        assert "say, done and task add" in p


def test_live_prompt_mirrors_spoken_language():
    assert "Reply in the language the user speaks or types" in LIVE_PROMPT
