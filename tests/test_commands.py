from compass.commands import Command, LineParser, Rejected, format_command, parse_all, parse_line


def cmd(line, **kw):
    p = parse_line(line, **kw)
    assert isinstance(p, Command), p
    return p


def test_numeric_bounds():
    for prefix in ("wait ", "click 0 0 x", "task activate ", "scroll 0 0 0 "):
        assert isinstance(parse_line(prefix + "9" * 5000), Rejected)
    assert cmd("move 2.5 3.5").args == {"x": 2, "y": 4}


def test_cut_off_quoted_text_is_rejected():
    for line in ('type "rm -rf ~/Doc', 'say "half', "type 'x", 'type "', 'done "all good', 'task add "x'):
        p = parse_line(line)
        assert isinstance(p, Rejected) and "unterminated" in p.reason, line
    assert cmd(r'type "say \"hi\""').args == {"text": 'say "hi"'}
    assert cmd("say 'it's fine'").args == {"text": "it's fine"}
    assert cmd("say don't stop").args == {"text": "don't stop"}


def test_drag_takes_waypoints_and_a_duration():
    assert cmd("drag 1 2 3 4 5 6").args == {"x1": 1, "y1": 2, "x2": 5, "y2": 6, "via": [[3, 4]]}
    timed = cmd("drag 1 2 3 4 5 6 7 8 ms=400")
    assert timed.args == {"x1": 1, "y1": 2, "x2": 7, "y2": 8, "via": [[3, 4], [5, 6]], "ms": 400}
    assert cmd("drag 1 2 3 4 MS=250").args == {"x1": 1, "y1": 2, "x2": 3, "y2": 4, "ms": 250}
    assert cmd("drag(1, 2, 3, 4, 5, 6, ms=300)").args["ms"] == 300
    # Anything else after the first four numbers is ignored, as it always was.
    assert cmd("drag 1 2 3 4 left").args == {"x1": 1, "y1": 2, "x2": 3, "y2": 4}
    assert cmd("drag 1 2 3 4 5 6 slowly").args == {"x1": 1, "y1": 2, "x2": 3, "y2": 4}
    assert parse_line("drag 1 2 3 4 5").reason == "drag needs X Y pairs: an odd number of coordinates"
    assert parse_line("drag 1 2 3 4 ms=0").reason == "drag ms must be 1-10000"
    assert parse_line("drag 1 2 3 4 ms=10001").reason == "drag ms must be 1-10000"
    assert parse_line("drag 1 2 3 4 x ms=5").reason == "drag needs X Y pairs before ms=N"
    assert parse_line("drag 1 2 3 4 500 6", width=100, height=100).reason == "drag point outside screenshot"
    # The new forms are ASCII only, so every parser reads the same lines: a
    # digit of another script, or ſ for s, is "anything else".
    for junk in ("ms=٣", "mſ=250", "٥ ٦"):
        assert parse_line(f"drag 1 2 3 4 {junk}").args == {"x1": 1, "y1": 2, "x2": 3, "y2": 4}
    assert parse_line("drag 1 2 3 4 ٥ ٦ ms=300").reason == "drag needs X Y pairs before ms=N"
    forty = " ".join(f"{i} {i}" for i in range(40))
    assert len(cmd(f"drag {forty}").args["via"]) == 38
    assert parse_line(f"drag {forty} 40 40").reason == "drag takes at most 40 points"
    # On the 0-1000 grid every point is converted, and the line is rewritten in pixels.
    (grid,) = parse_all("drag 0 0 500 500 1000 1000 ms=300\n", width=200, height=100, space="norm1000")
    assert grid.args == {"x1": 0, "y1": 0, "x2": 199, "y2": 99, "via": [[100, 50]], "ms": 300}
    assert grid.raw == "drag 0 0 100 50 199 99 ms=300" and format_command(grid) == grid.raw
    assert format_command(cmd("drag 1 2 3 4")) == "drag 1 2 3 4"


