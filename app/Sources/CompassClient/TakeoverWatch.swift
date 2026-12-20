import Foundation

/// After a takeover (`computer.input.nack`, scope `user-input`) the brain
/// pauses the task and continues once the user has been quiet for a while,
/// so it has to hear whether the user is still at it. From the takeover on
/// the session reports every burst of user input with another
/// `computer.input.nack` (same scope, no commands, nothing released), at most
/// one every `minInterval`, until the brain moves on (its next commands, a
/// confirmation, a new label, the task's end), the user stops everything, or
/// `window` seconds pass without any of those.
///
/// Pure bookkeeping on the session clock; `ClientSession` does the sending.
struct TakeoverWatch: Equatable, Sendable {
    /// How long after a takeover the user's input is still reported.
    static let window = 30.0
    /// The least time between two reports.
    static let minInterval = 0.25

    private(set) var until: Double?
    private(set) var lastSent = -Double.infinity

    /// The takeover nack went out at `t`: start (or restart) watching. It
    /// counts as a report, so the next one is at least `minInterval` later.
    mutating func begin(at t: Double) {
        until = t + Self.window
        lastSent = t
    }

    mutating func end() { until = nil }

    func active(at t: Double) -> Bool { until.map { t < $0 } ?? false }

    /// User input at `t`: true when it should be reported now.
    mutating func report(at t: Double) -> Bool {
        guard active(at: t) else {
            until = nil
            return false
        }
        guard t - lastSent >= Self.minInterval else { return false }
        lastSent = t
        return true
    }
}
