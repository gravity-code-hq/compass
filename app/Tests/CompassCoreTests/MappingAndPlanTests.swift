import Testing
@testable import CompassCore

@Suite struct MappingAndPlanTests {
    let main = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2)

    @Test func frameSizeCapsLongEdge() {
        let (w, h) = Mapping.frameSize(widthPt: 1512, heightPt: 982, scale: 2)
        #expect(w == 1280)
        #expect(h == 831)
        let (w2, h2) = Mapping.frameSize(widthPt: 800, heightPt: 600, scale: 1)
        #expect(w2 == 800 && h2 == 600)
    }

    @Test func toGlobalAndBack() {
        let m = Mapping(shotW: 1280, shotH: 831, display: main)
        let p = m.toGlobal(640, 415)
        #expect(abs(p.x - 756.6) < 0.2)
        #expect(abs(p.y - 491.0) < 0.6)
        let s = m.toShot(p.x, p.y)
        #expect(s?.x == 640)
        #expect(s?.y == 415)
        // clamps outside points
        let c = m.toGlobal(-50, 99999)
        #expect(c.x > 0 && c.y < 982)
    }

    @Test func secondaryDisplayWithNegativeOrigin() {
        let left = DisplayGeometry(id: 2, x: -1920, y: -200, widthPt: 1920, heightPt: 1080, scale: 1)
        let m = Mapping(shotW: 1280, shotH: 720, display: left)
        let p = m.toGlobal(0, 0)
        #expect(abs(p.x - (-1919.2)) < 0.1)
        #expect(abs(p.y - (-199.25)) < 0.06)
        #expect(m.toShot(10, 10) == nil)  // that point is on the main display
        #expect(left.contains(-5, 0))
        #expect(!left.contains(5, 0))
    }

    @Test func planClickAndDouble() throws {
        var held = HeldState()
        let m = Mapping(shotW: 1512, shotH: 982, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 1))
        let evs = try EventPlanner.plan(.click(x: 10, y: 20, button: .left, count: 1), mapping: m, held: &held)
        #expect(evs.map(\.kind) == [.mouseMove, .sleep, .mouseDown, .mouseUp])
        #expect(evs[2].x == 10.5)
        let dbl = try EventPlanner.plan(.double(x: 10, y: 20), mapping: m, held: &held)
        #expect(dbl.filter { $0.kind == .mouseDown }.map(\.clickState) == [1, 2])
        #expect(throws: EventPlanner.PlanError.noMapping) { try EventPlanner.plan(.move(x: 1, y: 1), mapping: nil, held: &held) }
    }

    /// A click hovers first: the pointer arrives at the target, rests there
    /// for `hoverDwellMs`, then presses. Once per click line, whatever its
    /// button or count, and for nothing but a click.
    @Test func aClickHoversOnItsTargetBeforeItPresses() throws {
        var held = HeldState()
        let m = Mapping(shotW: 100, shotH: 100, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 100, scale: 1))
        func plan(_ line: String) throws -> [OSEvent] {
            try EventPlanner.plan(#require(CommandParser.parse(line, width: 100, height: 100)?.command), mapping: m, held: &held)
        }
        #expect((60...120).contains(EventPlanner.hoverDwellMs))
        let dwell = "sleep(\(EventPlanner.hoverDwellMs)ms)"
        #expect(try plan("click 10 20").map(\.describe)
            == ["mouse_move(10.5,20.5)", dwell, "mouse_down(10.5,20.5) left", "mouse_up(10.5,20.5) left"])
        // One move and one dwell, before the first press only.
        for line in ["double 10 20", "click 10 20 right x3"] {
            let evs = try plan(line)
            #expect(evs.prefix(3).map(\.kind) == [.mouseMove, .sleep, .mouseDown], "\(line)")
            #expect(evs.filter { $0.kind == .mouseMove }.count == 1 && evs.filter { $0.kind == .sleep }.count == 1, "\(line)")
            #expect(evs[0].x == evs[2].x && evs[0].y == evs[2].y, "\(line)")
        }
        // Nothing else waits: no dwell in a move, a scroll, typing, keys or a held button.
        for line in ["move 10 20", "scroll 10 20 0 120", #"type "hello""#, "press cmd+a", "hold mouse", "release mouse"] {
            #expect(try plan(line).allSatisfy { $0.kind != .sleep }, "\(line)")
        }
        // A drag keeps its own short pause after the press, and gains none before it.
        #expect(try plan("drag 0 0 80 0").prefix(3).map(\.kind) == [.mouseMove, .mouseDown, .sleep])
        // Element commands act through accessibility: nothing is planned, so nothing waits.
        #expect(try EventPlanner.plan(.pressElement(n: 1), mapping: m, held: &held).isEmpty)
        #expect(try EventPlanner.plan(.typeElement(n: 1, text: "x"), mapping: m, held: &held).isEmpty)
    }

    /// `move X Y ms=N`; the same lines and steps as test_act.py
    /// (`glide_steps`): without ms=, or without knowing where the pointer is,
    /// a move is one jump.
    @Test func aTimedMoveGlidesFromWhereThePointerIs() throws {
        let m = Mapping(shotW: 100, shotH: 100, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 100, scale: 1))
        func glide(_ line: String, from pointer: (x: Double, y: Double)?, held: HeldState = HeldState()) throws -> [OSEvent] {
            var held = held
            return try EventPlanner.plan(#require(CommandParser.parse(line, width: 100, height: 100)?.command), mapping: m, held: &held,
                                         pointer: pointer)
        }
        #expect(try glide("move 60 80", from: (10, 20)).map(\.describe) == ["mouse_move(60.5,80.5)"])
        #expect(try glide("move 60 80 ms=60", from: nil).map(\.describe) == ["mouse_move(60.5,80.5)"])
        // 60 ms in 12 ms steps: wait, step, wait, step... and arrive at the target itself.
        let evs = try glide("move 60 80 ms=60", from: (10, 20))
        #expect(evs.map(\.describe) == [
            "sleep(12ms)", "mouse_move(20.1,32.1)", "sleep(12ms)", "mouse_move(30.2,44.2)", "sleep(12ms)", "mouse_move(40.3,56.3)",
            "sleep(12ms)", "mouse_move(50.4,68.4)", "sleep(12ms)", "mouse_move(60.5,80.5)",
        ])
        #expect(evs.last?.x == 60.5 && evs.last?.y == 80.5)
        let short = EventPlanner.glideSteps(from: (0, 0), to: (99, 0), ms: 5)  // too short for a second step
        #expect(short.points.map(\.x) == [99] && short.points.map(\.y) == [0] && short.pause == 5)
        let still = EventPlanner.glideSteps(from: (5, 5), to: (5, 5), ms: 100)  // no distance: it only waits
        #expect(still.points.map(\.x) == [5] && still.points.map(\.y) == [5] && still.pause == 100)
        let long = EventPlanner.glideSteps(from: (0, 0), to: (99, 0), ms: 10_000)  // never more than 600 steps
        #expect(long.points.count == 600 && long.pause == 16 && long.points.last?.x == 99 && long.points.last?.y == 0)
        // With a button held the steps are drags, and held modifiers ride along.
        var held = HeldState()
        held.keys = ["shift"]
        held.button = .right
        let stroke = try glide("move 60 80 ms=24", from: (10, 20), held: held).filter { $0.kind != .sleep }
        #expect(stroke.count == 2 && stroke.allSatisfy { $0.kind == .mouseDrag && $0.button == .right && $0.flags == 0x0002_0000 })
    }

    @Test func planPressWithHeldModifier() throws {
        var held = HeldState()
        _ = try EventPlanner.plan(.hold(key: "shift"), mapping: nil, held: &held)
        #expect(held.flags == 0x0002_0000)
        let evs = try EventPlanner.plan(.press(keys: ["cmd", "t"]), mapping: nil, held: &held)
        #expect(evs.map(\.describe) == [
            "key_down(cmd=0x37) flags=0x120000",
            "key_down(t=0x11) flags=0x120000",
            "key_up(t=0x11) flags=0x120000",
            "key_up(cmd=0x37) flags=0x20000",
        ])
    }

    /// The same steps as `drag_steps` in act/events.py: a plain drag is
    /// unchanged, a path reaches every waypoint, a timed drag keeps one speed.
    @Test func dragPlansItsPathAndTime() throws {
        var held = HeldState()
        let m = Mapping(shotW: 100, shotH: 100, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 100, scale: 1))
        func plan(_ line: String) throws -> [OSEvent] {
            try EventPlanner.plan(#require(CommandParser.parse(line, width: 100, height: 100)?.command), mapping: m, held: &held)
        }
        func drags(_ evs: [OSEvent]) -> [OSEvent] { evs.filter { $0.kind == .mouseDrag } }
        func slept(_ evs: [OSEvent]) -> Int { evs.filter { $0.kind == .sleep }.map(\.ms).reduce(0, +) }

        let plain = try plan("drag 0 0 80 0")
        #expect(plain.map(\.kind).prefix(3) == [.mouseMove, .mouseDown, .sleep])
        #expect(drags(plain).count == 8 && slept(plain) == 50 + 8 * 12)
        #expect(plain.last?.kind == .mouseUp && plain.last?.x == 80.5 && plain.last?.y == 0.5)

        let path = try plan("drag 0 0 30 0 30 40")
        #expect(drags(path).count == 16 && slept(path) == 50 + 16 * 12)
        #expect(drags(path)[7].x == 30.5 && drags(path)[7].y == 0.5)  // the waypoint, exactly
        #expect(path.last?.x == 30.5 && path.last?.y == 40.5)

        // 600 ms: 50 steps, shared 3:4 between legs of 30 and 40 points.
        let timed = try plan("drag 0 0 30 0 30 40 ms=600")
        #expect(drags(timed).count == 50 && slept(timed) == 50 + 50 * 12)
        #expect(drags(timed)[20].x == 30.5 && drags(timed)[20].y == 0.5)
        #expect(EventPlanner.dragSteps([(0, 0), (30, 0), (30, 40)], ms: 600).steps == [21, 29])

        #expect(drags(try plan("drag 5 5 5 5 ms=100")).count == 1)  // no distance: one step
        #expect(drags(try plan("drag 0 0 99 0 ms=5")).count == 1)  // too short for a second step
        let long = try plan("drag 0 0 99 0 ms=10000")
        #expect(drags(long).count == 600 && slept(long) == 50 + 600 * 16)  // capped at 600 steps
    }

    @Test func holdMouseMakesMoveADrag() throws {
        var held = HeldState()
        let m = Mapping(shotW: 100, shotH: 100, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 100, scale: 1))
        _ = try EventPlanner.plan(.holdMouse(button: .left), mapping: m, held: &held)
        let mv = try EventPlanner.plan(.move(x: 50, y: 50), mapping: m, held: &held)
        #expect(mv.first?.kind == .mouseDrag)
        _ = try EventPlanner.plan(.hold(key: "cmd"), mapping: nil, held: &held)
        #expect(held.names == ["cmd", "mouse_left"])
        let rel = EventPlanner.releaseAll(&held)
        #expect(rel.map(\.kind) == [.mouseUp, .keyUp])
        #expect(held.isEmpty)
    }

    @Test func releaseAllAtThePressPointDragsBackThenLetsGoThere() {
        var held = HeldState()
        held.button = .left
        held.keys = ["shift"]
        let rel = EventPlanner.releaseAll(&held, at: (x: 10, y: 72))
        #expect(rel.map(\.kind) == [.mouseDrag, .mouseUp, .keyUp])
        #expect(rel[0].x == 10 && rel[0].y == 72 && rel[1].x == 10 && rel[1].y == 72)
        #expect(held.isEmpty)
    }

    @Test func typeChunksAt20UTF16Units() throws {
        var held = HeldState()
        let text = String(repeating: "a", count: 45)
        let evs = try EventPlanner.plan(.type(text: text), mapping: nil, held: &held)
        #expect(evs.map { $0.text?.count ?? 0 } == [20, 20, 5])
        // emoji are 2 UTF-16 units and must not be split
        let e = try EventPlanner.plan(.type(text: String(repeating: "\u{1F600}", count: 11)), mapping: nil, held: &held)
        #expect(e.map { $0.text?.utf16.count ?? 0 } == [20, 2])
    }

    @Test func scrollDirection() throws {
        var held = HeldState()
        let m = Mapping(shotW: 100, shotH: 100, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 100, heightPt: 100, scale: 1))
        let evs = try EventPlanner.plan(.scroll(x: 5, y: 5, dx: 0, dy: 120), mapping: m, held: &held)
        #expect(evs[1].dy == -3)
        let small = try EventPlanner.plan(.scroll(x: 5, y: 5, dx: 0, dy: -5), mapping: m, held: &held)
        #expect(small[1].dy == 1)
    }
}
