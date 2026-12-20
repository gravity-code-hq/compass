import Foundation

/// Task recordings (Settings > Privacy > Record tasks): where the video files
/// live, what they are called and which ones go when a new one starts. Pure
/// rules; the files are written by `CompassClient/TaskRecorder.swift`.
/// Recordings never leave the Mac, so they are in no disclosure text.
public enum RecordingFiles {
    public static let folderName = "Recordings"
    public static let fileExtension = "mp4"
    /// Kept at most this long, and at most this much in total.
    public static let maxAge: TimeInterval = 14 * 24 * 3600
    public static let maxBytes: Int64 = 2 * 1024 * 1024 * 1024
    /// One recording never runs longer than this.
    public static let maxDuration: TimeInterval = 600

    /// The one line under the toggle. It names the three things a user has to
    /// know before turning it on: local only, how long, and what is in them.
    public static let settingsNote = "Saves a video of each task on this Mac. Recordings are never uploaded and show whatever was on screen during the task. They are kept for 14 days, up to 2 GB in total; the oldest are deleted first."

    /// Inside the app's own folder (~/Library/Application Support/Compass).
    public static func folder(in profile: URL) -> URL {
        profile.appendingPathComponent(folderName, isDirectory: true)
    }

    /// "2026-12-20 14.03.21": the local date and time a recording started.
    /// Never the task's words: a file name shows up in Finder, Spotlight and
    /// backups, and a request can hold anything.
    public static func stem(for date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: date)
    }

    /// `copy` 1 is the plain name; a second recording started in the same
    /// second is "2026-12-20 14.03.21 2.mp4".
    public static func name(for date: Date, timeZone: TimeZone = .current, copy: Int = 1) -> String {
        let stem = stem(for: date, timeZone: timeZone)
        return (copy > 1 ? "\(stem) \(copy)" : stem) + "." + fileExtension
    }

    /// The first name for `date` that `taken` does not hold already.
    public static func freeName(for date: Date, timeZone: TimeZone = .current, taken: (String) -> Bool) -> String {
        var copy = 1
        while copy < 1000, taken(name(for: date, timeZone: timeZone, copy: copy)) { copy += 1 }
        return name(for: date, timeZone: timeZone, copy: copy)
    }

    /// A recording in progress is "<name>.partial.mp4" until it is finalized:
    /// an .mp4 that was never finalized does not play, so one left behind (the
    /// app was killed) is told apart by name and removed.
    public static func partialName(_ name: String) -> String {
        let stem = (name as NSString).deletingPathExtension
        return stem + ".partial." + fileExtension
    }

    public static func isPartial(_ name: String) -> Bool {
        name.lowercased().hasSuffix(".partial." + fileExtension)
    }

    /// A finished recording: any .mp4 in the folder that is not in progress.
    public static func isRecording(_ name: String) -> Bool {
        (name as NSString).pathExtension.lowercased() == fileExtension && !isPartial(name)
    }

    public struct File: Equatable, Sendable {
        public var url: URL
        public var modified: Date
        public var bytes: Int64
        public init(url: URL, modified: Date, bytes: Int64) {
            self.url = url
            self.modified = modified
            self.bytes = bytes
        }
    }

    /// Which recordings go when a new one starts: every one older than
    /// `maxAge`, then the oldest of the rest until they fit in `maxBytes`.
    /// Oldest first.
    public static func expired(_ files: [File], now: Date, maxAge: TimeInterval = maxAge,
                               maxBytes: Int64 = maxBytes) -> [URL] {
        let oldestFirst = files.sorted { ($0.modified, $0.url.path) < ($1.modified, $1.url.path) }
        var gone: [URL] = []
        var kept: [File] = []
        for f in oldestFirst {
            if now.timeIntervalSince(f.modified) > maxAge { gone.append(f.url) } else { kept.append(f) }
        }
        var total = kept.reduce(Int64(0)) { $0 + $1.bytes }
        for f in kept where total > maxBytes {
            gone.append(f.url)
            total -= f.bytes
        }
        return gone
    }

    /// The finished recordings in `directory` (none when it does not exist).
    public static func list(_ directory: URL, fm: FileManager = .default) -> [File] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let urls = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else { return [] }
        return urls.compactMap { url in
            guard isRecording(url.lastPathComponent), let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true else { return nil }
            return File(url: url, modified: v.contentModificationDate ?? .distantPast, bytes: Int64(v.fileSize ?? 0))
        }
    }

    /// Recordings left in progress by a run that was killed.
    public static func partials(_ directory: URL, fm: FileManager = .default) -> [URL] {
        ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { isPartial($0.lastPathComponent) }
    }

    /// "3 recordings, 41 MB" for Settings; "No recordings yet." when empty.
    public static func summary(_ files: [File]) -> String {
        guard !files.isEmpty else { return "No recordings yet." }
        let size = ByteCountFormatter.string(fromByteCount: files.reduce(Int64(0)) { $0 + $1.bytes }, countStyle: .file)
        return "\(files.count) recording\(files.count == 1 ? "" : "s"), \(size)"
    }
}

/// When a recording starts and ends. One file per task: it starts when a task
/// becomes active (a typed, spoken or queued request alike: the brain says
/// `active` for each when its turn comes) and ends when the task is done or
/// stopped, on Stop or Esc twice, when the session ends, when recording is
/// turned off, or after `maxDuration`. Pure: the caller does what it answers.
public struct TaskRecordingPlan: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case start, finish }

    public var maxDuration: TimeInterval
    public private(set) var enabled = false
    /// The task the brain last said is active ("<session>/<task id>"), known
    /// whether or not it is recorded: a recording starts only when a task
    /// becomes active, so a later update of the same task (new notes), or one
    /// that arrives after Stop, never starts a second file for it.
    public private(set) var active: String?
    public private(set) var recording = false
    /// When the current recording began (the caller's clock, seconds).
    public private(set) var startedAt: Double?

    public init(maxDuration: TimeInterval = RecordingFiles.maxDuration) {
        self.maxDuration = maxDuration
    }

    /// A `task.updated` from the brain.
    public mutating func task(_ key: String, state: String, now: Double) -> [Action] {
        switch state {
        case "active":
            guard active != key else { return [] }
            // Another task took over without the first one ending (its last
            // update was lost): its recording ends here.
            var out = end()
            active = key
            if enabled {
                recording = true
                startedAt = now
                out.append(.start)
            }
            return out
        case "done", "stopped":
            guard active == key else { return [] }  // a queued task that was dropped, or an old one
            active = nil
            return end()
        default:
            return []  // queued: nothing runs yet
        }
    }

    /// Stop or Esc twice. The task stays the active one until the brain says
    /// it stopped, so nothing it still sends about it records again.
    public mutating func stop() -> [Action] { end() }

    /// The session closed (disconnect, reconnect, quit): no task is active.
    public mutating func sessionEnded() -> [Action] {
        active = nil
        return end()
    }

    /// Settings > Privacy > Record tasks. Off ends the recording in progress;
    /// on waits for the next task to become active.
    public mutating func setEnabled(_ on: Bool) -> [Action] {
        enabled = on
        return on ? [] : end()
    }

    /// The length cap: call with the current time, as often as you like.
    public mutating func tick(now: Double) -> [Action] {
        guard recording, let startedAt, now - startedAt >= maxDuration else { return [] }
        return end()
    }

    private mutating func end() -> [Action] {
        guard recording else { return [] }
        recording = false
        startedAt = nil
        return [.finish]
    }
}
