import Foundation
import RavenProtocol

/// What a thread root shows under it in the transcript: how many replies
/// the thread holds and who takes part in it. Raven counts a batch of files
/// as one reply and leaves System events ("… added Lukas.") out.
public struct ThreadSummary: Equatable, Sendable {
    public var replyCount: Int
    /// Member user IDs in display order: the root's author first, then the
    /// others by ID, so the avatars under a root do not reshuffle.
    public var participants: [String]

    public init(replyCount: Int, participants: [String]) {
        self.replyCount = max(0, replyCount)
        self.participants = participants
    }

    /// The words on the pill under a thread root.
    public var title: String { Self.title(replyCount: replyCount) }

    public static func title(replyCount: Int) -> String {
        switch replyCount {
        case ...0: return "No replies yet"
        case 1: return "1 reply"
        default: return "\(replyCount) replies"
        }
    }

    /// Reads a `raven.api.threads.get_thread_details` answer:
    /// `{"members": {"<user>": {...}}, "message_count": N}`. Nil when the
    /// count is missing or not a count, so a malformed answer never shows
    /// as "No replies yet".
    public static func parse(details: JSONValue, rootAuthor: String?) -> ThreadSummary? {
        guard let count = details["message_count"].nonnegativeCount, count <= Int64(Int32.max) else { return nil }
        return ThreadSummary(replyCount: Int(count), participants: participants(members: details["members"], rootAuthor: rootAuthor))
    }

    /// Unread replies per thread from `get_unread_threads`, which lists
    /// only threads with something unread: `[{"name", "unread_count"}]`.
    /// Counts are capped for display; malformed rows are skipped.
    public static func unreadCounts(_ rows: JSONValue) -> [String: Int] {
        Dictionary(rows.array.compactMap { row -> (String, Int)? in
            guard let id = row["name"].string, !id.isEmpty, let count = row["unread_count"].nonnegativeCount, count >= 1 else { return nil }
            return (id, Int(min(count, 9999)))
        }, uniquingKeysWith: max)
    }

    /// Member IDs from Raven's member map. JSON objects arrive unordered, so
    /// the order is made here.
    public static func participants(members: JSONValue, rootAuthor: String?) -> [String] {
        ordered(members.object.keys, rootAuthor: rootAuthor)
    }

    /// The root's author first, then the others by ID, without duplicates.
    public static func ordered(_ ids: some Sequence<String>, rootAuthor: String?) -> [String] {
        let sorted = Set(ids.filter { !$0.isEmpty }).sorted()
        guard let rootAuthor, sorted.contains(rootAuthor) else { return sorted }
        return [rootAuthor] + sorted.filter { $0 != rootAuthor }
    }
}

/// Reply counts for thread roots, kept per account session. Raven's message
/// rows carry no count, so the app asks `get_thread_details` for roots on
/// screen and keeps the answers live from `thread_reply` events, which carry
/// the new count.
///
/// This mirrors Raven web's thread meta store:
/// - Only threads already asked about are patched by events; a thread nobody
///   looked at is counted when it first comes on screen.
/// - A broken realtime connection may have dropped events, so every count
///   becomes stale and is asked for again when its root is next on screen.
///   A stale count is still shown until the answer arrives.
/// - An event that lands while a request is out is newer than that
///   request's answer, so the answer's count is dropped (its members kept).
///
/// Ordering uses a logical clock, never wall time, so it is exact.
public struct ThreadSummaryBook: Sendable {
    /// One request for one thread, as issued by `begin`.
    public struct Ticket: Equatable, Sendable {
        public let threadID: String
        let epoch: Int
        let issued: UInt64
    }

    /// Why a request failed, which decides when to ask again.
    public enum Failure: Equatable, Sendable {
        /// The site has no such method (Raven 2.x): stop asking until the
        /// realtime connection returns, and show roots without counts.
        case unsupported
        /// Network trouble or a server hiccup: ask again after `retryDelay`.
        case transient
        /// This thread is not readable: ask again only after a reconnect.
        case denied

        /// What a failed `get_thread_details` request means for asking again.
        public init(_ error: Error) {
            guard let error = error as? RavenError else { self = .transient; return }
            if error.isPermissionDenied { self = .denied; return }
            guard case .http(let status, let kind) = error else { self = .transient; return }
            switch (status, kind) {
            // The root is gone: Raven's permission check loads it, and
            // Frappe answers a missing document with DoesNotExistError (404).
            // Only this thread is affected.
            case (404, _), (_, "DoesNotExistError"): self = .denied
            // Raven 2.x has threads but not this method. Frappe answers a
            // method it cannot resolve with a plain ValidationError (417):
            // "Failed to get method …" or "Method not found".
            case (417, "ValidationError"): self = .unsupported
            default: self = .transient
            }
        }
    }

    private struct Entry: Sendable {
        var summary: ThreadSummary
        var epoch: Int
        /// When an event last set the count.
        var patched: UInt64?
        /// True until a request has answered: the entry was made by an event
        /// that arrived while the first request was out.
        var awaitingMembers: Bool
    }

