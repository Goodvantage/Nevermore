import AppKit
import RavenProtocol
import NevermoreCore

/// Reply counts under thread roots. Raven's message rows say only that a
/// message started a thread, so roots on screen ask
/// `raven.api.threads.get_thread_details` for the count and members, a few at
/// a time, and `thread_reply` events keep the answers current (see
/// `ThreadSummaryBook` for the rules). The demo counts its cached replies.
extension AccountSession {
    /// Requests that run at once; the rest wait in the backlog.
    static let threadSummaryConcurrency = 4
    /// Roots waiting their turn. Older wishes give way: the reader has
    /// scrolled past them.
    static let threadSummaryBacklogLimit = 48
    /// Answers arriving together redraw the transcript once.
    static let threadSummaryNoticeDelay: Duration = .milliseconds(120)

    /// Whether `message` started a thread, as the transcript shows it.
    func startsThread(_ message: RavenMessage) -> Bool {
        message.messageType != "System" && (message.raw["is_thread"].bool || knownThreads.contains(message.id))
    }

    /// Asks for the summaries of the thread roots among `messages`, the
    /// rows a pane shows. Roots already known and fresh cost nothing.
    func requestThreadSummaries(for messages: [RavenMessage]) {
        guard !stopped else { return }
        let roots = messages.filter { startsThread($0) && !deletedIDs.contains($0.id) && !channelIsRevoked($0.channelID) }
        guard !roots.isEmpty else { return }
        if demo { countDemoThreads(roots); return }
        refreshThreadUnread(force: false)
        let now = Date()
        for root in roots where threadSummaries.needsRequest(root.id, now: now) {
            threadSummaryBacklog.removeAll { $0.threadID == root.id }
            threadSummaryBacklog.append((root.id, root.authorID))
        }
        if threadSummaryBacklog.count > Self.threadSummaryBacklogLimit {
            threadSummaryBacklog.removeFirst(threadSummaryBacklog.count - Self.threadSummaryBacklogLimit)
        }
        startThreadSummaryRequests()
    }

    /// Starts waiting requests up to the concurrency limit, newest first.
    private func startThreadSummaryRequests() {
        while threadSummaryRequests < Self.threadSummaryConcurrency, let next = threadSummaryBacklog.popLast() {
            guard !stopped, !deletedIDs.contains(next.threadID), let ticket = threadSummaries.begin(next.threadID, now: Date()) else { continue }
            threadSummaryRequests += 1
            Task { [weak self] in
                guard let self else { return }
                defer { self.threadSummaryRequests -= 1; self.startThreadSummaryRequests() }
                do {
                    let details = try await self.read("raven.api.threads.get_thread_details", ["thread_id": .string(ticket.threadID)])
                    guard !self.stopped else { return }
                    // A root deleted meanwhile shows no pill; its thread is gone.
                    guard !self.deletedIDs.contains(ticket.threadID) else { self.threadSummaries.fail(ticket, .denied, now: Date()); return }
                    guard let summary = ThreadSummary.parse(details: details, rootAuthor: next.rootAuthor) else {
                        self.threadSummaries.fail(ticket, .transient, now: Date()); return
                    }
                    // The redraw asks for the participants' photos.
                    if self.threadSummaries.finish(ticket, with: summary) { self.scheduleThreadSummaryNotice() }
                } catch {
                    guard !self.stopped else { return }
                    self.threadSummaries.fail(ticket, ThreadSummaryBook.Failure(error), now: Date())
                }
            }
        }
    }

    /// Applies a `thread_reply` event, which Raven sends to everyone with
    /// the thread's new count.
    func applyThreadReply(_ payload: JSONValue) {
        guard let threadID = payload["channel_id"].string, let count = payload["number_of_replies"].nonnegativeCount,
              count <= Int64(Int32.max) else { return }
        // The session redraws after every event, so no separate notice.
        threadSummaries.applyReply(threadID: threadID, replyCount: Int(count))
    }

    /// Forgets every summary and unread count; roots on screen ask again.
    func forgetThreadSummaries() {
        threadSummaries.removeAll(); threadSummaryBacklog.removeAll()
        threadSummaryNotice?.cancel(); threadSummaryNotice = nil
        threadUnreadTask?.cancel(); threadUnreadTask = nil
        threadUnread = nil; threadUnreadAskedAt = nil; threadUnreadStale = false
    }

