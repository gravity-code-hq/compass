"""Gate and hold tests once chose the OS the brain read key names as. Compass
is macOS only now, so there is nothing to choose: this stays until those
tests stop calling it.
"""

from __future__ import annotations


def as_brain_host(monkeypatch, platform: str) -> None:
    assert platform == "macos", f"Compass is macOS only, not {platform}"
