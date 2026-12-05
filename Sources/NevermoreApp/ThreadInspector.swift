import AppKit
import RavenProtocol
import NevermoreCore

/// One thread beside its conversation, as Raven's web client and Slack show
/// it: the message that started the thread, a divider with the reply count,
/// the replies rendered by the conversation's own renderer, and a reply
/// field (`ThreadReplyComposer`).
///
/// The pane belongs to its window and works through the window's account
/// session. While the keyboard focus is inside it, AppKit asks this view
/// controller about a menu command before the window, so every message
/// command the window answers is answered here as well: for the message
/// under the pane's caret, or declined. None falls through to the
/// conversation's own selection. Commands that need nothing of the pane
/// are handed to the window with the pane's message (`forwarding`).
@MainActor final class ThreadInspector: NSViewController, NSTextViewDelegate, NSMenuItemValidation {
    /// Below this window width the shell hides the pane without releasing it.
    static let minimumWindowWidth: CGFloat = 1000
    let session: AccountSession
    let rootMessage: RavenMessage
    weak var conversation: ConversationWindow?
    let subscriptionID = UUID()
    let transcript = TranscriptView()
    let scroll = NSScrollView()
    private(set) lazy var replyField = ThreadReplyComposer(pane: self)
    /// The replies on screen, oldest first, without pending sends.
    private(set) var rows: [RavenMessage] = []
    /// The root as the cache last had it, so edits and reactions show.
    private(set) var root: RavenMessage
    /// Each message's range in the transcript, the root's first.
    private(set) var messageRanges: [(NSRange, RavenMessage)] = []
    /// The owning window forgets this pane when it discards private content.
    var onInvalidated: (@MainActor () -> Void)?
    var isDetached: Bool { detached }
    var hasAccess: Bool {
        !session.stopped && !session.deletedIDs.contains(rootMessage.id)
            && !ChannelPolicy.isRevoked(channelID: rootMessage.id, revoked: session.revokedChannels, threadParents: session.threadParents)
            && !ChannelPolicy.isRevoked(channelID: rootMessage.channelID, revoked: session.revokedChannels, threadParents: session.threadParents)
    }
    /// Whether the keyboard focus is in the pane.
    var holdsFocus: Bool {
        guard isViewLoaded, let responder = view.window?.firstResponder as? NSView else { return false }
        return responder.isDescendant(of: view)
    }
    /// The last control of the pane in the window's key view loop.
    var lastKeyView: NSView { replyField.sendButton }
    /// The first control of the pane in the window's key view loop.
    var firstKeyView: NSView { windowButton }

    private let backdrop = ThemeBackdropView(role: .conversation)
    private let titleLabel = NSTextField(labelWithString: "Thread")
    private let windowButton = NSButton(image: ThreadInspector.symbol("macwindow.badge.plus", "macwindow", label: "Open in New Window"), target: nil, action: nil)
    private let closeButton = NSButton(image: ThreadInspector.symbol("xmark", label: "Close Thread"), target: nil, action: nil)
    private let noticeRow = NSStackView()
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")
    private let retryButton = NSButton(title: "Try Again", target: nil, action: nil)
    private let progress = NSProgressIndicator()
    private let hoverBar = MessageHoverBar()
    private var hoveredMessageID: String?
    private let quickReactions = QuickReactionPopover()
    private var observers: [NSObjectProtocol] = []
    private var refreshTask: Task<Void, Never>?
    private var earlierTask: Task<Void, Never>?
    private var renderTask: Task<Void, Never>?
    private var detached = false
    private var refreshing = false
    /// Page sizes for the newest window and a window the reader paged back.
    private static let newestPageSize = 500
    /// One server page in `Session.load`; a full page implies older history.
    private static let serverPageSize = AccountSession.historyPageSize
    /// The oldest reply in a paged window; nil means the live newest window.
    private var oldestLoaded: RavenMessage?
    private var loadingEarlier = false
    private var hasOlder = true
    /// The server's whole thread is cached, so the replies on screen can be
    /// counted for the divider.
    private var loadedAll = false
    /// Pages the reader has gone back, so the render window grows with them.
    private var pagedPages = 0
    /// The oldest reply an automatic load at the top already asked behind.
    private var autoEarlierFirstID: String?
    /// What Try Again repeats.
    private enum FailedStep { case refresh, earlier }
    private var failedStep: FailedStep?
    private var following = true
    /// A render found the transcript under a press; see `LiveResizeTextView`.
    private var renderAfterPress = false
    /// Keeps the bottom of the replies in place while the pane changes shape.
    private var viewportKeeper: TranscriptViewportKeeper?
    private var expandedCode = Set<String>()
    private var codeCommands: [URL: CodeCommand] = [:]
    /// The newest reply already reported as seen.
    private var lastSeenCreation: String?
    /// A render was asked for while the pane was hidden.
    private var renderWhenShown = false

    init(session: AccountSession, rootMessage: RavenMessage, conversation: ConversationWindow) {
        self.session = session; self.rootMessage = rootMessage; self.root = rootMessage; self.conversation = conversation
        super.init(nibName: nil, bundle: nil)
        session.threadParents[rootMessage.id] = rootMessage.channelID
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func symbol(_ names: String..., label: String) -> NSImage {
        for name in names { if let image = NSImage(systemSymbolName: name, accessibilityDescription: label) { return image } }
        return NSImage()
    }

    override func loadView() {
        let pane = ThreadPaneView(); pane.owner = self
        view = pane
        pane.setAccessibilityElement(true); pane.setAccessibilityRole(.group)

        // Only the title, as in Slack: the pane sits beside the conversation
        // its thread belongs to, so a link back there would do nothing.
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for button in [windowButton, closeButton] {
            button.isBordered = false; button.contentTintColor = .secondaryLabelColor; button.symbolConfiguration = .init(pointSize: 13, weight: .regular)
            button.setContentHuggingPriority(.required, for: .horizontal)
        }
        windowButton.target = self; windowButton.action = #selector(openWindow); windowButton.toolTip = "Open in New Window"
        closeButton.target = self; closeButton.action = #selector(closeInspector); closeButton.toolTip = "Close Thread (Esc)"
        let header = NSStackView(views: [titleLabel, NSView(), windowButton, closeButton]); header.orientation = .horizontal; header.alignment = .centerY; header.spacing = 10
        header.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 12)

        let noticeIcon = NSImageView(image: Self.symbol("exclamationmark.triangle", label: "Warning")); noticeIcon.contentTintColor = .secondaryLabelColor
        noticeLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize); noticeLabel.textColor = .secondaryLabelColor
        noticeLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        retryButton.controlSize = .small; retryButton.bezelStyle = .push; retryButton.target = self; retryButton.action = #selector(retryFailedStep)
        noticeRow.setViews([noticeIcon, noticeLabel, retryButton], in: .leading); noticeRow.spacing = 6; noticeRow.alignment = .centerY
        noticeRow.edgeInsets = NSEdgeInsets(top: 2, left: 14, bottom: 2, right: 12); noticeRow.isHidden = true

        configureTranscript()
        progress.style = .spinning; progress.controlSize = .small; progress.isDisplayedWhenStopped = false
        progress.setAccessibilityLabel("Loading replies")

