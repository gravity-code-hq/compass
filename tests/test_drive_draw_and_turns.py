"""Drive mode: the planner knows it can draw with the mouse, and gets 10 turns.

Gemini Flash Lite answered "I can't draw" to a Drive task that asked for a
drawing: nothing in the prompt said a drag draws. And 4 of 14 real Drive runs
stopped at the old 6-turn limit before finishing. Drive is tested here with
unit tests only (no Drive run on a real desktop).
"""

import asyncio
import json

import pytest

from compass.brain.loop import RunResult
from compass.brain.prompt import COMPACT_CHARS, DRAW_IN_APP, DRAW_SECTION, RECENT_COMMANDS, compact_steps, system_prompt
from compass.cli import _config_from_args, build_parser
from compass.config import (
    DEFAULT_MAX_TURNS,
    DRIVE_MAX_TURNS,
    LONG_TASK_SECONDS,
    LONG_TASK_TURNS,
    Config,
    ConfigError,
    load_config,
)
from compass.providers.fake import FakeProvider
from compass.server.session import Session
from compass.types import Frame
from test_brain import _clicks, _live, _screen_moves_after_each_action, make

# ---------------------------------------------------------------- the prompt


@pytest.mark.parametrize("platform", ["macos", "windows", "linux"])
@pytest.mark.parametrize("draw", [True, False])
@pytest.mark.parametrize("space", ["pixels", "norm1000"])
def test_the_acting_prompt_says_the_model_can_draw_with_the_mouse(platform, draw, space):
    prompt = system_prompt(space, platform=platform, app_client=True, draw=draw)
    assert DRAW_IN_APP in prompt
    assert "You can draw." in prompt and "Never reply that you cannot draw." in prompt
    # The commands it names are the ones the command list offers.
    for command in ("drag X1 Y1 X2 Y2", "hold mouse left", "move X Y", "release mouse"):
        assert command in prompt
    assert "hold mouse [left|right|middle] | release mouse" in prompt
    # It sits with the other working rules, after the command list.
    assert prompt.index("How to work:") < prompt.index("You can draw.")


def test_the_overlay_section_is_not_mistaken_for_the_way_to_draw():
    prompt = system_prompt(platform="macos", app_client=True, draw=True)
    assert DRAW_SECTION in prompt
    assert "Marking up the user's screen (an overlay" in prompt
    assert "to draw in the app itself, use the mouse" in prompt
    assert "Drawing on the user's screen" not in prompt


@pytest.mark.parametrize("draw", [True, False])
def test_guide_mode_never_acts_so_it_gets_no_mouse_drawing(draw):
    prompt = system_prompt(guide=True, platform="macos", draw=draw)
    assert "You can draw." not in prompt and "hold mouse left" not in prompt


def test_a_drawing_path_in_the_prompt_parses_and_runs_as_a_drag():
    """The lines the prompt teaches post a press, moves with the button down,
    and one release."""
    path = "hold mouse left\nmove 120 200\nmove 160 180\nmove 200 200\nrelease mouse\n"
    brain, _, backend, _ = _live(["move 100 200\n" + path + 'done "drew it"\n'], max_turns=1)
    asyncio.run(brain.run("draw a curve in the canvas"))
    kinds = [e.kind for e in backend.posted]
    assert kinds.count("mouse_down") == 1 and kinds.count("mouse_up") == 1
    down, up = kinds.index("mouse_down"), kinds.index("mouse_up")
    assert down < up and len([k for k in kinds[down:up] if k in ("mouse_drag", "mouse_move")]) >= 3


# ---------------------------------------------------------------- turn limit


def test_drive_gets_ten_turns_and_other_modes_keep_six():
    cfg = Config()
    assert (DEFAULT_MAX_TURNS, DRIVE_MAX_TURNS) == (6, 10)
    assert cfg.turns_for("drive") == 10
    for mode in ("dry-run", "background", "guide"):
        assert cfg.turns_for(mode) == 6


@pytest.mark.parametrize("turns", [1, 4, 6, 25])
def test_the_users_own_max_turns_wins_in_every_mode(turns):
    cfg = Config(max_turns=turns)
    for mode in ("drive", "dry-run", "background", "guide"):
        assert cfg.turns_for(mode) == turns


