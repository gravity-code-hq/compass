"""Shared test setup."""

from __future__ import annotations

import pytest


@pytest.fixture(autouse=True)
def _acting_lock_per_test(tmp_path_factory: pytest.TempPathFactory, monkeypatch: pytest.MonkeyPatch):
    """A live brain takes the acting lock (safety/acting.py): each test gets
    its own, never the one in the real home folder."""
    from compass.safety import acting

    path = tmp_path_factory.mktemp("acting") / acting.FILE_NAME
    monkeypatch.setattr(acting, "lock_path", lambda: path)


@pytest.fixture(autouse=True)
def _no_installed_compass_app(tmp_path_factory: pytest.TempPathFactory, monkeypatch: pytest.MonkeyPatch):
    """`compass doctor` looks for Compass.app and its readiness.json: each test
    sees an empty home and no /Applications copy, never this computer's."""
    from compass import app_status

    home = tmp_path_factory.mktemp("app-home")
    monkeypatch.setattr(app_status, "APP_PLACES", (home / "Applications/Compass.app",))
    real_check = app_status.check
    monkeypatch.setattr(app_status, "check", lambda home_=None, now=None: real_check(home_ or home, now))


@pytest.fixture(autouse=True)
def _factory_shortcut_keys(tmp_path_factory: pytest.TempPathFactory, monkeypatch: pytest.MonkeyPatch):
    """`shortcut NAME` presses the keys this user set in System Settings
    (brain/hotkeys.py): each test sees no settings file, so the keys macOS
    ships with, never this computer's."""
    from compass.brain import hotkeys

    monkeypatch.setattr(hotkeys, "PLIST", tmp_path_factory.mktemp("hotkeys") / "none.plist")
    hotkeys.load.cache_clear()
    yield
    hotkeys.load.cache_clear()
