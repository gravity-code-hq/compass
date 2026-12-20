import Foundation
import Testing
@testable import CompassClient

/// The bars after each level given as (level, time); `added` says which made a new bar.
private func feed(_ history: inout MicLevelHistory, _ levels: [(Double, TimeInterval)]) -> [Bool] {
    levels.map { history.push($0.0, at: $0.1) }
}

@Test func theMeterAddsAtMostTwentyFourBarsASecond() {
    var history = MicLevelHistory()
    // The microphone reports about 47 levels a second (1024 frames at 48 kHz).
    let added = feed(&history, (0..<470).map { (0.5, 100 + Double($0) / 47) }).filter { $0 }.count
    #expect(added <= 10 * 24 + 1, "10 seconds of audio: at most 24 redraws a second")
    #expect(added >= 10 * 20, "and still live: about one bar every two levels")
    #expect(MicLevelHistory.updatesPerSecond <= 30)
}

@Test func aBarHoldsTheLoudestLevelSinceTheLastOne() {
    var history = MicLevelHistory(barCount: 3)
    #expect(history.bars == [0, 0, 0])
    let first = feed(&history, [(0.2, 0), (0.9, 0.01), (0.1, 0.02)])
    #expect(first == [true, false, false], "a level that comes too soon adds no bar")
    #expect(history.bars == [0, 0, 0.2], "nothing redraws between bars")
    let second = feed(&history, [(0.3, 0.05)])
    #expect(second == [true])
    #expect(history.bars == [0, 0.2, 0.9], "the loud moment in between is not lost")
    let third = feed(&history, [(0.4, 0.10)])
    #expect(third == [true])
    #expect(history.bars == [0.2, 0.9, 0.4], "the oldest bar leaves on the left")
}

@Test func levelsOutsideTheRangeAreClampedAndABackwardsClockStillDraws() {
    var history = MicLevelHistory(barCount: 2)
    let odd = feed(&history, [(7, 10), (-3, 11), (.nan, 12)])
    #expect(odd == [true, true, true])
    #expect(history.bars == [0, 0])
    let back = feed(&history, [(1.5, 5)])
    #expect(back == [true], "the clock went backwards: start again, never stall")
    #expect(history.bars == [0, 1])
}

@Test func theMeterGoesFlatWhenTheMicrophoneCloses() {
    var history = MicLevelHistory(barCount: 3)
    _ = history.push(0.6, at: 0)
    let cleared = history.reset()
    #expect(cleared)
    #expect(history.bars == [0, 0, 0])
    let again = history.reset()
    #expect(!again, "already flat: nothing to redraw")
    let fresh = history.push(0.3, at: 0.001)
    #expect(fresh, "a new recording draws its first bar at once")
}

@Test func silenceStillShowsARowOfDots() {
    #expect(MicLevelHistory.barHeight(0, height: 14) == 3)
    #expect(MicLevelHistory.barHeight(1, height: 14) == 14)
    #expect(MicLevelHistory.barHeight(0.5, height: 14) == 8.5)
    #expect(MicLevelHistory.barHeight(9, height: 14) == 14)
    #expect(MicLevelHistory.barHeight(-1, height: 14) == 3)
}

@Test func theOverlayModelFeedsTheMeterAndClearsIt() {
    let model = BuddyModel()
    var now: TimeInterval = 50
    model.meter.clock = { now }
    var redraws = 0
    let watch = model.meter.objectWillChange.sink { redraws += 1 }
    defer { watch.cancel() }

    for _ in 0..<47 {  // one second of microphone levels
        model.setMicLevel(0.7)
        now += 1.0 / 47
    }
    #expect(redraws <= 25 && redraws >= 20)
    #expect(model.meter.bars.last == 0.7)
    #expect(model.meter.bars.count == MicLevelHistory.barCount)

    model.endMicLevel()
    #expect(model.meter.bars.allSatisfy { $0 == 0 })
}
