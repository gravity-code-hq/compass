"""Quitting an app and closing a window or tab always ask, even at risk 0,
like deleting: cmd+q and cmd+w. Before, the gate allowed them in every acting
mode whenever the decider scored them low."""

import asyncio

import pytest

from test_gate_bypasses import FIELD, run
from test_hold_bypass_probes import gate, in_order, wire_check

from compass.commands import parse_line
from compass.config import Config
from compass.decide.fake import FakeDecider
from compass.safety.gate import SafetyGate
from compass.server.dispatch import WireGate
from compass.server.session import Session

MUST_CONFIRM = [
    "cmd+q",
    "cmd+w",
    "command+q",
    "cmd+shift+q",  # log out: contains cmd+q
    "cmd+option+w",  # close every window
    "cmd+shift+w",
]


@pytest.mark.parametrize("combo", MUST_CONFIRM)
def test_quit_and_close_confirm_at_risk_zero_without_asking_the_decider(combo):
    decider = FakeDecider({"risk": 0})
    v = asyncio.run(SafetyGate(decider).check(parse_line(f"press {combo}")))
    assert v.action == "confirm" and v.reason.startswith("quits or closes:"), (combo, v)
    assert not decider.calls  # a rule, not a score
    # Losing unsaved work is not something the confirmations switch allows:
    # with confirmations off these still ask.
    off = SafetyGate(FakeDecider({"risk": 0}), confirmations=False)
    v = asyncio.run(off.check(parse_line(f"press {combo}")))
    assert v.action == "confirm" and v.reason.startswith("quits or closes:"), (combo, v)


def test_a_held_modifier_then_q_or_w_asks_too():
    gate = SafetyGate(FakeDecider({"risk": 0}))
    gate.held = {"cmd"}
    for key in ("q", "w"):
        assert gate.rule_check(parse_line(f"press {key}")).action == "confirm", key
        assert gate.rule_check(parse_line(f'type "{key}"')).action == "confirm", key


@pytest.mark.parametrize("combo", ["cmd+t", "cmd+r", "cmd+l"])
def test_other_shortcuts_do_not_ask_by_rule(combo):
    assert SafetyGate().rule_check(parse_line(f"press {combo}")) is None


@pytest.mark.parametrize("combo", ["cmd+option+w", "cmd+w"])
def test_a_model_line_that_quits_asks_and_a_no_posts_nothing(monkeypatch, combo):
    """Over the real wire, in Background mode, at a low risk score: the
    client gets a confirmation, never the key press."""
    ran, asked = run(monkeypatch, [FIELD], f'press {combo}\ndone "closed"\n')
    assert len(asked) == 1 and not any(line.startswith("press") for line in ran), (ran, asked)


# A client may name a held key its own way (command, rightcmd, CMD), while
# the gate's rules say cmd.
REPORTED_NAMES = [
    (["command"], "press q", "quits or closes:"),
    (["rightcmd"], "press w", "quits or closes:"),
    (["CMD"], 'type "q"', "quits or closes:"),
    (["cmd"], "press return", "sends:"),
    (["command"], "press enter", "sends:"),
]


@pytest.mark.parametrize("reported, line, reason", REPORTED_NAMES)
def test_a_held_key_the_client_names_its_own_way_counts(reported, line, reason):
    verdicts, asked = wire_check(reported, [line])
    assert verdicts[0].action == "deny" and verdicts[0].reason.startswith(reason), (reported, line, verdicts)
    assert asked and asked[0][0] == line


def test_reported_names_map_to_the_gate_names():
    s = Session(Config(decider="fake"))
    try:
        s.state["held"] = ["command", "rightoption", "Shift", "mouse_left", "fn"]
        assert WireGate(s, FakeDecider({"risk": 0})).reported_held() == {"cmd", "option", "shift", "mouse", "fn"}
    finally:
        s.tasks.close()


def test_a_reported_close_still_asks_with_confirmations_off():
    verdicts, asked = wire_check(["cmd"], ["press w"], confirmations=False)
    assert verdicts[0].action == "deny" and verdicts[0].reason.startswith("quits or closes:")
    assert asked and asked[0][0] == "press w"


@pytest.mark.parametrize(
    "lines",
    [
        ["hold cmd", 'type "q\\n"'],  # multiline text is named first
        ["hold cmd", "hold delete", "press q"],  # the delete combo is named first
        ["press cmd+delete+q"],
        ["press cmd+q+delete"],
    ],
)
def test_a_close_named_after_another_rule_still_asks_with_confirmations_off(lines):
    """Another rule (multiline text, a delete combo) reads the line first;
    the close inside it must still ask with confirmations off. Nobody answers
    here, so asking ends in a refusal."""
    verdicts = asyncio.run(in_order(gate(confirmations=False), lines))
    *before, last = verdicts
    assert all(v.action == "allow" for v in before), [(v.action, v.reason) for v in before]
    assert last.action == "deny" and last.reason.startswith("quits or closes:"), (lines, last)


def test_a_reported_cmd_send_does_not_ask_with_confirmations_off():
    # Only quit and close override the switch; a send shortcut follows it.
    verdicts, asked = wire_check(["cmd"], ["press enter"], confirmations=False)
    assert verdicts[0].action == "allow" and verdicts[0].reason.startswith("sends:") and asked == []
