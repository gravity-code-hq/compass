import Testing
@testable import CompassCore

@Suite struct ParserTests {
    func cmd(_ s: String, w: Int? = nil, h: Int? = nil) -> Command? { CommandParser.parse(s, width: w, height: h)?.command }
    func rejected(_ s: String, w: Int? = nil, h: Int? = nil) -> String? {
        if case .rejected(let r)? = CommandParser.parse(s, width: w, height: h)?.result { return r }
        return nil
    }

    @Test func numericBounds() {
        #expect(rejected("wait " + String(repeating: "9", count: 500)) != nil)
        #expect(rejected("scroll 0 0 0 2147483648") != nil)
        #expect(cmd("move 2.5 3.5") == .move(x: 2, y: 4))
    }

    @Test func basicVerbs() {
        #expect(cmd("move 10 20") == .move(x: 10, y: 20))
        #expect(cmd("click 10 20") == .click(x: 10, y: 20, button: .left, count: 1))
        #expect(cmd("click 10 20 right x2") == .click(x: 10, y: 20, button: .right, count: 2))
        #expect(cmd("double 5 6") == .double(x: 5, y: 6))
        #expect(cmd("drag 1 2 3 4") == .drag(x1: 1, y1: 2, x2: 3, y2: 4))
        #expect(cmd("scroll 100 200 0 -120") == .scroll(x: 100, y: 200, dx: 0, dy: -120))
        #expect(cmd(#"type "Jev""#) == .type(text: "Jev"))
        #expect(cmd("press cmd+shift+t") == .press(keys: ["cmd", "shift", "t"]))
        #expect(cmd("press Enter") == .press(keys: ["return"]))
        // Menu routes the planner prompt teaches: Help-menu search, settings.
        #expect(cmd("press cmd+shift+/") == .press(keys: ["cmd", "shift", "/"]))
        #expect(cmd("press cmd+,") == .press(keys: ["cmd", ","]))
        #expect(cmd("hold shift") == .hold(key: "shift"))
        #expect(cmd("release all") == .release(key: "all"))
        #expect(cmd("hold mouse right") == .holdMouse(button: .right))
        #expect(cmd("release mouse") == .releaseMouse)
        #expect(cmd("wait 250") == .wait(ms: 250))
        #expect(cmd("inspect 1 2 30 40") == .inspect(x: 1, y: 2, w: 30, h: 40))
        #expect(cmd(#"say "on it""#) == .say(text: "on it"))
        #expect(cmd(#"done "searched""#) == .done(text: "searched"))
        #expect(cmd(#"task add "buy milk""#) == .taskAdd(text: "buy milk"))
        #expect(cmd("task activate 3") == .taskActivate(id: 3))
        #expect(cmd("task done 2") == .taskDone(id: 2))
        #expect(cmd(#"note "remember this""#) == .note(text: "remember this"))
    }

    @Test func lenientForms() {
        #expect(cmd("- click 10, 20") == .click(x: 10, y: 20, button: .left, count: 1))
        #expect(cmd("1. click 10 20") == .click(x: 10, y: 20, button: .left, count: 1))
        #expect(cmd("`click 10 20`") == .click(x: 10, y: 20, button: .left, count: 1))
        #expect(cmd("click(10, 20)") == .click(x: 10, y: 20, button: .left, count: 1))
        #expect(cmd("type “smart quotes”") == .type(text: "smart quotes"))
        #expect(cmd("doubleclick 3 4") == .double(x: 3, y: 4))
        #expect(cmd("rightclick 3 4") == .click(x: 3, y: 4, button: .right, count: 1))
        #expect(cmd("hotkey cmd+c") == .press(keys: ["cmd", "c"]))
        #expect(cmd("click 10.6 20.4") == .click(x: 11, y: 20, button: .left, count: 1))
        #expect(cmd(#"type "a\nb""#) == .type(text: "a\nb"))
        #expect(cmd("press cmd++") == .press(keys: ["cmd", "+"]))
    }

    @Test func proseIsIgnored() {
        #expect(CommandParser.parse("I will click the search field now") == nil)
        #expect(CommandParser.parse("Type the query into the box") == nil)
        #expect(CommandParser.parse("Move the mouse to the button") == nil)
        #expect(CommandParser.parse("# comment") == nil)
        #expect(CommandParser.parse("   ") == nil)
        #expect(CommandParser.parse("click1 2") == nil)
    }