        let stack = NSStackView(views: [header, noticeRow, scroll, replyField.view])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        for item in [backdrop, stack, progress] as [NSView] { item.translatesAutoresizingMaskIntoConstraints = false; pane.addSubview(item) }
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical); scroll.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: pane.leadingAnchor), backdrop.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: pane.topAnchor), backdrop.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: pane.leadingAnchor), stack.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            stack.topAnchor.constraint(equalTo: pane.safeAreaLayoutGuide.topAnchor, constant: 8), stack.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor), noticeRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor), replyField.view.widthAnchor.constraint(equalTo: stack.widthAnchor),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
            progress.centerXAnchor.constraint(equalTo: scroll.centerXAnchor), progress.topAnchor.constraint(equalTo: scroll.topAnchor, constant: 8),
        ])
        // In the loop the window splices this pane into.
        windowButton.nextKeyView = closeButton; closeButton.nextKeyView = transcript
        transcript.nextKeyView = replyField.attachButton
        updateHeader()
        applyTheme()
    }

    private func configureTranscript() {
        transcript.isEditable = false; transcript.isSelectable = true; transcript.isRichText = true; transcript.drawsBackground = false
        transcript.textContainerInset = NSSize(width: transcript.readingColumnInset, height: 10); transcript.applyColumnInsets()
        transcript.isVerticallyResizable = true; transcript.isHorizontallyResizable = false; transcript.autoresizingMask = .width
        transcript.textContainer?.widthTracksTextView = true
        transcript.delegate = self; transcript.usesFindBar = true; transcript.isIncrementalSearchingEnabled = true
        transcript.setAccessibilityLabel("Thread replies")
        // A read-only text view still takes drags; files go to the reply field.
        transcript.unregisterDraggedTypes()
        transcript.textContainer?.replaceLayoutManager(TranscriptLayoutManager())
        transcript.minSize = .zero; transcript.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        // No width yet: an arbitrary one would be added again when the clip view
        // first grows, leaving wrapped text off screen.
        transcript.frame = NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: 300)
        transcript.messageMenu = { [weak self] in self?.messageMenu() }
        transcript.onHover = { [weak self] point in self?.updateHover(at: point) }
        transcript.avatarImage = { [weak self] userID in self?.session.avatarImage(for: userID) }
        transcript.onChipHover = { [weak self] point in self?.chip(at: point) != nil }
        transcript.onChipPress = { [weak self] event in self?.pressChip(event) ?? false }
        // Undo in the replies takes back typing in the reply field.
        transcript.borrowedUndoManager = { [weak self] in self?.replyField.textView.undoManager }
        transcript.onUserSelection = { [weak self] in self?.updateMessageHighlight() }
        transcript.onReplyQuotePress = { [weak self] id in self?.showQuoted(id) }
        transcript.onTypeToCompose = { [weak self] event in
            guard let self else { return false }
            // Escape leaves the thread, as it leaves the File panel.
            if event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty { self.closeFromKeyboard(); return true }
            return self.replyField.typeToCompose(event)
        }
        transcript.preview = { [weak self] in self?.readOn() }
        transcript.pressDidEnd = { [weak self] in
            guard let self, self.renderAfterPress else { return }
            self.renderAfterPress = false; self.render()
        }
        scroll.documentView = transcript; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.backgroundColor = .textBackgroundColor
        // The replies sit below the pane's header, clear of the toolbar. An
        // automatic inset would come and go as the pane is shown again and
        // move the text under a reader the keeper has put back.
        scroll.automaticallyAdjustsContentInsets = false; scroll.contentInsets = NSEdgeInsetsZero
        quickReactions.onChoose = { [weak self] emoji, messageID in self?.toggleReaction(emoji, messageID: messageID) }
        quickReactions.onMore = { [weak self] messageID in
            guard let self, let message = self.messageRanges.first(where: { $0.1.id == messageID })?.1 else { return }
            self.conversation?.chooseReaction(for: message)
        }
    }

    func applyTheme() {
        guard isViewLoaded else { return }
        let manager = ThemeManager.shared
        backdrop.apply(manager.current, decorations: false)
        // Classic keeps an opaque text background, as the conversation does.
        scroll.drawsBackground = manager.current.isClassic
        (view as? ThreadPaneView)?.drawsTextBackground = manager.current.isClassic
        transcript.linkTextAttributes = ConversationWindow.transcriptLinkAttributes
        replyField.applyTheme()
        view.needsDisplay = true
    }

    private var parentChannel: RavenChannel? { session.channels.first { $0.id == rootMessage.channelID } }

    /// VoiceOver still hears where the thread lives.
    private func updateHeader() {
        guard isViewLoaded else { return }
        let name = parentChannel.map { $0.isDM ? $0.title : "#\($0.title)" }
        view.setAccessibilityLabel(name.map { "Thread in \($0)" } ?? "Thread")
    }

    // MARK: Lifecycle

    func start() {
        loadViewIfNeeded()
        session.attach(window: subscriptionID, channelID: rootMessage.id)
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .sessionChanged, object: nil, queue: .main) { [weak self] note in
            let source = note.object as? AccountSession
            MainActor.assumeIsolated {
                guard let self, source === self.session else { return }
                self.updateHeader(); self.render(); self.replyField.sessionChanged()
            }
        })
        observers.append(center.addObserver(forName: .draftChanged, object: nil, queue: .main) { [weak self] note in
            let source = note.object as? AccountSession
            let changed = note.userInfo?["channel"] as? String
            MainActor.assumeIsolated {
                guard let self, source === self.session, changed == self.rootMessage.id else { return }
                self.replyField.restoreDraft()
            }
        })
        observers.append(center.addObserver(forName: .sessionAvatarsChanged, object: nil, queue: .main) { [weak self] note in
            let source = note.object as? AccountSession
            MainActor.assumeIsolated {
                guard let self, source === self.session else { return }
                self.transcript.needsDisplay = true; self.replyField.mentionPopover.refreshArtwork()
            }
        })
        observers.append(center.addObserver(forName: NSScrollView.didLiveScrollNotification, object: scroll, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadEarlierIfAtTop() }
        })
        let keeper = TranscriptViewportKeeper(scrollView: scroll, textView: transcript)
        keeper.isFollowing = { [weak self] in self?.following ?? false }
        keeper.onMove = { [weak self] in self?.seenVisible(); self?.transcriptDidScroll() }
        viewportKeeper = keeper
        replyField.start()
        render()
        startRefresh()
    }

    func waitUntilLoaded() async { await refreshTask?.value; await renderTask?.value }

    override func viewDidAppear() {
        super.viewDidAppear()
        if renderWhenShown { render() }
    }

    func detach() {
        guard !detached else { return }
        detached = true; refreshTask?.cancel(); earlierTask?.cancel(); renderTask?.cancel(); session.attach(window: subscriptionID, channelID: nil)
        viewportKeeper?.invalidate(); viewportKeeper = nil
        for observer in observers { NotificationCenter.default.removeObserver(observer) }; observers.removeAll()
        quickReactions.close(); hideHoverBar()
        replyField.tearDown()
        transcript.clearText(); rows = []; messageRanges = []; codeCommands.removeAll(); expandedCode.removeAll()
        oldestLoaded = nil; loadingEarlier = false; hasOlder = true; loadedAll = false; pagedPages = 0; failedStep = nil
        if isViewLoaded { progress.stopAnimation(nil); noticeRow.isHidden = true }
        let invalidated = onInvalidated; onInvalidated = nil; invalidated?()
    }

    @objc private func closeInspector() { conversation?.closeThreadInspector() }

    /// Escape: the pane closes and typing goes back to the conversation.
    func closeFromKeyboard() {
        guard let conversation else { return }
        conversation.closeThreadInspector()
        conversation.focusComposer()
    }

    /// Opens the thread in its own window, which takes over from the pane.
    @objc func openWindow() {
        guard hasAccess, let conversation else { detach(); return }
        let thread = session.localThreadChannel(root: rootMessage)
        replyField.persistBeforeLeaving()
        conversation.closeThreadInspector()
        conversation.app.open(session: session, channel: thread)
    }

    /// The pane's newest end again, as after sending a reply.
    func followLatest() { following = true; render() }

    /// "Name: preview" of a message in the thread, for the reply quote.
    func summary(for id: String) -> String {
        guard let message = ([root] + rows).first(where: { $0.id == id }) else { return "a reply" }
        let name = session.authorName(message), preview = session.replyPreview(message)
        return preview.isEmpty ? name : "\(name): \(preview)"
    }

    // MARK: Loading

    private func startRefresh() {
        refreshTask?.cancel()
        refreshing = true; updateProgress()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.refreshing = false; self.updateProgress() } }
            do {
                // A page dropped for a deletion or a disconnect elsewhere is
                // asked for once more.
                var published = try await self.session.load(channelID: self.rootMessage.id)
                if !published, !Task.isCancelled, !self.detached { published = try await self.session.load(channelID: self.rootMessage.id) }
                let stored = try await self.session.store.messages(channelID: self.rootMessage.id, limit: Self.newestPageSize)
                let cached = try await self.session.cachedMessages(channelID: self.rootMessage.id, limit: Self.newestPageSize)
                guard !Task.isCancelled, !self.detached else { return }
                self.oldestLoaded = nil
                self.pagedPages = 0
                // Without a fresh page the cache says nothing about where the
                // thread starts: older replies stay on offer, and the divider
                // takes the server's count.
                self.hasOlder = !published || max(stored.count, cached.count) >= Self.serverPageSize
                self.loadedAll = !self.hasOlder
                if self.failedStep == .refresh { self.clearNotice() }
                self.render()
            } catch {
                guard !Task.isCancelled, !self.detached, !(error is CancellationError) else { return }
                self.showNotice("Replies could not be loaded. \(error.localizedDescription)", retry: .refresh)
                self.render()
            }
        }
    }

    /// Go ▸ Load Earlier Messages while the pane has focus, and scrolling to
    /// the top: the page before the oldest loaded reply.
    @objc func loadEarlier() {
        // The viewport-bounded rows can trim above the oldest loaded reply,
        // so prefer the recorded boundary as the fetch cursor.
        guard !loadingEarlier, !detached, hasOlder, let oldest = oldestLoaded ?? rows.first else { return }
        loadingEarlier = true; updateProgress()
        earlierTask = Task { [weak self] in
            guard let self else { return }
            defer { self.loadingEarlier = false; self.updateProgress(); self.render() }
            do {
                let published = try await self.session.load(channelID: self.rootMessage.id, olderThan: oldest.id)
                // A dropped page says nothing about what lies before `oldest`.
                guard published, !Task.isCancelled, !self.detached else { return }
                let older = try await self.session.store.messages(
                    channelID: self.rootMessage.id, limit: Self.serverPageSize,
                    before: MessageBoundary(creation: oldest.creation, id: oldest.id))
                if self.failedStep == .earlier { self.clearNotice() }
                guard let boundary = older.first else { self.hasOlder = false; self.loadedAll = true; return }
                self.oldestLoaded = boundary
                self.pagedPages += 1
                self.hasOlder = older.count >= Self.serverPageSize
                self.loadedAll = !self.hasOlder
            } catch {
                guard !Task.isCancelled, !self.detached, !(error is CancellationError) else { return }
                self.showNotice("Earlier replies could not be loaded. \(error.localizedDescription)", retry: .earlier)
            }
        }
    }

    private func loadEarlierIfAtTop() {
        guard !detached, !refreshing, hasOlder, let first = rows.first, autoEarlierFirstID != first.id else { return }
        let clip = scroll.contentView.bounds
        guard transcript.bounds.height > clip.height, clip.minY <= 24 else { return }
        autoEarlierFirstID = first.id
        loadEarlier()
    }

    private func updateProgress() {
        guard isViewLoaded else { return }
        if loadingEarlier || (refreshing && rows.isEmpty) { progress.startAnimation(nil) } else { progress.stopAnimation(nil) }
    }

    private func showNotice(_ text: String, retry: FailedStep) {
        failedStep = retry
        noticeLabel.stringValue = text
        noticeRow.isHidden = false
    }

    private func clearNotice() {
        failedStep = nil
        noticeRow.isHidden = true
    }

    @objc private func retryFailedStep() {
        guard !detached, let step = failedStep else { return }
        clearNotice()
        switch step {
        case .refresh: startRefresh()
        case .earlier: autoEarlierFirstID = nil; loadEarlier()
        }
    }

    // MARK: Rendering

    /// Distinct replies as Raven counts them: a batch of files is one and
    /// System events are none.
    static func replyCount(in rows: [RavenMessage]) -> Int {
        Set(rows.filter { $0.messageType != "System" }.map { $0.raw["message_batch_id"].string ?? $0.id }).count
    }

    /// The words on the divider under a thread's root: the replies on
    /// screen counted when they are the whole thread, else the server's
    /// count, else no number at all.
    static func dividerTitle(counted: Int, known: Int?, complete: Bool) -> String {
        if complete { return ThreadSummary.title(replyCount: counted) }
        if let known { return ThreadSummary.title(replyCount: max(known, counted)) }
        return "Replies"
    }

    private static var readingSize: CGFloat {
        let stored = UserDefaults.standard.double(forKey: "fontSize")
        return CGFloat(stored.isFinite && stored > 0 ? min(30, max(11, stored)) : 14)
    }

    func render() {
        guard !detached else { return }
        guard hasAccess else { detach(); return }
        // Hidden by a narrow window or the File panel: the text is laid out
        // again when the pane is back, so the reader's place, remembered at
        // the pane's real width, is not taken at a passing one.
        if isViewLoaded, view.window == nil { renderWhenShown = true; return }
        renderWhenShown = false
        renderTask?.cancel()
        renderTask = Task { [weak self] in
            guard let self else { return }
            do {
                // The window grows by one server page per page-back so the
                // recorded boundary stays inside it.
                let windowSize = Self.newestPageSize + self.pagedPages * Self.serverPageSize
                // One row beyond the window says older replies are cached,
                // so the window does not reach the thread's start.
                var rows = try await self.session.cachedMessages(channelID: self.rootMessage.id, limit: windowSize + 1)
                let truncated = rows.count > windowSize
                if truncated { rows.removeFirst(rows.count - windowSize) }
                let cachedRoot = try? await self.session.cachedMessage(id: self.rootMessage.id, channelID: self.rootMessage.channelID)
                let operations = (try? await self.session.store.operations(channelID: self.rootMessage.id)) ?? []
                guard !Task.isCancelled, !self.detached, self.hasAccess else { return }
                rows.removeAll { self.session.deletedIDs.contains($0.id) }
                if truncated { self.hasOlder = true; self.loadedAll = false }
                if let oldest = self.oldestLoaded {
                    if let index = rows.firstIndex(where: { $0.id == oldest.id }) {
                        rows = Array(rows[index...])
                    } else {
                        // New replies pushed the boundary out of the window,
                        // or it was deleted: the next page counts back from
                        // the window's first reply.
                        self.oldestLoaded = nil
                    }
                }
                // Counted before the byte budget trims the window, so a
                // whole thread is counted whole.
                let counted = Self.replyCount(in: rows)
                let visibleAnchor = self.following ? nil : self.firstVisibleEntry().map { ($0.1.id, self.rect($0.0).minY - self.scroll.contentView.bounds.minY) }
                // The default 500-row bound would trim a paged window back to
                // its newest rows and drop the page just fetched; the byte
                // budget still applies.
                rows = MessageWindow.bounded(rows, anchorID: visibleAnchor?.0, maxRows: max(MessageWindow.maximumRows, windowSize))
                if let cachedRoot { self.root = cachedRoot }
                if self.transcript.isTrackingPress { self.renderAfterPress = true; return }
                self.rows = rows
                self.apply(rows: rows, counted: counted, operations: operations, visibleAnchor: visibleAnchor)
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                self.showNotice(error.localizedDescription, retry: .refresh)
            }
        }
    }

    private func apply(rows: [RavenMessage], counted: Int, operations: [SendOperation], visibleAnchor: (String, CGFloat)?) {
        // Decided before the text moves: replacing it scrolls the clip view,
        // and that scroll is not the reader leaving the newest reply.
        let wasFollowing = following
        let caret = caretAnchor()
        let metrics = TranscriptMetrics(size: Self.readingSize, compact: UserDefaults.standard.bool(forKey: "compactMessages"))
        var context = TranscriptRenderer.Context()
        context.parentChannelID = rootMessage.channelID
        context.showsThreadPills = false
        context.pinnedIDs = parentChannel.map { MessageMarks.pinnedMessageIDs(in: $0) } ?? []
        context.expandedCode = expandedCode
        context.offersInlineYouTube = false
        // Accepted sends show at once as the replies they will become.
        context.pendingSends = Dictionary(uniqueKeysWithValues: operations.map { ("outbox-\($0.id.uuidString)", $0) })
        let known = session.threadSummaries.summary(for: rootMessage.id)?.replyCount
        context.lead = TranscriptRenderer.Lead(message: root, divider: Self.dividerTitle(counted: counted, known: known, complete: loadedAll), selectable: true)
        let rendered = TranscriptRenderer.render(rows + operations.map { session.pendingMessage(for: $0) }, session: session, metrics: metrics, context: context)
        session.loadAvatars(rendered.authors)
        codeCommands = rendered.commands; expandedCode.formIntersection(rendered.visibleCode)
        viewportKeeper?.isReplacingText = true
        transcript.metrics = metrics
        transcript.hoveredCardLocation = nil
        let selection = transcript.selectedRange()
        transcript.textStorage?.setAttributedString(rendered.text)
        messageRanges = rendered.ranges
        if let caret, let range = messageRanges.first(where: { $0.1.id == caret.id })?.0 {
            transcript.setSelectedRange(NSRange(location: range.location + min(caret.offset, max(range.length - 1, 0)), length: 0))
        } else if caret == nil, NSMaxRange(selection) <= rendered.text.length {
            transcript.setSelectedRange(selection)
        }
        transcript.layoutManager?.ensureLayout(for: transcript.textContainer!)
        transcript.hoverMessageLocation = hoveredMessageID.flatMap { id in messageRanges.first { $0.1.id == id }?.0.location }
        if transcript.highlightRect != nil { updateMessageHighlight() } else { transcript.caretMessageLocation = nil }
        following = wasFollowing
        if following { transcript.scrollToEndOfDocument(nil) }
        else if let visibleAnchor, let range = messageRanges.first(where: { $0.1.id == visibleAnchor.0 })?.0 {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, rect(range).minY - visibleAnchor.1)))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        viewportKeeper?.isReplacingText = false
        // With every reply on screen the pill under the root can say so
        // at once, as a live event would.
        if loadedAll, session.threadSummaries.applyReply(threadID: rootMessage.id, replyCount: counted) { session.notify() }
        repositionQuickReactions(); followHoverBarAfterReflow()
        updateProgress()
        seenVisible(); viewportKeeper?.capture()
    }

    /// The caret's message and its offset in it, so a re-render that moves
    /// every character keeps the caret, and the Message menu's target.
    private func caretAnchor() -> (id: String, offset: Int)? {
        let selection = transcript.selectedRange()
        guard selection.length == 0, let entry = messageRanges.first(where: { NSLocationInRange(selection.location, $0.0) }) else { return nil }
        return (entry.1.id, selection.location - entry.0.location)
    }

    private func rect(_ range: NSRange) -> NSRect {
        guard let layout = transcript.layoutManager, let container = transcript.textContainer else { return .zero }
        var rect = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
        rect.origin.y += transcript.textContainerInset.height; return rect
    }

    /// The message rectangle without its trailing separator lines, widened to
    /// the reading column, as the conversation highlights a message.
    private func highlightRect(for range: NSRange) -> NSRect {
        let text = transcript.string as NSString
        var trimmed = range
        while trimmed.length > 0, NSMaxRange(trimmed) <= text.length, text.character(at: NSMaxRange(trimmed) - 1) == 10 { trimmed.length -= 1 }
        var result = rect(trimmed)
        let inset = transcript.readingColumnInset
        result.origin.x = inset - 10
        result.size.width = max(0, transcript.bounds.width - inset * 2 + 20)
        return result.insetBy(dx: 0, dy: -5)
    }

    /// The messages whose text meets `band`, top to bottom, found by binary
    /// search: ranges run top to bottom.
    private func entries(intersecting band: NSRect) -> [(NSRange, RavenMessage)] {
        var low = 0, high = messageRanges.count
        while low < high {
            let middle = (low + high) / 2
            if rect(messageRanges[middle].0).maxY <= band.minY { low = middle + 1 } else { high = middle }
        }
        var found: [(NSRange, RavenMessage)] = []
        var index = low
        while index < messageRanges.count {
            let entry = messageRanges[index], frame = rect(entry.0)
            guard frame.minY < band.maxY else { break }
            if band.intersects(frame) { found.append(entry) }
            index += 1
        }
        return found
    }

    private func firstVisibleEntry() -> (NSRange, RavenMessage)? { entries(intersecting: scroll.contentView.bounds).first }

    private func messageRange(at point: NSPoint) -> (NSRange, RavenMessage)? {
        var low = 0, high = messageRanges.count
        while low < high {
            let middle = (low + high) / 2
            if highlightRect(for: messageRanges[middle].0).maxY <= point.y { low = middle + 1 } else { high = middle }
        }
        guard low < messageRanges.count else { return nil }
        let entry = messageRanges[low], frame = highlightRect(for: entry.0)
        return point.y >= frame.minY && point.y < frame.maxY ? entry : nil
    }

    private func seenVisible() {
        guard !detached, viewportKeeper?.isReplacingText != true else { return }
        following = scroll.contentView.bounds.maxY >= transcript.bounds.maxY - 20
        let inView = entries(intersecting: scroll.contentView.bounds)
        for entry in inView { session.sentLinkPreviews.loadImage(for: entry.1, session: session) }
        guard NSApp.isActive, let window = view.window, window.isKeyWindow else { return }
        for entry in inView { session.loadThumbnail(entry.1) }
        // The root belongs to the conversation; replies mark the thread.
        guard let seen = inView.last(where: { $0.1.channelID == rootMessage.id })?.1 else { return }
        if lastSeenCreation.map({ $0 < seen.creation }) ?? true {
            lastSeenCreation = seen.creation
            let session = self.session, threadID = rootMessage.id
            Task { await session.markSeen(channelID: threadID, timestamp: seen.creation) }
        }
        if following { session.markThreadRead(rootMessage.id) }
    }

    // MARK: Selection and hover

    /// The message under the pane's caret, which Message commands act on.
    var selectedMessage: RavenMessage? {
        let caret = transcript.selectedRange().location
        return messageRanges.first { NSLocationInRange(caret, $0.0) }?.1
    }

    private func updateMessageHighlight() {
        let selection = transcript.selectedRange()
        guard selection.length == 0, let entry = messageRanges.first(where: { NSLocationInRange(selection.location, $0.0) }) else {
            transcript.highlightRect = nil; transcript.caretMessageLocation = nil; return
        }
        transcript.highlightRect = highlightRect(for: entry.0)
        transcript.caretMessageLocation = entry.0.location
    }

    /// Moves the caret to `message`, so the commands that follow act on it.
    @discardableResult private func placeCaret(on message: RavenMessage) -> Bool {
        guard let range = messageRanges.first(where: { $0.1.id == message.id })?.0 else { return false }
        transcript.setSelectedRange(NSRange(location: range.location, length: 0))
        updateMessageHighlight()
        return true
    }

    private func updateHover(at point: NSPoint?) {
        // An open reaction row points at its message; keep the bar there.
        guard !quickReactions.isShown else { return }
        // The bar straddles its message's top edge; reaching for a button
        // must not move it away.
        if let point, !hoverBar.isHidden, hoverBar.superview === transcript, hoverBar.frame.contains(point) { return }
        guard let point, let entry = messageRange(at: point), !session.stopped, !detached else { hideHoverBar(); return }
        guard hoveredMessageID != entry.1.id || hoverBar.superview == nil || hoverBar.isHidden else { return }
        guard placeHoverBar(over: entry) else { hideHoverBar(); return }
        hoveredMessageID = entry.1.id
        session.quickReactionUsage.prefetch(for: session)
    }

    @discardableResult private func placeHoverBar(over entry: (NSRange, RavenMessage)) -> Bool {
        if hoverBar.stack.arrangedSubviews.isEmpty {
            hoverBar.reactButton = hoverBar.addButton(symbol: "face.smiling", label: "React…", target: self, action: #selector(hoverReact(_:)))
            hoverBar.replyButton = hoverBar.addButton(symbol: "arrowshape.turn.up.left", label: "Reply", target: self, action: #selector(hoverReply(_:)))
            hoverBar.addButton(symbol: "ellipsis", label: "More Actions", target: self, action: #selector(hoverMore(_:)))
        }
        // A System event keeps More Actions, whose menu copies it. The root
        // is answered by the thread itself, not by a quote of it.
        let event = entry.1.messageType == "System"
        hoverBar.reactButton?.isHidden = event
        hoverBar.replyButton?.isHidden = event || entry.1.channelID != rootMessage.id
        if hoverBar.superview !== transcript { hoverBar.translatesAutoresizingMaskIntoConstraints = true; transcript.addSubview(hoverBar) }
        let size = hoverBar.fittingSize
        let frame = highlightRect(for: entry.0)
        let visible = scroll.contentView.bounds
        guard frame.maxY >= visible.minY + size.height, frame.minY <= visible.maxY - size.height else { return false }
        hoverBar.frame = NSRect(x: frame.maxX - size.width - 4, y: max(frame.minY - size.height / 2, visible.minY + 2, transcript.bounds.minY), width: size.width, height: size.height)
        hoverBar.isHidden = false
        transcript.hoverMessageLocation = entry.0.location
        hoverBar.layoutSubtreeIfNeeded()
        view.window?.invalidateCursorRects(for: hoverBar)
        return true
    }

    private func hideHoverBar() {
        quickReactions.close()
        hoveredMessageID = nil
        hoverBar.isHidden = true
        transcript.hoverMessageLocation = nil
    }

    private func transcriptDidScroll() {
        transcript.hoveredCardLocation = nil
        guard quickReactions.isShown else { hideHoverBar(); return }
        repositionQuickReactions()
    }

    private func repositionQuickReactions() {
        guard quickReactions.isShown else { return }
        guard let id = quickReactions.messageID, let entry = messageRanges.first(where: { $0.1.id == id }),
              placeHoverBar(over: entry), let button = hoverBar.reactButton else { hideHoverBar(); return }
        hoveredMessageID = id
        quickReactions.reposition(to: button.convert(button.bounds, to: transcript))
    }

    private func followHoverBarAfterReflow() {
        guard !hoverBar.isHidden, hoverBar.superview != nil else { return }
        guard let id = hoveredMessageID, let entry = messageRanges.first(where: { $0.1.id == id }) else { hideHoverBar(); return }
        if !placeHoverBar(over: entry) { hideHoverBar() }
    }

    private func focusHoveredMessage() -> RavenMessage? {
        guard let id = hoveredMessageID, let message = messageRanges.first(where: { $0.1.id == id })?.1, placeCaret(on: message) else { return nil }
        return message
    }
    @objc private func hoverReact(_ sender: Any?) { guard let message = focusHoveredMessage() else { return }; showQuickReactions(for: message, focus: .none) }
    @objc private func hoverReply(_ sender: Any?) { guard focusHoveredMessage() != nil else { return }; reply(sender) }
    @objc private func hoverMore(_ sender: NSButton) {
        guard focusHoveredMessage() != nil, let menu = messageMenu() else { return }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY + 4), in: sender)
    }

    // MARK: Reactions

    private func showQuickReactions(for message: RavenMessage, focus: QuickReactionPopover.Focus) {
        guard let conversation, let entry = messageRanges.first(where: { $0.1.id == message.id }),
              conversation.reactionSends[message.id] == nil, conversation.emojiSelectionTask == nil, view.window?.attachedSheet == nil,
              offers(#selector(react(_:)), for: message) else { NSSound.beep(); return }
        quickReactions.close()
        if !placeHoverBar(over: entry) {
            // A message chosen from the keyboard can be out of view.
            transcript.scrollRangeToVisible(entry.0)
            guard placeHoverBar(over: entry) else { return }
        }
        guard let button = hoverBar.reactButton else { return }
        hoveredMessageID = message.id
        session.quickReactionUsage.prefetch(for: session)
        quickReactions.show(emoji: QuickReactions.slots(mostUsed: session.quickReactionUsage.mostUsed),
                            reacted: QuickReactions.reacted(by: session.account.user, in: message.raw["message_reactions"]),
                            messageID: message.id, relativeTo: button.convert(button.bounds, to: transcript), of: transcript, focus: focus)
    }

    /// One reaction toggled from the quick row or a chip. Undo is left to
    /// the conversation's own messages: it finds them in its transcript.
    private func toggleReaction(_ emoji: String, messageID: String) {
        guard let message = messageRanges.first(where: { $0.1.id == messageID })?.1 else { return }
        conversation?.toggleReaction(.unicode(emoji), on: message, undoable: false)
    }

    /// The reaction chip at `point`, when a click there can toggle it.
    private func chip(at point: NSPoint) -> (label: String, message: RavenMessage)? {
        guard let storage = transcript.textStorage, storage.length > 0, let layout = transcript.layoutManager, let container = transcript.textContainer else { return nil }
        let origin = transcript.textContainerOrigin
        let glyph = layout.glyphIndex(for: NSPoint(x: point.x - origin.x, y: point.y - origin.y), in: container)
        guard glyph < layout.numberOfGlyphs else { return nil }
        let index = layout.characterIndexForGlyph(at: glyph)
        guard index < storage.length else { return nil }
        var full = NSRange()
        guard storage.attribute(.nevermoreReactionChip, at: index, longestEffectiveRange: &full, in: NSRange(location: 0, length: storage.length)) is Bool,
              transcript.chipRects(for: full).contains(where: { $0.contains(point) }) else { return nil }
        let text = (storage.string as NSString).substring(with: full)
        guard let space = text.lastIndex(of: " ") else { return nil }
        let label = String(text[..<space])
        guard QuickReactions.isUnicodeReaction(label), let message = messageRanges.first(where: { NSLocationInRange(full.location, $0.0) })?.1,
              let conversation, conversation.canReact(in: message.channelID, session: session) else { return nil }
        return (label, message)
    }

    /// A press on a chip toggles the reader's reaction when it is released
    /// over the same chip; Escape or leaving the chip changes nothing.
    private func pressChip(_ event: NSEvent) -> Bool {
        let start = transcript.convert(event.locationInWindow, from: nil)
        guard let target = chip(at: start) else { return false }
        guard conversation?.emojiSelectionTask == nil else { NSSound.beep(); return true }
        var point = start
        tracking: while true {
            switch PressTracking.next() {
            case .cancelled: return true
            case .released: break tracking
            case .moved: if let window = transcript.window { point = transcript.convert(window.mouseLocationOutsideOfEventStream, from: nil) }
            }
        }
        if let window = transcript.window { point = transcript.convert(window.mouseLocationOutsideOfEventStream, from: nil) }
        guard let released = chip(at: point), released.label == target.label, released.message.id == target.message.id else { return true }
        conversation?.toggleReaction(.unicode(target.label), on: target.message, undoable: false)
        return true
    }

    // MARK: Links

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard textView === transcript, hasAccess else { return true }
        if let url = link as? URL, url.scheme == "nevermore-code" { if let command = codeCommands[url] { executeCode(command) }; return true }
        // A file opens in Quick Look: the File panel would take the pane's place.
        if let url = link as? URL, url.scheme == "nevermore-attachment", let id = url.pathComponents.last,
           let message = messageRanges.first(where: { $0.1.id == id })?.1 {
            placeCaret(on: message)
            conversation?.fetchAttachment(save: false, message: message)
            return true
        }
        if let url = link as? URL, url.scheme?.hasPrefix("nevermore-") == true { return true }
        guard let url = conversation?.webLink(from: link) else { return true }
        NSWorkspace.shared.open(url); return true
    }

    /// A click on a reply's quote goes to the reply it answers.
    private func showQuoted(_ id: String) {
        guard let range = messageRanges.first(where: { $0.1.id == id })?.0 else { NSSound.beep(); return }
        following = false
        transcript.scrollRangeToVisible(range)
        transcript.setSelectedRange(NSRange(location: range.location, length: 0))
        view.window?.makeFirstResponder(transcript)
        updateMessageHighlight()
    }

    /// Space: Quick Look for a file at the caret, otherwise a page down.
    private func readOn() {
        if let message = selectedMessage, message.raw["file"].string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
            conversation?.fetchAttachment(save: false, message: message); return
        }
        scroll.pageDown(nil)
    }

    private func executeCode(_ command: CodeCommand) {
        let reference = command.reference
        guard hasAccess, !session.deletedIDs.contains(reference.messageID),
              let message = messageRanges.first(where: { $0.1.id == reference.messageID && $0.1.channelID == reference.channelID })?.1,
              case .parsed(let document) = session.messageDocument(for: message),
              CodeBlocks.extract(from: document).contains(where: { $0.id == reference.block.id }) else { return }
        switch command.action {
        case .copy: NSPasteboard.general.clearContents(); NSPasteboard.general.setString(reference.block.text, forType: .string)
        case .toggle:
            if expandedCode.remove(reference.key) == nil { expandedCode.insert(reference.key) }
            render()
        case .open: conversation?.showCodeReader(reference)
        }
    }

    // MARK: Context menu

    private func messageMenu() -> NSMenu? {
        guard let message = selectedMessage else { return nil }
        let menu = NSMenu(title: "Message")
        func add(_ title: String, _ action: Selector) { menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self }
        // A right-click on a link offers the link first, as Mail does.
        if let conversation, let link = transcript.contextLink, messageRanges.first(where: { NSLocationInRange(link.index, $0.0) })?.1.id == message.id,
           let url = conversation.webLink(from: link.value) {
            for (title, action) in [("Open Link", #selector(ConversationWindow.openContextLink(_:))), (url.scheme?.lowercased() == "mailto" ? "Copy Email Address" : "Copy Link", #selector(ConversationWindow.copyContextLink(_:)))] {
                let item = menu.addItem(withTitle: title, action: action, keyEquivalent: ""); item.target = conversation; item.representedObject = url
            }
            menu.addItem(.separator())
        }
        if transcript.selectedRange().length > 0 { menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: ""); menu.addItem(.separator()) }
        if message.messageType == "System" {
            add("Copy Text", #selector(copyMessageText(_:)))
            add("Copy Message Link", #selector(copyMessageLink(_:)))
            menu.addItem(.separator())
            add("Copy Thread", #selector(copyTranscript(_:)))
            return menu
        }
        if message.channelID == rootMessage.id { add("Reply", #selector(reply(_:))) }
        add("React…", #selector(react(_:)))
        menu.addItem(.separator())
        add(ConversationWindow.saveTitle(saved: MessageMarks.isSaved(message, by: session.account.user)), #selector(saveForLater(_:)))
        if message.id == rootMessage.id { add(ConversationWindow.pinTitle(pinned: conversation?.isPinned(message)), #selector(pin(_:))) }
        add("Remind Me…", #selector(remind(_:)))
        add("Forward…", #selector(forward(_:)))
        add("Copy Text", #selector(copyMessageText(_:)))
        add("Copy Message Link", #selector(copyMessageLink(_:)))
        if message.raw["file"].string?.isEmpty == false {
            menu.addItem(.separator())
            add("Quick Look Attachment", #selector(quickLook(_:)))
            add("Save Attachment As…", #selector(saveAttachment(_:)))
        }
        if message.messageType == "Poll" { menu.addItem(.separator()); add("View / Vote in Poll…", #selector(vote(_:))) }
        if hasCode(message) { menu.addItem(.separator()); add("Open Code Reader…", #selector(openCodeReader(_:))) }
        if message.raw["link_doctype"].string?.isEmpty == false { add("Linked Document…", #selector(linkedDocument(_:))) }
        menu.addItem(.separator())
        add("Who Has Read This?", #selector(readers(_:)))
        if message.owner == session.account.user {
            menu.addItem(.separator())
            add("Edit Message…", #selector(editMessage(_:)))
            add("Delete Message…", #selector(deleteMessage(_:)))
        }
        menu.addItem(.separator())
        add("Copy Thread", #selector(copyTranscript(_:)))
        return menu
    }

    private func hasCode(_ message: RavenMessage) -> Bool {
        guard case .parsed(let document) = session.messageDocument(for: message) else { return false }
        return !CodeBlocks.extract(from: document).isEmpty
    }

    // MARK: Commands

    /// Whether `action` applies to `message` here. System events carry no
    /// message actions; the root is answered by the thread, not quoted.
    private func offers(_ action: Selector, for message: RavenMessage) -> Bool {
        guard hasAccess, !session.stopped, message.messageType != "System", let conversation else { return false }
        let writable = !session.readOnly && !conversation.isArchivedConversation
        switch action {
        case #selector(reply(_:)), #selector(openThread(_:)): return message.channelID == rootMessage.id && replyField.canQuote
        case #selector(editMessage(_:)), #selector(deleteMessage(_:)): return writable && message.owner == session.account.user
        case #selector(react(_:)): return conversation.canReact(in: message.channelID, session: session)
        default: return true
        }
    }

    /// Message commands the window performs, for the pane's message.
    private static let forwardedActions: Set<Selector> = [
        #selector(ConversationWindow.saveForLater(_:)), #selector(ConversationWindow.pin(_:)), #selector(ConversationWindow.remind(_:)),
        #selector(ConversationWindow.forward(_:)), #selector(ConversationWindow.copyMessageLink(_:)), #selector(ConversationWindow.readers(_:)),
        #selector(ConversationWindow.linkedDocument(_:)), #selector(ConversationWindow.vote(_:)), #selector(ConversationWindow.chooseReaction(_:)),
    ]
    /// Commands for the conversation's composer or player, which the thread
    /// has no counterpart for. They stay off while the pane has focus
    /// instead of acting on the conversation behind it.
    private static let declinedActions: Set<Selector> = [
        #selector(ConversationWindow.createPoll(_:)), #selector(ConversationWindow.sendGIF(_:)), #selector(ConversationWindow.schedule(_:)),
        #selector(ConversationWindow.editMarkdown(_:)), #selector(ConversationWindow.toggleSelectedYouTube(_:)), #selector(ConversationWindow.code(_:)),
    ]

    private func handOver(_ action: Selector, _ sender: Any?) {
        guard let conversation, let message = selectedMessage, offers(action, for: message) else { NSSound.beep(); return }
        conversation.forwarding(message) { _ = conversation.perform(action, with: sender) }
    }

    @objc func saveForLater(_ sender: Any?) { handOver(#selector(ConversationWindow.saveForLater(_:)), sender) }
    @objc func pin(_ sender: Any?) { handOver(#selector(ConversationWindow.pin(_:)), sender) }
    @objc func remind(_ sender: Any?) { handOver(#selector(ConversationWindow.remind(_:)), sender) }
    @objc func forward(_ sender: Any?) { handOver(#selector(ConversationWindow.forward(_:)), sender) }
    @objc func copyMessageLink(_ sender: Any?) { handOver(#selector(ConversationWindow.copyMessageLink(_:)), sender) }
    @objc func readers(_ sender: Any?) { handOver(#selector(ConversationWindow.readers(_:)), sender) }
    @objc func linkedDocument(_ sender: Any?) { handOver(#selector(ConversationWindow.linkedDocument(_:)), sender) }
    @objc func vote(_ sender: Any?) { handOver(#selector(ConversationWindow.vote(_:)), sender) }
    @objc func chooseReaction(_ sender: Any?) { handOver(#selector(ConversationWindow.chooseReaction(_:)), sender) }

    @objc func createPoll(_ sender: Any?) { NSSound.beep() }
    @objc func sendGIF(_ sender: Any?) { NSSound.beep() }
    @objc func schedule(_ sender: Any?) { NSSound.beep() }
    @objc func editMarkdown(_ sender: Any?) { NSSound.beep() }
    @objc func toggleSelectedYouTube(_ sender: Any?) { NSSound.beep() }
    @objc func code(_ sender: Any?) { NSSound.beep() }

    /// Reply quotes the reply in the thread's own field.
    @objc func reply(_ sender: Any?) {
        guard let message = selectedMessage, offers(#selector(reply(_:)), for: message) else { NSSound.beep(); return }
        replyField.quote(message)
    }
    /// Reply in Thread inside a thread answers in place, as a thread window does.
    @objc func openThread(_ sender: Any?) { reply(sender) }
    /// Open Thread in New Window: this thread, in a window of its own.
    @objc func openThreadWindow(_ sender: Any?) { openWindow() }
    @objc func react(_ sender: Any?) {
        guard let message = selectedMessage else { NSSound.beep(); return }
        showQuickReactions(for: message, focus: .first)
    }

    /// Edits in a sheet, so a reply being written keeps its field.
    @objc func editMessage(_ sender: Any?) {
        guard let message = selectedMessage, offers(#selector(editMessage(_:)), for: message), let window = view.window, let conversation else { NSSound.beep(); return }
        let session = self.session
        Task { [weak self] in
            do {
                guard let html = try await MessageEditorSheet.edit(html: message.html, title: "Edit Message", on: window), let self, !self.detached else { return }
                let original = (try? RichTextCodec.html(RichTextCodec.parse(message.html))) ?? message.html
                guard html != original else { return }
                try await session.requireWritableConversation(message.channelID)
                _ = try await session.mutateResource("Raven Message", name: message.id, values: ["text": .string(html)])
                try await session.load(channelID: message.channelID)
            } catch {
                guard let self, !self.detached, !(error is CancellationError) else { return }
                if case RichTextError.unsafeEdit = error {
                    conversation.app.showError(AppError.message("This message contains formatting Nevermore cannot safely edit. Open Raven in the browser to preserve it."))
                } else { conversation.app.showError(error) }
            }
        }
    }

    /// ↑ in an empty reply field edits the reader's newest reply.
    func editLastOwnReply() -> Bool {
        guard let message = messageRanges.last(where: { $0.1.owner == session.account.user && $0.1.messageType == "Text" && $0.1.channelID == rootMessage.id })?.1,
              offers(#selector(editMessage(_:)), for: message) else { return false }
        placeCaret(on: message); editMessage(nil)
        return true
    }

    @objc func deleteMessage(_ sender: Any?) {
        guard let message = selectedMessage, offers(#selector(deleteMessage(_:)), for: message), let conversation else { NSSound.beep(); return }
        let session = self.session
        conversation.action { [weak self] in
            guard await SheetPrompt.confirm("Delete this message?", message: "The server may delete its whole attachment batch. This cannot be undone.", confirm: "Delete", destructive: true, on: self?.view.window) else { return }
            _ = try await session.mutate("raven.api.raven_message.delete_messages", ["message_ids": .array([.string(message.id)])])
            try await session.load(channelID: message.channelID)
        }
    }

    @objc func copyMessageText(_ sender: Any?) {
        guard hasAccess, let message = selectedMessage else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(ConversationWindow.plainBody(of: message), forType: .string)
    }

    /// Edit ▸ Copy Transcript while the pane has focus: the thread.
    @objc func copyTranscript(_ sender: Any?) {
        guard hasAccess else { return }
        let text = ([root] + rows).map { "\(session.authorName($0)) · \(session.displayTimestamp($0.creation))\n\(ConversationWindow.plainBody(of: $0))" }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
    }

    @objc func quickLook(_ sender: Any?) {
        guard hasAccess, let message = selectedMessage else { return }
        conversation?.fetchAttachment(save: false, message: message)
    }
    @objc func saveAttachment(_ sender: Any?) {
        guard hasAccess, let message = selectedMessage else { return }
        conversation?.fetchAttachment(save: true, message: message, allowsFilePanel: false)
    }

    @objc func openCodeReader(_ sender: Any?) {
        guard let message = selectedMessage, case .parsed(let document) = session.messageDocument(for: message) else { return }
        let blocks = CodeBlocks.extract(from: document)
        guard !blocks.isEmpty, let conversation else { return }
        Task { [weak self] in
            let index = blocks.count == 1 ? 0 : await conversation.choose("Open Code Block", items: blocks.map { "Code \($0.index + 1) · \($0.language ?? "plain text") · \(CodePresentation.lineCount($0.lineCount))" }, confirm: "Open")
            guard let self, let index, blocks.indices.contains(index), !self.detached else { return }
            conversation.showCodeReader(CodeReference(messageID: message.id, channelID: message.channelID, block: blocks[index], parentChannelID: message.channelID == self.rootMessage.id ? self.rootMessage.channelID : nil))
        }
    }

    @objc func findInTranscript(_ sender: Any?) { performFind(.showFindInterface) }
    @objc func findNext(_ sender: Any?) { performFind(.nextMatch) }
    @objc func findPrevious(_ sender: Any?) { performFind(.previousMatch) }
    private func performFind(_ action: NSTextFinder.Action) {
        let item = NSMenuItem(); item.tag = action.rawValue
        transcript.performTextFinderAction(item)
    }

    @objc func nextMessage(_ sender: Any?) { moveCaret(forward: true) }
    @objc func previousMessage(_ sender: Any?) { moveCaret(forward: false) }
    private func moveCaret(forward: Bool) {
        let caret = transcript.selectedRange().location
        let target: Int?
        if let index = messageRanges.firstIndex(where: { NSLocationInRange(caret, $0.0) }) {
            target = forward ? index + 1 : index - 1
        } else {
            // On a divider or past the last reply: the next message below
            // the caret or the previous one above it, as in the conversation.
            target = forward ? messageRanges.firstIndex { $0.0.location > caret } : messageRanges.lastIndex { $0.0.location < caret }
        }
        guard let target, messageRanges.indices.contains(target) else { NSSound.beep(); return }
        let range = messageRanges[target].0
        view.window?.makeFirstResponder(transcript)
        transcript.setSelectedRange(NSRange(location: range.location, length: 0))
        transcript.scrollRangeToVisible(range)
        updateMessageHighlight()
    }

    @objc func jumpToLatest(_ sender: Any?) {
        following = true
        transcript.scrollToEndOfDocument(nil)
        seenVisible()
    }

    // The reply field's commands.
    @objc func attachFiles(_ sender: Any?) { replyField.attachFiles() }
    @objc func clearAttachments() { replyField.clearAttachments() }
    @objc func cancelPromisedFiles(_ sender: Any?) { replyField.cancelPromisedFiles() }
    @objc func insertLink(_ sender: Any?) { replyField.focus(); replyField.textView.formatLink(sender) }
    @objc func mention(_ sender: Any?) { replyField.startMention() }
    @objc func insertCustomEmoji(_ sender: Any?) { replyField.insertCustomEmoji() }

    override func cancelOperation(_ sender: Any?) { closeFromKeyboard() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let action = item.action else { return false }
        guard hasAccess, !detached else { return false }
        if Self.declinedActions.contains(action) { return false }
        if Self.forwardedActions.contains(action) {
            guard let conversation, let message = selectedMessage, offers(action, for: message) else { return false }
            return conversation.forwarding(message) { conversation.validateMenuItem(item) }
        }
        let message = selectedMessage
        switch action {
        case #selector(reply(_:)), #selector(openThread(_:)), #selector(editMessage(_:)), #selector(deleteMessage(_:)), #selector(react(_:)):
            return message.map { offers(action, for: $0) } ?? false
        case #selector(openThreadWindow(_:)): return true
        case #selector(copyMessageText(_:)): return message != nil
        case #selector(copyTranscript(_:)), #selector(findInTranscript(_:)), #selector(findNext(_:)), #selector(findPrevious(_:)): return true
        case #selector(quickLook(_:)), #selector(saveAttachment(_:)): return message?.raw["file"].string?.isEmpty == false
        case #selector(openCodeReader(_:)): return message.map(hasCode) ?? false
        case #selector(nextMessage(_:)), #selector(previousMessage(_:)): return !messageRanges.isEmpty
        case #selector(jumpToLatest(_:)): return !following
        case #selector(loadEarlier): return hasOlder && !loadingEarlier && !rows.isEmpty
        case #selector(attachFiles(_:)): return replyField.canAttach
        case #selector(clearAttachments): return replyField.canClearAttachments
        case #selector(cancelPromisedFiles(_:)): return replyField.isReceivingFiles
        case #selector(insertLink(_:)), #selector(mention(_:)): return replyField.canCompose
        case #selector(insertCustomEmoji(_:)): return replyField.canCompose && conversation?.emojiSelectionTask == nil
        default: return true
        }
    }
}

/// The pane's root view: files dropped anywhere on the thread go to its
/// reply field, not to the conversation's composer behind it.
@MainActor private final class ThreadPaneView: NSView {
    weak var owner: ThreadInspector?
    /// Classic draws the text background the conversation has.
    var drawsTextBackground = true { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL] + PromisedFileReceiver.draggedTypes)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard drawsTextBackground else { return }
        NSColor.textBackgroundColor.setFill(); dirtyRect.fill()
    }

    private func accepts(_ sender: any NSDraggingInfo) -> Bool { owner?.replyField.acceptsFiles(sender) ?? false }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { accepts(sender) ? .copy : [] }
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { accepts(sender) ? .copy : [] }
    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { accepts(sender) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard accepts(sender), let owner else { return false }
        return owner.replyField.textView.performDragOperation(sender)
    }
}
