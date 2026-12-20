"""Live mode: one always-on realtime session (voice + screen) that acts
through Compass line commands. See the Live mode section of the README."""

from __future__ import annotations

import importlib

from ..config import split_spec
from .agent import LIVE_PROMPT, TOOLS, LiveAgent
from .base import PER_MINUTE, PRICES, LiveBackend, LiveEvent, Usage
from .resolve import Found, ProviderGrounder, Resolver, match_ax

__all__ = [
    "LIVE_PROMPT",
    "TOOLS",
    "LiveAgent",
    "LiveBackend",
    "LiveEvent",
    "Usage",
    "PRICES",
    "PER_MINUTE",
    "Found",
    "ProviderGrounder",
    "Resolver",
    "match_ax",
    "make_backend",
    "planner_spec",
    "fallbacks",
    "DEFAULT_LIVE",
]

DEFAULT_LIVE = "gemini-live:gemini-live-1"
LIVE_VENDORS = {
    "gemini-live": "gemini",
    "gemini": "gemini",
    "gemini-duplex": "interactions",
    "openai-realtime": "openai",
    "realtime": "openai",
    "openai": "openai",
    "qwen": "qwen",
    "qwen-omni": "qwen",
    "dashscope": "qwen",
    "fake": "fake",
    # Any planner model, through live/planner.py: `planner:anthropic:claude-haiku-5-5`.
    "planner": "planner",
}


def planner_spec(spec: str | None) -> str | None:
    """The planner spec a Live spec stands for, or None for a realtime model:
    `planner:<spec>`, or a planner vendor that has no realtime API of its own
    here (`anthropic:...`, `openrouter:...`, `ollama:...`). `openai:` and
    `gemini:` keep meaning those companies' realtime models."""
    from ..providers import VENDORS

    vendor, model = split_spec(spec or DEFAULT_LIVE)
    if vendor == "planner":
        return model
    if vendor not in LIVE_VENDORS and vendor in VENDORS and vendor != "fake":
        return spec
    return None


def make_backend(spec: str | None, config, **kw) -> LiveBackend:
    vendor, model = split_spec(spec or DEFAULT_LIVE)
    mod = LIVE_VENDORS.get(vendor)
    if (planner := planner_spec(spec)) is not None:
        mod, model = "planner", planner
    if mod is None:
        raise ValueError(f"unknown live provider {vendor!r}; known: {', '.join(sorted(LIVE_VENDORS))}")
    module = importlib.import_module(f"{__name__}.{mod}")
    return module.create(model, config, **kw)


# When the chosen Live model cannot connect (quota, model not served), the
# brain tries the next one from the same company and protocol family. Never
# another company: the app named this one to the user before Live started.
FALLBACKS: dict[tuple[str, str], tuple[str, ...]] = {
    ("gemini", "gemini-live-1"): ("gemini-live:gemini-4-live",),
    ("interactions", "gemini-live-duplex-1"): ("gemini-live:gemini-live-1", "gemini-live:gemini-4-live"),
}


def fallbacks(spec: str | None) -> tuple[str, ...]:
    """Specs to try, in order, after `spec` fails to connect."""
    vendor, model = split_spec(spec or DEFAULT_LIVE)
    return FALLBACKS.get((LIVE_VENDORS.get(vendor, ""), model), ())