def test_max_turns_from_the_config_file_env_and_cli_still_apply(tmp_path, monkeypatch):
    toml = tmp_path / "t.toml"
    toml.write_text("max_turns = 4\n", encoding="utf-8")
    assert load_config(toml).turns_for("drive") == 4
    monkeypatch.setenv("COMPASS_MAX_TURNS", "8")
    assert load_config(toml).turns_for("drive") == 8
    args = build_parser().parse_args(["run", "--config", str(toml), "--max-turns", "3", "--text", "x"])
    assert _config_from_args(args).turns_for("drive") == 3


def test_a_negative_max_turns_is_refused(tmp_path):
    toml = tmp_path / "t.toml"
    toml.write_text("max_turns = -1\n", encoding="utf-8")
    with pytest.raises(ConfigError, match="max_turns"):
        load_config(toml)


def _session(mode, **cfg):
    s = Session(Config(provider="fake", decider="fake", **cfg))
    s.local = False
    s.mode, s.consent, s.modes = mode, True, {"dry-run", "background", "drive"}
    s.ring.push(Frame(b"test", 80, 60, 0))
    return s


@pytest.mark.parametrize(
    "mode, cfg, turns",
    [
        ("drive", {}, 10),
        ("background", {}, 6),
        ("dry-run", {}, 6),
        ("drive", {"max_turns": 5}, 5),
        ("background", {"max_turns": 12}, 12),
    ],
)
def test_the_app_session_gives_the_brain_the_modes_turn_limit(mode, cfg, turns):
    async def run():
        s = _session(mode, **cfg)
        try:
            return s.brain(model=FakeProvider(script='done "x"\n')).cfg.max_turns
        finally:
            await s.close()

    assert asyncio.run(run()) == turns


# ----------------------------------------- runaway runs still stop at 10 turns


def test_the_repeat_detector_still_stops_a_ten_turn_run_at_turn_three():
    brain, provider, backend, _ = _live("click 746 519\n", max_turns=DRIVE_MAX_TURNS)
    result = asyncio.run(brain.run("open the video"))
    assert result.status == "stuck" and result.turns == 3
    assert len(provider.calls) == 3 and _clicks(backend) == 2


def test_a_run_that_keeps_changing_the_screen_stops_at_ten_turns():
    brain, _, backend, _ = _live("click 900 700\n", max_turns=DRIVE_MAX_TURNS)
    _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("finish the setup wizard"))
    assert result.status == "max_turns" and result.turns == 10 and _clicks(backend) == 10


def test_esc_twice_stops_a_ten_turn_run():
    brain, _, backend, _ = _live("click 900 700\n", max_turns=DRIVE_MAX_TURNS)
    _screen_moves_after_each_action(brain)

    async def go():
        async def press_esc_twice():
            while _clicks(backend) < 2:
                await asyncio.sleep(0)
            assert not brain.killswitch.on_escape(100.0)
            assert brain.killswitch.on_escape(100.4)

        esc = asyncio.create_task(press_esc_twice())
        result = await brain.run("finish the setup wizard")
        await esc
        return result

    result = asyncio.run(go())
    assert result.status == "stopped" and result.turns < DRIVE_MAX_TURNS
    assert brain.killswitch.reason == "Esc pressed twice"


def test_the_apps_esc_twice_stops_a_drive_task_with_the_default_turns():
    """The app reports Esc twice as computer.input.nack scope=escape; the
    session cancels the running Drive task long before turn 10."""

    async def run():
        s = _session("drive")
        sent, escape = [], []

        async def emit(kind, **data):
            pass

        async def request(key, kind, timeout, *, cmds):
            sent.append(cmds[0]["line"])
            if len(sent) == 2:
                nack = {"type": "computer.input.nack", "data": {"scope": "escape", "cmd_ids": [], "released": []}}
                escape.append(asyncio.ensure_future(s.receive(json.dumps(nack))))
            return {"ok": True}

        s.emit, s.request = emit, request
        try:
            brain = s.brain(model=FakeProvider(script=[f"click {10 * i} 10\n" for i in range(1, 20)]))
            assert brain.cfg.max_turns == DRIVE_MAX_TURNS
            s.job = asyncio.create_task(brain.run("click along the row"))
            await asyncio.gather(s.job, return_exceptions=True)
            await asyncio.gather(*escape)
            return s.job.cancelled() or s.job.result().status == "stopped", len(sent)
        finally:
            await s.close()

    stopped, clicks = asyncio.run(run())
    assert stopped and clicks < DRIVE_MAX_TURNS