    // MARK: Unread replies

    /// How old unread counts may get before a root on screen asks again.
    static let threadUnreadLifetime: TimeInterval = 60
    /// Events that change the counts arrive in bursts; one read follows.
    static let threadUnreadEventDelay: Duration = .milliseconds(800)

    /// Replies in `threadID` the reader has not seen: 0 for a read thread or
    /// one the reader does not take part in (Raven tracks only those), nil
    /// while unknown.
    func unreadReplies(inThread threadID: String) -> Int? {
        guard let threadUnread else { return nil }
        return threadUnread[threadID] ?? 0
    }

    /// Reads `get_unread_threads` again: after `threadUnreadLifetime`, or
    /// at once (after a short pause) when an event says counts changed. A
    /// failed read waits the lifetime too, so a site without the method or a
    /// Mac offline is not asked on every scroll.
    func refreshThreadUnread(force: Bool) {
        guard !demo, !stopped else { return }
        if !force, let asked = threadUnreadAskedAt, Date().timeIntervalSince(asked) < Self.threadUnreadLifetime { return }
        guard threadUnreadTask == nil else { threadUnreadStale = threadUnreadStale || force; return }
        threadUnreadTask = Task { [weak self] in
            if force { try? await Task.sleep(for: Self.threadUnreadEventDelay) }
            guard let self, !Task.isCancelled, !self.stopped else { return }
            defer {
                // Whoever cancelled this read cleared its handle, and may
                // have started the next read under it already.
                if !Task.isCancelled {
                    self.threadUnreadTask = nil
                    if self.threadUnreadStale, !self.stopped { self.threadUnreadStale = false; self.refreshThreadUnread(force: true) }
                }
            }
            self.threadUnreadAskedAt = Date()
            // A failed read keeps the last counts, as Home does: an empty
            // map would show every thread as read.
            guard let rows = try? await self.read("raven.api.threads.get_unread_threads"), !Task.isCancelled, !self.stopped else { return }
            let counts = ThreadSummary.unreadCounts(rows)
            guard counts != self.threadUnread else { return }
            self.threadUnread = counts
            self.notify()
        }
    }

    /// The reader has seen `threadID` up to its newest reply.
    func markThreadRead(_ threadID: String) {
        guard threadUnread?[threadID] != nil else { return }
        threadUnread?[threadID] = nil
        notify()
    }

    /// One line of a message's text, spoilers masked, for reply quotes.
    func replyPreview(_ message: RavenMessage) -> String {
        let plain: String
        if case .parsed(let document) = messageDocument(for: message) { plain = RichTextCodec.plainText(document) } else { plain = "" }
        return String(plain.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefix(120))
    }

    private func scheduleThreadSummaryNotice() {
        guard threadSummaryNotice == nil else { return }
        threadSummaryNotice = Task { [weak self] in
            try? await Task.sleep(for: Self.threadSummaryNoticeDelay)
            guard let self, !Task.isCancelled else { return }
            self.threadSummaryNotice = nil
            if !self.stopped { self.notify() }
        }
    }

    /// The demo has no server: count the replies it holds. A batch of files
    /// is one reply and System events are none, as Raven counts them.
    private func countDemoThreads(_ roots: [RavenMessage]) {
        // Every scroll asks; one count at a time is plenty for the demo.
        guard threadSummaryNotice == nil, threadSummaryRequests == 0 else { return }
        threadSummaryRequests += 1
        Task { [weak self] in
            guard let self else { return }
            defer { self.threadSummaryRequests -= 1 }
            var changed = false
            for root in roots {
                guard !self.stopped, let rows = try? await self.cachedMessages(channelID: root.id, limit: 5000) else { continue }
                let replies = rows.filter { $0.messageType != "System" && !self.deletedIDs.contains($0.id) }
                let count = Set(replies.map { $0.raw["message_batch_id"].string ?? $0.id }).count
                let summary = ThreadSummary(replyCount: count, participants: ThreadSummary.ordered(rows.map(\.authorID) + [root.authorID], rootAuthor: root.authorID))
                changed = self.threadSummaries.record(root.id, summary) || changed
            }
            if changed { self.scheduleThreadSummaryNotice() }
        }
    }
}