    /// `drag` with waypoints and a duration; the same rules as commands.py.
    @Test func dragThroughWaypointsAndTimed() {
        #expect(cmd("drag 1 2 3 4 5 6") == .drag(x1: 1, y1: 2, x2: 5, y2: 6, via: [DragPoint(x: 3, y: 4)]))
        #expect(cmd("drag 1 2 3 4 5 6 7 8 ms=400")
            == .drag(x1: 1, y1: 2, x2: 7, y2: 8, via: [DragPoint(x: 3, y: 4), DragPoint(x: 5, y: 6)], ms: 400))
        #expect(cmd("drag 1 2 3 4 MS=250") == .drag(x1: 1, y1: 2, x2: 3, y2: 4, ms: 250))
        #expect(cmd("drag(1, 2, 3, 4, 5, 6, ms=300)") == .drag(x1: 1, y1: 2, x2: 5, y2: 6, via: [DragPoint(x: 3, y: 4)], ms: 300))
        // Anything else after the first four numbers is ignored, as before.
        #expect(cmd("drag 1 2 3 4 left") == .drag(x1: 1, y1: 2, x2: 3, y2: 4))
        #expect(cmd("drag 1 2 3 4 5 6 slowly") == .drag(x1: 1, y1: 2, x2: 3, y2: 4))
        #expect(rejected("drag 1 2 3 4 5") == "drag needs X Y pairs: an odd number of coordinates")
        #expect(rejected("drag 1 2 3 4 ms=0") == "drag ms must be 1-10000")
        #expect(rejected("drag 1 2 3 4 ms=10001") == "drag ms must be 1-10000")
        #expect(rejected("drag 1 2 3 4 x ms=5") == "drag needs X Y pairs before ms=N")
        #expect(rejected("drag 1 2 3 4 500 6", w: 100, h: 100) == "drag point outside screenshot")
        let many = (0..<41).map { "\($0) \($0)" }.joined(separator: " ")
        #expect(rejected("drag " + many) == "drag takes at most 40 points")
        #expect(cmd("drag " + (0..<40).map { "\($0) \($0)" }.joined(separator: " ")) != nil)
        // The point a drag acts on is still where it presses.
        #expect(cmd("drag 1 2 3 4 5 6")?.point.map { [$0.x, $0.y] } == [1, 2])
    }

    /// `move X Y ms=N`; the same lines and answers as test_commands.py.
    @Test func moveTakesADuration() {
        #expect(cmd("move 10 20 ms=300") == .move(x: 10, y: 20, ms: 300))
        #expect(cmd("move 10 20 MS=1") == .move(x: 10, y: 20, ms: 1))
        #expect(cmd("move(10, 20, ms=10000)") == .move(x: 10, y: 20, ms: 10_000))
        #expect(cmd("hover 10 20 ms=250") == .move(x: 10, y: 20, ms: 250))
        // Without ms= a move is what it was, and anything else after X Y is still ignored.
        #expect(cmd("move 10 20") == .move(x: 10, y: 20, ms: nil))
        #expect(cmd("move 10 20 slowly") == .move(x: 10, y: 20))
        #expect(cmd("move 10 20 ms=300 slowly") == .move(x: 10, y: 20))
        // ASCII only, as for drag: a digit of another script, or ſ for s, is "anything else".
        for junk in ["ms=٣", "mſ=250", "ms=", "ms=1234567", "ms=-5", "ms=2.5"] {
            #expect(cmd("move 10 20 \(junk)") == .move(x: 10, y: 20), "\(junk)")
        }
        #expect(rejected("move 10 20 ms=0") == "move ms must be 1-10000")
        #expect(rejected("move 10 20 ms=10001") == "move ms must be 1-10000")
        #expect(rejected("move 10 20 30 ms=5") == "move takes X Y ms=N")
        #expect(rejected("move 10 20 slowly ms=5") == "move takes X Y ms=N")
        #expect(rejected("move 10 ms=5") == "move needs X Y")
        #expect(rejected("move 500 6 ms=5", w: 100, h: 100) == "point 500,6 outside screenshot")
        #expect(cmd("double 10 20 ms=300") == .double(x: 10, y: 20))  // only a move takes a time
        // Still a pointer command at its target, and never one Guide lets through.
        #expect(cmd("move 10 20 ms=300")?.point.map { [$0.x, $0.y] } == [10, 20])
        #expect(cmd("move 10 20 ms=300")?.isGuideSafe == false && cmd("move 10 20 ms=300")?.verb == "move")
    }

    @Test func rejections() {
        #expect(rejected("click 2000 10", w: 1280, h: 800) == "point 2000,10 outside screenshot")
        #expect(rejected("click 10 20 x5") == "click count must be 1-3")
        #expect(rejected("click 10 20 sideways") == "unknown click option 'sideways'")
        #expect(rejected("wait 99999") == "wait must be 0-10000 ms")
        #expect(rejected("press cmd+banana") != nil)
        #expect(rejected("drag 1 2 3") == "drag needs X1 Y1 X2 Y2")
        #expect(rejected("inspect 1 2 0 5") == "inspect needs positive W H")
        #expect(rejected("task activate x") == "task activate needs a numeric ID")
        #expect(rejected(#"type """#) == "type needs text")
    }

    @Test func streamingLineParser() {
        var p = LineParser(width: 1280, height: 800)
        var got: [Command] = []
        for chunk in ["Sure.\n```\ncli", "ck 10 20\ntype \"J", "ev\"\n``", "`\npress ret", "urn"] {
            got += p.feed(chunk).compactMap(\.command)
        }
        #expect(got == [.click(x: 10, y: 20, button: .left, count: 1), .type(text: "Jev")])
        got += p.flush().compactMap(\.command)
        #expect(got.last == .press(keys: ["return"]))
        #expect(p.prose == ["Sure."])
        #expect(p.count == 3)
    }

    @Test func keys() {
        #expect(Keys.normalize("Ctrl") == "control")
        #expect(Keys.normalize("⌘") == "cmd")
        #expect(Keys.normalize("nope") == nil)
        #expect(Keys.parseCombo("+") == nil)
        #expect(Keys.parseCombo("plus") == ["+"])
        #expect(Keys.parseCombo("cmd++") == ["cmd", "+"])
        #expect(Keys.parseCombo("cmd+plus") == ["cmd", "+"])
        #expect(Keys.flags(for: ["cmd", "shift"]) == 0x0012_0000)
        #expect(Keys.codes["return"] == 36)
    }
}