# ------------------------------------------- long tasks go past the turn limit


def test_a_run_that_keeps_getting_somewhere_goes_on_up_to_the_ceiling():
    """Every turn acts and changes the screen: the run passes its 6 turns,
    four at a time, and stops at the ceiling. The model is told the new limit."""
    brain, provider, backend, _ = _live("click 900 700\n", max_turns=6, turn_ceiling=14, seconds_ceiling=600.0)
    _screen_moves_after_each_action(brain)
    longer = []
    brain.more_time = longer.append
    result = asyncio.run(brain.run("finish the setup wizard"))
    assert result.status == "max_turns" and result.turns == 14 and _clicks(backend) == 14
    told = [call["messages"][1].content for call in provider.calls]
    assert "Turn 6 of 6." in told[5] and "Turn 7 of 10." in told[6] and "Turn 11 of 14." in told[10]
    # Its seconds follow, a turn's worth for each turn added (120 s / 6 turns).
    assert longer == [80.0, 80.0]


def test_without_a_ceiling_the_turn_limit_is_final():
    brain, _, backend, _ = _live("click 900 700\n", max_turns=6)
    _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("finish the setup wizard"))
    assert result.status == "max_turns" and result.turns == 6 and _clicks(backend) == 6


@pytest.mark.parametrize(
    "script, moves",
    [
        ("wait 1\n", True),  # the last turn did not act
        ("click 900 700\nwait 1\n", False),  # it acted, and nothing on screen changed
    ],
)
def test_a_run_that_is_not_getting_anywhere_stops_at_its_limit(script, moves):
    scripts = [f"click {100 + 10 * i} 700\n" for i in range(2)] + [script.replace("900", "555")]
    brain, _, _, _ = _live(scripts, max_turns=3, turn_ceiling=30, seconds_ceiling=600.0)
    if moves:
        _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("finish the setup wizard"))
    assert result.status == "max_turns" and result.turns == 3


def test_a_stuck_run_still_stops_at_turn_three_with_a_ceiling():
    brain, provider, backend, _ = _live("click 746 519\n", max_turns=6, turn_ceiling=30, seconds_ceiling=600.0)
    result = asyncio.run(brain.run("open the video"))
    assert result.status == "stuck" and result.turns == 3 and _clicks(backend) == 2


def test_a_dry_run_never_goes_past_its_turns():
    brain, _, _, _ = make("click 900 700\n", max_turns=3, turn_ceiling=30, seconds_ceiling=600.0, verify_done=False)
    _screen_moves_after_each_action(brain)
    result = asyncio.run(brain.run("finish the setup wizard"))
    assert result.status == "max_turns" and result.turns == 3


def test_long_tasks_are_on_for_acting_modes_unless_the_user_set_their_own_limit():
    cfg = Config()
    assert (LONG_TASK_TURNS, LONG_TASK_SECONDS) == (30, 600.0)
    assert cfg.ceilings_for("background") == (30, 600.0) and cfg.ceilings_for("drive") == (30, 600.0)
    # Nothing a dry run or Guide does changes the screen: their limits are final.
    assert cfg.ceilings_for("dry-run") == (0, 0.0) and cfg.ceilings_for("guide") == (0, 0.0)
    assert Config(max_turns=8).ceilings_for("drive") == (0, 0.0)  # the user's own limit is final
    assert Config(long_task_turns=0).ceilings_for("drive") == (0, 0.0)  # long tasks off
    assert Config(long_task_turns=4).ceilings_for("drive") == (10, 600.0)  # never below the mode's limit


def test_a_negative_long_task_turns_is_refused(tmp_path):
    toml = tmp_path / "t.toml"
    toml.write_text("long_task_turns = -1\n", encoding="utf-8")
    with pytest.raises(ConfigError, match="long_task_turns"):
        load_config(toml)


