"""The client's OS, from `platform` in session.create. Compass runs on macOS
only: a client names "macos" or no platform at all, and any other name is
refused.
"""

from __future__ import annotations

PLATFORMS = ("macos",)


def resolve_platform(platform: str | None) -> str:
    if platform is None:
        return "macos"
    if platform not in PLATFORMS:
        raise ValueError(f"unknown platform {platform!r}")
    return platform
