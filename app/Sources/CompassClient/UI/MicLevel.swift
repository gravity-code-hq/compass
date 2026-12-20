import Combine
import QuartzCore
import SwiftUI

/// The last few microphone levels, for the small live meter next to
/// "Listening". Pure and clock-injected. The microphone reports a level for
/// every buffer (about 47 a second at 48 kHz); a bar is added at most
/// `updatesPerSecond` times a second and holds the loudest level since the
/// last one, so the views redraw no more often than that.
public struct MicLevelHistory: Equatable, Sendable {
    public static let barCount = 9
    public static let updatesPerSecond = 24.0

    /// Oldest first, each 0...1.
    public private(set) var bars: [Double]
    private var peak = 0.0
    private var lastBar: TimeInterval?

    public init(barCount: Int = Self.barCount) {
        bars = Array(repeating: 0, count: max(1, barCount))
    }

    /// Takes one level (0...1). True when a bar was added, which is when the
    /// meter redraws.
    public mutating func push(_ level: Double, at now: TimeInterval) -> Bool {
        peak = max(peak, min(1, max(0, level.isFinite ? level : 0)))
        // A clock that went backwards starts the interval again.
        if let last = lastBar, now >= last, now - last < 1 / Self.updatesPerSecond { return false }
        lastBar = now
        bars.removeFirst()
        bars.append(peak)
        peak = 0
        return true
    }

    /// The microphone closed: flat again. True when anything changed.
    public mutating func reset() -> Bool {
        peak = 0
        lastBar = nil
        guard bars.contains(where: { $0 != 0 }) else { return false }
        bars = Array(repeating: 0, count: bars.count)
        return true
    }

    /// Bar height in points for a level: `floor` for silence, so a quiet room
    /// still shows a row of dots, up to `height`.
    public static func barHeight(_ level: Double, height: CGFloat, floor: CGFloat = 3) -> CGFloat {
        floor + (max(floor, height) - floor) * CGFloat(min(1, max(0, level)))
    }
}

/// Publishes the meter's bars, only when a bar was added. Separate from
/// `BuddyModel`, which publishes 60 times a second: a view that watches only
/// this redraws at the meter's own rate.
public final class MicLevelMeter: ObservableObject {
    @Published public private(set) var bars: [Double]
    private var history = MicLevelHistory()
    var clock: () -> TimeInterval = { CACurrentMediaTime() }

    public init() { bars = history.bars }

    public func push(_ level: Double) {
        if history.push(level, at: clock()) { bars = history.bars }
    }

    public func reset() {
        if history.reset() { bars = history.bars }
    }

    /// Fixed bars for screenshots and previews.
    public func show(_ sample: [Double]) {
        _ = history.reset()
        bars = sample
    }
}

/// A row of small bars, the newest on the right. Decoration next to the word
/// "Listening", which stays: VoiceOver skips the bars.
public struct MicLevelBars: View {
    public let bars: [Double]
    public var height: CGFloat = 14
    public var color: Color = Theme.Palette.canopy

    public init(bars: [Double], height: CGFloat = 14, color: Color = Theme.Palette.canopy) {
        self.bars = bars
        self.height = height
        self.color = color
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, level in
                Capsule().fill(color).frame(width: 2.5, height: MicLevelHistory.barHeight(level, height: height))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The live meter for views outside the overlay (the command box).
public struct MicLevelView: View {
    @ObservedObject var meter: MicLevelMeter
    public var height: CGFloat

    public init(meter: MicLevelMeter, height: CGFloat = 16) {
        self.meter = meter
        self.height = height
    }

    public var body: some View { MicLevelBars(bars: meter.bars, height: height) }
}