@pytest.mark.parametrize(
    "mode, cfg, ceilings",
    [
        ("background", {}, (30, 600.0)),
        ("drive", {}, (30, 600.0)),
        ("dry-run", {}, (0, 0.0)),
        ("drive", {"max_turns": 5}, (0, 0.0)),
    ],
)
def test_the_app_session_gives_the_brain_the_modes_ceilings(mode, cfg, ceilings):
    async def run():
        s = _session(mode, **cfg)
        try:
            c = s.brain(model=FakeProvider(script='done "x"\n')).cfg
            return c.turn_ceiling, c.seconds_ceiling
        finally:
            await s.close()

    assert asyncio.run(run()) == ceilings


def test_the_sessions_time_limit_follows_a_run_that_goes_on():
    """The session times the whole task from outside: when the run earns more
    time, that limit moves with it instead of cutting the run at 120 s."""

    async def run(earns_more):
        s = _session("background", max_seconds=0.05)
        t = s.tasks.add("a long task", activate=True)
        b = s.brain(model=FakeProvider(script='done "x"\n'))

        async def long_run(task):
            if earns_more:
                b.more_time(5.0)
            await asyncio.sleep(0.2)
            return RunResult("done", summary="finished")

        b.run = long_run
        try:
            await s.plan(b, t)
            return s.describe(s.tasks.get(t.id))["state"]
        finally:
            await s.close()

    assert asyncio.run(run(earns_more=True)) == "done"
    assert asyncio.run(run(earns_more=False)) == "stopped"  # timed out, as before


# -------------------------------------------- older commands are compacted


def test_older_commands_are_compacted_to_one_short_line():
    older = [
        'open "Safari" (ok)',
        "press cmd+l (ok)",
        'type "flights from San Francisco to New York on the 12th of March" (ok)',
        "click 640 300 left (ok)",
        "click 100 200 (ok)",
        "press #12 (ok)",
        "scroll 600 400 0 300 (ok)",
        "scroll 600 400 0 300 (ok, simulated)",
        "click 1 2 (error: stale_target)",  # did not run: not progress
        "click 5 5 (skipped: interrupted)",
        'say "hi" (ok)',  # not a step on screen
        "drag 1 2 3 4 5 6 ms=300 (ok)",
    ]
    assert compact_steps(older) == (
        'open "Safari"; press cmd+l; type "flights from San Francisco to …"; click ×2; press; scroll ×2; drag'
    )
    assert compact_steps([]) == ""
    # Old coordinates and element ids describe a screen that is gone.
    assert "640" not in compact_steps(older) and "#12" not in compact_steps(older)
    long = compact_steps([f'open "App {i}" (ok)' for i in range(200)])
    assert len(long) <= COMPACT_CHARS + 2 and long.startswith("… open") and long.endswith('open "App 199"')


def test_a_long_run_sees_its_older_commands_compacted_and_its_newest_in_full():
    scripts = [f"click {100 + i} 700\n" for i in range(RECENT_COMMANDS + 3)]
    brain, provider, _, _ = _live(scripts, max_turns=RECENT_COMMANDS + 4)
    _screen_moves_after_each_action(brain)
    asyncio.run(brain.run("finish the setup wizard"))
    early, late = provider.calls[3]["messages"][1].content, provider.calls[-1]["messages"][1].content
    assert "Earlier in this task" not in early
    assert "Earlier in this task (compacted, oldest first): click ×3" in late
    assert "click 100 700" not in late and f"click {100 + RECENT_COMMANDS + 2} 700" in late


def test_the_prompt_teaches_the_new_drag_forms_and_notes_for_long_tasks():
    prompt = system_prompt(platform="macos", app_client=True)
    assert "drag X1 Y1 X2 Y2 [X3 Y3 ...] [ms=N]" in prompt
    assert "needs a timed drag: add ms=N (up to 10000)" in prompt
    assert "put its points in one line, drag X1 Y1 X2 Y2 X3 Y3 ... (up to 40 points" in prompt
    assert 'write note "..." for anything you will need later' in prompt
    assert "ms=N" not in system_prompt(guide=True, platform="macos")