    /// How long a transient failure waits before the root is asked about again.
    public static let retryDelay: TimeInterval = 60

    private var entries: [String: Entry] = [:]
    private var inFlight: [String: Ticket] = [:]
    private var failures: [String: (epoch: Int, retryAt: Date?)] = [:]
    private var clock: UInt64 = 0
    /// Counts realtime breaks; entries from an older epoch are stale.
    public private(set) var epoch = 0
    /// The site lacks `get_thread_details`; pills say "Replies" until
    /// the realtime connection returns.
    public private(set) var isUnsupported = false

    public init() {}

    /// The summary to show, stale or not; nil while nothing is known yet.
    /// An entry an event made before its first answer has no members yet,
    /// but its count is already the newest one.
    public func summary(for threadID: String) -> ThreadSummary? { entries[threadID]?.summary }

    /// Whether `threadID` needs a request now.
    public func needsRequest(_ threadID: String, now: Date) -> Bool {
        guard !isUnsupported, !threadID.isEmpty, inFlight[threadID] == nil else { return false }
        if let failure = failures[threadID], failure.epoch == epoch {
            guard let retryAt = failure.retryAt, now >= retryAt else { return false }
        }
        guard let entry = entries[threadID] else { return true }
        return entry.epoch < epoch || entry.awaitingMembers
    }

    /// Records a request for `threadID`; nil when none is needed.
    public mutating func begin(_ threadID: String, now: Date) -> Ticket? {
        guard needsRequest(threadID, now: now) else { return nil }
        clock += 1
        let ticket = Ticket(threadID: threadID, epoch: epoch, issued: clock)
        inFlight[threadID] = ticket
        return ticket
    }

    /// Applies an answer. Returns true when the shown summary changed.
    @discardableResult
    public mutating func finish(_ ticket: Ticket, with answer: ThreadSummary) -> Bool {
        guard inFlight[ticket.threadID] == ticket else { return false }
        inFlight[ticket.threadID] = nil
        failures[ticket.threadID] = nil
        let previous = entries[ticket.threadID]
        var next = Entry(summary: answer, epoch: ticket.epoch, patched: nil, awaitingMembers: false)
        if let previous, let patched = previous.patched, patched > ticket.issued {
            // An event arrived after the request went out: its count is newer.
            next.summary.replyCount = previous.summary.replyCount
            next.epoch = max(previous.epoch, ticket.epoch)
            next.patched = patched
        }
        entries[ticket.threadID] = next
        return previous?.summary != next.summary
    }

    /// Records a summary counted locally, such as the demo's, as fresh.
    /// Returns true when the shown summary changed.
    @discardableResult
    public mutating func record(_ threadID: String, _ summary: ThreadSummary) -> Bool {
        let previous = entries[threadID]?.summary
        entries[threadID] = Entry(summary: summary, epoch: epoch, patched: nil, awaitingMembers: false)
        return previous != summary
    }

    /// Records a failed request.
    public mutating func fail(_ ticket: Ticket, _ failure: Failure, now: Date) {
        guard inFlight[ticket.threadID] == ticket else { return }
        inFlight[ticket.threadID] = nil
        switch failure {
        case .unsupported: isUnsupported = true
        case .transient: failures[ticket.threadID] = (epoch, now.addingTimeInterval(Self.retryDelay))
        case .denied: failures[ticket.threadID] = (epoch, nil)
        }
    }

    /// Applies a `thread_reply` event. Threads nobody asked about are left
    /// alone. Returns true when the shown summary changed.
    @discardableResult
    public mutating func applyReply(threadID: String, replyCount: Int) -> Bool {
        guard replyCount >= 0 else { return false }
        clock += 1
        if var entry = entries[threadID] {
            let changed = entry.summary.replyCount != replyCount
            entry.summary.replyCount = replyCount
            // A live event proves the connection: the count is current again.
            entry.epoch = epoch
            entry.patched = clock
            entries[threadID] = entry
            return changed
        }
        guard inFlight[threadID] != nil else { return false }
        entries[threadID] = Entry(summary: ThreadSummary(replyCount: replyCount, participants: []), epoch: epoch, patched: clock, awaitingMembers: true)
        return true
    }

    /// The realtime connection broke: events may have been missed, so every
    /// count is stale, and requests still out may answer with old counts.
    public mutating func connectionBroke() {
        epoch += 1
    }

    /// The realtime connection is back. A site that lacked the method is
    /// asked again: an update may have added it, and a method that failed
    /// to load while the server was being updated loads now. A Raven 2.x
    /// site costs one round of failed requests per reconnect.
    public mutating func connectionReturned() {
        isUnsupported = false
    }

    /// Forgets the given threads, as when their conversation's access ends.
    public mutating func forget(_ threadIDs: some Sequence<String>) {
        for id in threadIDs { entries[id] = nil; inFlight[id] = nil; failures[id] = nil }
    }

    /// Forgets everything, as when the account signs out.
    public mutating func removeAll() { self = ThreadSummaryBook() }
}