def test_move_takes_a_duration():
    assert cmd("move 10 20 ms=300").args == {"x": 10, "y": 20, "ms": 300}
    assert cmd("move 10 20 MS=1").args == {"x": 10, "y": 20, "ms": 1}
    assert cmd("move(10, 20, ms=10000)").args == {"x": 10, "y": 20, "ms": 10_000}
    assert cmd("hover 10 20 ms=250").args == {"x": 10, "y": 20, "ms": 250}
    # Without ms= a move is what it was, and anything else after X Y is still ignored.
    assert cmd("move 10 20").args == {"x": 10, "y": 20}
    assert cmd("move 10 20 slowly").args == {"x": 10, "y": 20}
    assert cmd("move 10 20 ms=300 slowly").args == {"x": 10, "y": 20}
    # ASCII only, as for drag: a digit of another script, or ſ for s, is "anything else".
    for junk in ("ms=٣", "mſ=250", "ms=", "ms=1234567", "ms=-5", "ms=2.5"):
        assert cmd(f"move 10 20 {junk}").args == {"x": 10, "y": 20}, junk
    assert parse_line("move 10 20 ms=0").reason == "move ms must be 1-10000"
    assert parse_line("move 10 20 ms=10001").reason == "move ms must be 1-10000"
    assert parse_line("move 10 20 30 ms=5").reason == "move takes X Y ms=N"
    assert parse_line("move 10 20 slowly ms=5").reason == "move takes X Y ms=N"
    assert parse_line("move 10 ms=5").reason == "move needs X Y"
    assert parse_line("move 500 6 ms=5", width=100, height=100).reason == "point 500,6 outside screenshot"
    assert cmd("double 10 20 ms=300").args == {"x": 10, "y": 20}  # only a move takes a time
    # On the 0-1000 grid the point is converted and the time kept.
    (grid,) = parse_all("move 500 500 ms=300\n", width=200, height=100, space="norm1000")
    assert grid.args == {"x": 100, "y": 50, "ms": 300}
    assert grid.raw == "move 100 50 ms=300" and format_command(grid) == grid.raw
    assert format_command(cmd("move 1 2")) == "move 1 2"


def test_basic_verbs():
    assert cmd("move 10 20").args == {"x": 10, "y": 20}
    assert cmd("click 5 6").args == {"x": 5, "y": 6, "button": "left", "count": 1}
    assert cmd("click 5 6 right x2").args == {"x": 5, "y": 6, "button": "right", "count": 2}
    assert cmd("double 1 2").verb == "double"
    assert cmd("drag 1 2 3 4").args == {"x1": 1, "y1": 2, "x2": 3, "y2": 4}
    assert cmd("scroll 100 200 0 300").args == {"x": 100, "y": 200, "dx": 0, "dy": 300}
    assert cmd('type "hello world"').args == {"text": "hello world"}
    assert cmd("press cmd+shift+t").args == {"keys": ["cmd", "shift", "t"]}
    assert cmd("press Enter").args == {"keys": ["return"]}
    assert cmd("hold shift").args == {"key": "shift", "modifier": True}
    assert cmd("release shift").args["key"] == "shift"
    assert cmd("wait 250").args == {"ms": 250}
    assert cmd("inspect 1 2 30 40").args == {"x": 1, "y": 2, "w": 30, "h": 40}
    assert cmd('say "on it"').args == {"text": "on it"}
    assert cmd('done "searched"').args == {"text": "searched"}
    assert cmd('note "remember"').args == {"text": "remember"}
    assert cmd('task add "buy milk"').args == {"op": "add", "text": "buy milk"}
    assert cmd("task activate 3").args == {"op": "activate", "id": 3}
    assert cmd("task done 3").args == {"op": "done", "id": 3}


def test_lenient_forms():
    assert cmd("- click 10, 20").args["x"] == 10
    assert cmd("1. click(10, 20)").args["y"] == 20
    assert cmd("`press cmd+l`").args["keys"] == ["cmd", "l"]
    assert cmd("click 10.6 20.2").args == {"x": 11, "y": 20, "button": "left", "count": 1}
    assert cmd("type “smart quotes”").args["text"] == "smart quotes"
    assert cmd('type "line\\nbreak \\"q\\""').args["text"] == 'line\nbreak "q"'
    assert cmd("press cmd + l").args["keys"] == ["cmd", "l"]
    assert cmd("hotkey cmd+t").verb == "press"
    assert cmd("doubleclick 3 4").verb == "double"


def test_prose_is_ignored():
    assert parse_line("I will open the browser now.") is None
    assert parse_line("Move the mouse to the search box") is None
    assert parse_line("Type the query into the box") is None
    assert parse_line("") is None
    assert parse_line("# comment") is None


def test_rejections():
    assert isinstance(parse_line("click 10"), Rejected)
    assert isinstance(parse_line("press cmd+notakey"), Rejected)
    assert isinstance(parse_line("wait 999999"), Rejected)
    assert isinstance(parse_line("click 2000 10", width=1280, height=800), Rejected)
    assert isinstance(parse_line("click 1 2 sideways"), Rejected)
    assert isinstance(parse_line("task activate abc"), Rejected)
    assert isinstance(parse_line('type ""'), Rejected)


def test_incremental_parser_emits_only_complete_lines():
    p = LineParser(width=1280, height=800)
    assert p.feed("click 1") == []
    assert p.feed("0 20\npre") and p.buffer == "pre"
    out = p.feed('ss return\ntype "a')
    assert [c.verb for c in out] == ["press"]
    out = p.feed('b"\n')
    assert out[0].args["text"] == "ab"
    assert p.flush() == []


def test_code_fences_and_flush():
    text = '```\nclick 1 2\npress return\n```\ndone "ok"'
    out = parse_all(text)
    assert [c.verb for c in out] == ["click", "press", "done"]
    assert [c.index for c in out] == [0, 1, 2]
