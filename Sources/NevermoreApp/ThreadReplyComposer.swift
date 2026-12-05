import AppKit
import RavenProtocol
import NevermoreCore

/// The thread pane's reply field: the conversation composer's editor in a
/// compact form, with the same formatting keys, mentions, file staging and
/// send rules. Its draft is the thread's draft, kept in the session's shared
/// text storage, so a thread window shows the same text and a send from
/// either clears both. Drafts are saved and sent through the same session
/// calls as the conversation composer's, so quitting waits for them too.
///
/// The field edits visually; a thread window that wrote the draft as
/// Markdown shows it as formatted text here.
@MainActor final class ThreadReplyComposer: NSObject, NSTextViewDelegate {
    static let placeholder = "Reply in thread"
    /// One line of text, as Messages' field starts.
    static let minimumHeight = (NSLayoutManager().defaultLineHeight(for: ComposerMetrics.font) + ComposerMetrics.textInset.height * 2).rounded(.up)
    static let maximumHeight: CGFloat = 160

    private weak var pane: ThreadInspector?
    private let session: AccountSession
    let threadID: String
    let view = NSView()
    let textView = ComposerView()
    let attachButton = NSButton(image: NSImage(systemSymbolName: "paperclip", accessibilityDescription: "Attach Files") ?? NSImage(), target: nil, action: nil)
    let sendButton = NSButton(image: NSImage(systemSymbolName: "arrow.up.circle.fill", accessibilityDescription: "Send Reply") ?? NSImage(), target: nil, action: nil)
    let mentionPopover = MentionPopover()
    private let glass = NSGlassEffectView()
    private let editorScroll = NSScrollView()
    private let contextRow = NSStackView()
    private let contextLabel = NSTextField(labelWithString: "")
    private let contextCancel = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "Cancel Reply") ?? NSImage(), target: nil, action: nil)
    private let attachmentsRow = NSStackView()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private var editorHeight: NSLayoutConstraint!
    private(set) var attachments: [StagedAttachment] = []
    private(set) var replyTo: String?
    /// The draft HTML the field last showed or saved.
    private var displayedHTML = ""
    private(set) var saveTask: Task<Void, Never>?
    private(set) var draftEncodingFailure: Error?
    private var draftErrorMessage: String?
    private var applyingDraft = false
    private var isAcceptingSend = false
    private var promisedReceives: [UUID: Task<Void, Never>] = [:]
    private var observers: [NSObjectProtocol] = []
    private var tornDown = false
    private var mentionPool: (key: [Int], pool: [MentionCandidate])?

    init(pane: ThreadInspector) {
        self.pane = pane; self.session = pane.session; self.threadID = pane.rootMessage.id
        super.init()
        build()
    }

    private func build() {
        textView.isRichText = true; textView.importsGraphics = false; textView.isAutomaticSpellingCorrectionEnabled = false; textView.isContinuousSpellCheckingEnabled = true
        textView.allowsUndo = true; textView.font = ComposerMetrics.font; textView.textColor = .labelColor; textView.drawsBackground = false
        textView.textContainerInset = ComposerMetrics.textInset; textView.isVerticallyResizable = true; textView.autoresizingMask = .width
        textView.textContainer?.widthTracksTextView = true; textView.delegate = self
        textView.setAccessibilityLabel("Reply in thread"); textView.placeholder = Self.placeholder
        textView.minSize = .zero; textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.registerForDraggedTypes([.fileURL] + PromisedFileReceiver.draggedTypes)
        textView.onSend = { [weak self] in self?.send() }
        textView.onFiles = { [weak self] urls in self?.stage(urls) }
        textView.onPromisedFiles = { [weak self] sources in self?.receivePromisedFiles(sources) }
        textView.onEscape = { [weak self] in self?.escape() }
        textView.onCompletionKey = { [weak self] event in self?.mentionPopover.handle(event) ?? false }
        textView.onEditLast = { [weak self] in self?.pane?.editLastOwnReply() ?? false }
        textView.onAttachmentRequest = { true }
        textView.onPasteError = { [weak self] message in self?.showStatus(message) }
        textView.onImage = { [weak self] data, ext in self?.stagePasted(data, ext: ext) }
        mentionPopover.onChoose = { [weak self] candidate, query in self?.insertMention(candidate, query: query) }
        mentionPopover.artwork = { [weak self] candidate in self?.pane?.conversation?.mentionArtwork(for: candidate) }
        editorScroll.documentView = textView; editorScroll.hasVerticalScroller = true; editorScroll.autohidesScrollers = true
        editorScroll.drawsBackground = false; editorScroll.borderType = .noBorder
        textView.frame = NSRect(x: 0, y: 0, width: editorScroll.contentSize.width, height: Self.minimumHeight)
        textView.postsFrameChangedNotifications = true

        for (button, size, tint) in [(attachButton, CGFloat(15), NSColor.secondaryLabelColor), (sendButton, CGFloat(22), NSColor.themeAccent)] {
            button.isBordered = false; button.symbolConfiguration = .init(pointSize: size, weight: .regular); button.contentTintColor = tint
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.heightAnchor.constraint(equalToConstant: Self.minimumHeight).isActive = true
        }
        attachButton.target = self; attachButton.action = #selector(attachPressed); attachButton.toolTip = "Attach files (⇧⌘A)"
        sendButton.target = self; sendButton.action = #selector(sendPressed); sendButton.toolTip = "Send (Return)"
        sendButton.setAccessibilityLabel("Send Reply")

        let contextIcon = NSImageView(image: NSImage(systemSymbolName: "arrowshape.turn.up.left", accessibilityDescription: nil) ?? NSImage())
        contextIcon.contentTintColor = .secondaryLabelColor
        contextLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize); contextLabel.textColor = .secondaryLabelColor
        contextLabel.lineBreakMode = .byTruncatingTail; contextLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        contextCancel.isBordered = false; contextCancel.contentTintColor = .tertiaryLabelColor; contextCancel.target = self; contextCancel.action = #selector(cancelQuote); contextCancel.toolTip = "Cancel (Esc)"
        contextRow.setViews([contextIcon, contextLabel], in: .leading); contextRow.setViews([contextCancel], in: .trailing)
        contextRow.spacing = 6; contextRow.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 0, right: 8); contextRow.isHidden = true
        attachmentsRow.orientation = .horizontal; attachmentsRow.spacing = 6; attachmentsRow.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 0, right: 10); attachmentsRow.isHidden = true
        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize); statusLabel.textColor = .secondaryLabelColor; statusLabel.isHidden = true
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let statusRow = NSStackView(views: [statusLabel]); statusRow.edgeInsets = NSEdgeInsets(top: 7, left: 12, bottom: 0, right: 12)

        let input = NSStackView(views: [attachButton, editorScroll, sendButton])
        input.orientation = .horizontal; input.alignment = .bottom; input.spacing = 2; input.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 6)
        let column = NSStackView(views: [statusRow, contextRow, attachmentsRow, input])
        column.orientation = .vertical; column.alignment = .leading; column.spacing = 2
        // A stack keeps its edge insets across its axis only at its hugging
        // priority, 250 by default; in the pane's stack that loses, and a
        // quote row would lose its top inset and overlap the glass edge.
        for row in [statusRow, contextRow, attachmentsRow, input] {
            row.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true
            row.setHuggingPriority(.defaultHigh, for: .vertical)
        }
        editorHeight = editorScroll.heightAnchor.constraint(equalToConstant: Self.minimumHeight); editorHeight.isActive = true
        glass.cornerRadius = 16; glass.contentView = column
        glass.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(glass)
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10), glass.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            glass.topAnchor.constraint(equalTo: view.topAnchor), glass.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        statusRow.isHidden = true
        statusLabelRow = statusRow
        attachButton.nextKeyView = textView; textView.nextKeyView = sendButton
    }
    private var statusLabelRow: NSStackView?

    func applyTheme() {
        glass.tintColor = ThemeManager.shared.current.palette.map { NSColor(theme: $0.composerTint, alpha: 0.22) }
        sendButton.contentTintColor = .themeAccent
    }

    // MARK: Lifecycle

    /// Shows the thread's shared draft and starts following it.
    func start() {
        if session.sharedTextStorage[threadID] == nil { session.sharedTextStorage[threadID] = NSTextStorage() }
        if session.draftUndoManagers[threadID] == nil { session.draftUndoManagers[threadID] = UndoManager() }
        textView.sharedUndoManager = session.draftUndoManagers[threadID]
        if let storage = session.sharedTextStorage[threadID] { textView.useTextStorage(storage) }
        observers.append(NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHeight() }
        })
        restoreDraft()
        updateContext()
        updateHeight()
    }

    /// The pane is closing. The draft stays with the session for the next
    /// pane or a thread window; this field lets go of the shared text.
    func tearDown() {
        guard !tornDown else { return }
        persistBeforeLeaving()
        tornDown = true
        mentionPopover.reset()
        for task in promisedReceives.values { task.cancel() }
        promisedReceives.removeAll()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        textView.sharedUndoManager = UndoManager()
        textView.useTextStorage(NSTextStorage())
        // A quote's label shows a reply's text; it goes with the draft.
        contextLabel.stringValue = ""
    }

    /// Commits text an input method is still composing, so it is saved.
    func persistBeforeLeaving() {
        guard !tornDown, textView.hasMarkedText() else { return }
        textView.unmarkText()
        persist()
    }

    /// Quitting: commit composition and stop receiving files.
    func prepareForQuit() {
        persistBeforeLeaving()
        cancelPromisedFiles()
    }

    func sessionChanged() { updateContext() }

    var isLive: Bool { !tornDown && pane?.isDetached == false }

    // MARK: State

    var canCompose: Bool { !tornDown && textView.isEditable }
    var canQuote: Bool { canCompose }
    var canAttach: Bool { canCompose && attachButton.isEnabled && pane?.view.window?.attachedSheet == nil }
    var canClearAttachments: Bool { canCompose && (!attachments.isEmpty || !promisedReceives.isEmpty) }
    var isReceivingFiles: Bool { session.pendingFileReceipts.values.contains(threadID) }

    func focus() {
        guard let window = pane?.view.window else { return }
        window.makeFirstResponder(textView)
    }

    func updateAvailability() {
        guard !tornDown, let pane else { return }
        let conversation = pane.conversation
        let busy = isAcceptingSend || session.acceptingChannels.contains(threadID) || session.preparingChannels.contains(threadID)
        textView.isEditable = !session.stopped && conversation?.app.isPreparingToQuit != true && !busy && pane.hasAccess
        // An archived conversation keeps its draft but takes no replies.
        let archived = conversation?.isArchivedConversation ?? false
        let blocked = archived || session.readOnly || !pane.hasAccess
        attachButton.isEnabled = textView.isEditable && !blocked
        sendButton.isEnabled = textView.isEditable && !blocked && !isReceivingFiles
        textView.placeholder = archived ? "This conversation is archived" : Self.placeholder
        if !textView.isEditable { mentionPopover.close() }
    }

    func updateContext() {
        guard !tornDown else { return }
        if let replyTo {
            contextLabel.stringValue = "Replying to \(pane?.summary(for: replyTo) ?? "a reply")"
            contextRow.isHidden = false
        } else {
            contextRow.isHidden = true
        }
        for chip in attachmentsRow.arrangedSubviews { attachmentsRow.removeArrangedSubview(chip); chip.removeFromSuperview() }
        for (index, attachment) in attachments.enumerated() {
            attachmentsRow.addArrangedSubview(AttachmentChip(filename: attachment.filename, removeTarget: self, removeAction: #selector(removeAttachment(_:)), tag: index))
        }
        if isReceivingFiles {
            let spinner = NSProgressIndicator(); spinner.style = .spinning; spinner.controlSize = .small; spinner.startAnimation(nil)
            let label = NSTextField(labelWithString: promisedReceives.isEmpty ? "Receiving files in another window…" : "Receiving files…")
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize); label.textColor = .secondaryLabelColor
            let receiving = NSStackView(views: [spinner, label]); receiving.spacing = 6
            if !promisedReceives.isEmpty {
                let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelReceiving)); cancel.controlSize = .small; cancel.bezelStyle = .push
                receiving.addArrangedSubview(cancel)
            }
            attachmentsRow.addArrangedSubview(receiving)
        }
        attachmentsRow.isHidden = attachmentsRow.arrangedSubviews.isEmpty
        updateAvailability()
    }

    private func showStatus(_ text: String?) {
        statusLabel.stringValue = text ?? ""
        statusLabelRow?.isHidden = text?.isEmpty ?? true
        statusLabel.isHidden = text?.isEmpty ?? true
    }

    private func updateHeight() {
        guard !tornDown, let layout = textView.layoutManager, let container = textView.textContainer else { return }
        layout.ensureLayout(for: container)
        let content = layout.usedRect(for: container).height + textView.textContainerInset.height * 2
        let target = min(max(content.rounded(.up), Self.minimumHeight), Self.maximumHeight)
        guard abs(editorHeight.constant - target) > 0.5 else { return }
        editorHeight.constant = target
    }

    // MARK: Draft

    func currentDraft() throws -> Draft {
        let document = try NativeRichText.document(from: textView.attributedString())
        return Draft(channelID: threadID, html: RichTextCodec.html(document), replyTo: replyTo, attachments: attachments, caret: textView.selectedRange().location)
    }

    func textDidChange(_ notification: Notification) {
        guard notification.object as? NSTextView === textView else { return }
        updateCompletions()
        persist()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard notification.object as? NSTextView === textView else { return }
        updateCompletions()
    }

    /// Saves the draft as the conversation composer does: the session's
    /// recoverable copy first, then the store, keyed by revision.
    func persist() {
        guard !applyingDraft, !tornDown else { return }
        updateHeight()
        let draft: Draft
        do {
            draft = try currentDraft()
            if let draftErrorMessage, statusLabel.stringValue == draftErrorMessage { showStatus(nil) }
            draftErrorMessage = nil
        } catch {
            // The text stays in the field; quitting waits until it is fixed.
            draftEncodingFailure = error; draftErrorMessage = error.localizedDescription; showStatus(error.localizedDescription)
            session.draftRevisions[threadID, default: 0] += 1
            session.invalidDraftChannels.insert(threadID)
            session.recoverableDrafts[threadID] = Draft(channelID: threadID, replyTo: replyTo, attachments: attachments, caret: textView.selectedRange().location)
            return
        }
        draftEncodingFailure = nil
        session.composerModes[threadID] = .visual
        session.draftRevisions[threadID, default: 0] += 1
        let revision = session.draftRevisions[threadID, default: 0]
        session.unpersistedDraftRevisions[threadID] = revision
        session.recoverableDrafts[threadID] = draft
        session.invalidDraftChannels.remove(threadID)
        displayedHTML = draft.html
        // A thread window showing this draft follows, as peer windows do.
        if let app = pane?.conversation?.app {
            for peer in app.windows where peer.session === session && peer.channel?.id == threadID && peer.editing == nil && !peer.activeComposer.hasMarkedText() {
                peer.inlineComposer.load(draft.editorState)
            }
        }
        let session = self.session
        saveTask = Task { [weak self] in
            do { try await session.save(draft, revision: revision) }
            catch { if let self, !self.tornDown { self.showStatus("Draft not saved: \(error.localizedDescription)") } }
        }
    }

    /// Shows the saved draft, unless the field already shows it or the
    /// draft changed again meanwhile.
    func restoreDraft() {
        guard !tornDown else { return }
        let session = self.session, threadID = self.threadID
        let revision = session.draftRevisions[threadID, default: 0]
        Task { [weak self] in
            do {
                let draft: Draft?
                if let pending = session.recoverableDrafts[threadID] { draft = pending } else { draft = try await session.store.draft(channelID: threadID) }
                guard let self, !self.tornDown, session.draftRevisions[threadID, default: 0] == revision else { return }
                // The input method owns marked text until it commits.
                guard !self.textView.hasMarkedText() else { return }
                let html = draft?.html ?? ""
                if !session.invalidDraftChannels.contains(threadID), self.displayedHTML != html {
                    let liveHTML = try? RichTextCodec.html(NativeRichText.document(from: self.textView.attributedString()))
                    if liveHTML != html {
                        self.applyingDraft = true
                        defer { self.applyingDraft = false }
                        let value = try RichTextCodec.parse(html)
                        self.textView.textStorage?.setAttributedString(NativeRichText.attributedString(document: value, revealSpoilers: true))
                        self.textView.setSelectedRange(NSRange(location: min(draft?.caret ?? 0, self.textView.string.utf16.count), length: 0))
                    }
                    if self.textView.string.isEmpty { self.textView.typingAttributes = NativeRichText.plainTypingAttributes }
                    self.displayedHTML = html
                }
                self.draftEncodingFailure = session.invalidDraftChannels.contains(threadID) ? RichTextError.unsafeEdit : nil
                if self.draftEncodingFailure != nil { self.showStatus("This draft needs attention before it can be saved. Its original text is still here.") }
                self.attachments = draft?.attachments ?? []; self.replyTo = draft?.replyTo
                self.updateContext(); self.updateHeight()
            } catch {
                if error is CancellationError || Task.isCancelled { return }
                self?.showStatus(error.localizedDescription)
            }
        }
    }

    // MARK: Composing

    /// A key typed while reading the thread starts its reply.
    func typeToCompose(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .function])
        guard modifiers.isEmpty, canCompose, let characters = event.characters, let scalar = characters.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar), scalar.value < 0xF700 || scalar.value > 0xF8FF, characters != " " else { return false }
        focus()
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        textView.keyDown(with: event)
        return true
    }

    /// Quotes `message` in the reply, as Reply does in the conversation.
    func quote(_ message: RavenMessage) {
        guard canQuote else { NSSound.beep(); return }
        replyTo = message.id
        updateContext(); focus(); persist()
    }

    @objc func cancelQuote() {
        guard canCompose, replyTo != nil else { return }
        replyTo = nil
        updateContext(); persist()
    }

    /// Escape drops a quote first, then leaves the thread.
    private func escape() {
        if replyTo != nil { cancelQuote(); return }
        pane?.closeFromKeyboard()
    }

    /// Format ▸ Mention Person: an @ at the caret opens the suggestions.
    func startMention() {
        guard canCompose, !textView.hasMarkedText() else { return }
        focus()
        textView.insertText("@", replacementRange: textView.selectedRange())
    }

    private func updateCompletions() {
        guard !tornDown, textView.isEditable, !applyingDraft, !session.stopped else { mentionPopover.close(); return }
        // The pool covers every user and channel, so it is built only when
        // a trigger is at the caret, and kept while nothing it reads changed.
        guard MentionCompletion.query(in: textView.string, selection: textView.selectedRange(), hasMarkedText: textView.hasMarkedText()) != nil else { mentionPopover.close(); return }
        let key = [session.directoryVersion, session.channelsVersion, session.generation, session.revokedChannels.count]
        if let mentionPool, mentionPool.key == key { mentionPopover.update(textView: textView, pool: mentionPool.pool); return }
        let people = session.userNames.map { MentionCandidate(kind: .person, serverID: $0.key, title: $0.value, detail: $0.key) }
        let channels = session.channels.filter { !$0.isDM && !session.revokedChannels.contains($0.id) }.map { MentionCandidate(kind: .channel, serverID: $0.id, title: $0.title, detail: $0.workspace) }
        mentionPool = (key, people + channels)
        mentionPopover.update(textView: textView, pool: people + channels)
    }

    private func insertMention(_ candidate: MentionCandidate, query: MentionQuery) {
        guard canCompose, !textView.hasMarkedText(), !session.stopped, NSMaxRange(query.range) <= textView.string.utf16.count,
              MentionCompletion.query(in: textView.string, selection: textView.selectedRange()) == query else { return }
        let typing = textView.typingAttributes.filter { !$0.key.rawValue.hasPrefix("Nevermore.") || ["Nevermore.BlockKind", "Nevermore.ListType", "Nevermore.ListNumber", "Nevermore.MarkerLength", "Nevermore.Paragraph"].contains($0.key.rawValue) }
        let document = RichDocument(nodes: [candidate.node, .text(" ")])
        textView.breakUndoCoalescing()
        let undo = textView.undoManager
        undo?.beginUndoGrouping()
        textView.insertText(NativeRichText.attributedString(document: document), replacementRange: query.range)
        undo?.setActionName(candidate.kind == .person ? "Mention Person" : "Mention Channel")
        undo?.endUndoGrouping()
        textView.breakUndoCoalescing()
        textView.typingAttributes = typing; mentionPopover.close(); focus()
    }

    /// Format ▸ Insert Custom Emoji while the reply field is in use.
    func insertCustomEmoji() {
        guard let conversation = pane?.conversation, let window = pane?.view.window, canCompose, !textView.hasMarkedText(),
              NativeRichText.canAuthorSpoiler(textView.typingAttributes), conversation.emojiSelectionTask == nil else { return }
        let session = self.session
        conversation.emojiSelectionTask = Task { [weak self, weak conversation] in
            defer { conversation?.emojiSelectionTask = nil }
            do {
                let result = try await EmojiPickerSheet.pick(on: window, session: session, purpose: .compose, active: { [weak self] in self?.canCompose == true })
                guard case .custom(let emoji) = result, let self, self.canCompose, !self.textView.hasMarkedText() else { return }
                let typing = EmojiInsertion.context(self.textView.typingAttributes)
                self.textView.insertText(try EmojiInsertion.value(emoji, context: typing), replacementRange: self.textView.selectedRange())
                self.textView.typingAttributes = typing
                self.textView.undoManager?.setActionName("Insert Custom Emoji")
                self.focus()
            } catch {
                if let self, self.isLive { conversation?.app.showError(error) }
            }
        }
    }

    // MARK: Sending

    @objc private func sendPressed() { send() }

    /// Sends the reply through the outbox, as the conversation composer
    /// sends: quiet hours are asked about, and the saved draft must match.
    func send() {
        guard isLive, let pane, let conversation = pane.conversation else { return }
        let session = self.session, threadID = self.threadID
        guard !textView.hasMarkedText(), !isAcceptingSend, !session.readOnly, !conversation.isArchivedConversation, pane.hasAccess else { return }
        guard !session.preparingChannels.contains(threadID), !session.acceptingChannels.contains(threadID) else { return }
        guard !isReceivingFiles else { showStatus("Files are still being received. Wait, or choose File ▸ Cancel Receiving Files."); return }
        guard !conversation.app.draftEditors(session: session, channelID: threadID).contains(where: { $0.composer.hasMarkedText() }) else {
            showStatus("Finish text composition in the other window before sending."); return
        }
        // A shortcut the last key completed is formatted first, then plain
        // web addresses become links, so the reply is what the field shows.
        textView.flushPendingShortcut()
        textView.linkAllAddresses()
        do {
            let draft = try currentDraft()
            guard try ConversationWindow.hasText(draft) || !attachments.isEmpty else { return }
            var sendSilently = false
            switch OutgoingPolicy.decision(now: Date(), workingHours: session.workingHours, timezone: session.account.timezone, preference: session.userPreferences?.supportedQuietHoursNudge ?? .noNudge) {
            case .normal: break
            case .silent: sendSilently = true
            case .ask:
                let alert = NSAlert(); alert.messageText = "Outside site working hours"
                alert.informativeText = "Send without notifying your teammates? The site timezone is \(session.account.timezone)."
                alert.addButton(withTitle: "Send Silently"); alert.addButton(withTitle: "Send Normally"); alert.addButton(withTitle: "Cancel")
                let choice = alert.runModal()
                guard choice != .alertThirdButtonReturn, isLive, pane.hasAccess else { return }
                sendSilently = choice == .alertFirstButtonReturn
            }
            showStatus(nil)
            let pendingSaves = ([saveTask] + conversation.app.draftEditors(session: session, channelID: threadID).map(\.saveTask)).compactMap { $0 }
            session.preparingChannels.insert(threadID)
            isAcceptingSend = true; mentionPopover.close(); session.notify(); updateAvailability()
            let silent = sendSilently
            Task { [weak self] in
                // Acceptance belongs to the account and draft captured here,
                // even when the pane closes before this runs.
                defer { session.preparingChannels.remove(threadID); self?.isAcceptingSend = false; session.notify(); self?.updateContext() }
                do {
                    for pending in pendingSaves { await pending.value }
                    guard !session.stopped, !session.readOnly,
                          !ChannelPolicy.isArchived(channelID: threadID, channels: session.channels, threadParents: session.threadParents),
                          !ChannelPolicy.isRevoked(channelID: threadID, revoked: session.revokedChannels, threadParents: session.threadParents) else {
                        throw AppError.message("Conversation access changed before sending. Your draft is preserved.")
                    }
                    _ = try await session.send(draft, sendSilently: silent)
                    self?.sendWasAccepted()
                } catch {
                    if let self, self.isLive { self.pane?.conversation?.app.showError(error) }
                    else if !session.stopped { session.fail(error) }
                }
            }
        } catch { showStatus(error.localizedDescription) }
    }

    /// The draft became a queued reply at the newest end of the thread.
    private func sendWasAccepted() {
        guard isLive else { return }
        textView.undoManager?.removeAllActions()
        displayedHTML = ""
        restoreDraft()
        pane?.followLatest()
    }

    // MARK: Files

    @objc private func attachPressed() { attachFiles() }

    /// A sheet on the window, as the conversation's Attach Files is.
    func attachFiles() {
        guard canAttach, let window = pane?.view.window else { return }
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.prompt = "Attach"; panel.message = "Attach files to this thread"
        panel.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .OK, let self, self.canCompose else { return }
                self.stage(panel.urls)
            }
        }
    }

    func acceptsFiles(_ sender: any NSDraggingInfo) -> Bool {
        guard canAttach, sender.draggingSourceOperationMask.contains(.copy) else { return false }
        let pasteboard = sender.draggingPasteboard
        return PromisedFileReceiver.containsPromises(pasteboard) || pasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    private func stagePasted(_ data: Data, ext: String) {
        guard canCompose else { return }
        do {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("NevermorePaste-\(UUID().uuidString).\(ext)")
            // Registered before the paste returns, so a quick Send waits for it.
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen]); stage([url])
        } catch { pane?.conversation?.app.showError(error) }
    }

    /// Copies files into the account's private staging area for the reply.
    func stage(_ urls: [URL]) {
        guard canCompose, !session.stopped else { return }
        let session = self.session, threadID = self.threadID, ticket = UUID()
        session.pendingFileReceipts[ticket] = threadID
        promisedReceives[ticket] = Task { [weak self] in
            var staged: [StagedAttachment] = []
            defer {
                for url in urls where url.deletingLastPathComponent() == FileManager.default.temporaryDirectory && url.lastPathComponent.hasPrefix("NevermorePaste-") { try? FileManager.default.removeItem(at: url) }
                session.pendingFileReceipts.removeValue(forKey: ticket); self?.promisedReceives.removeValue(forKey: ticket); session.notify()
                self?.updateContext()
            }
            do {
                for url in urls {
                    try Task.checkCancellation()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    staged.append(try await session.store.stage(file: url))
                }
                try Task.checkCancellation()
                guard let self, self.isLive, !session.channelIsRevoked(threadID) else { throw CancellationError() }
                self.attachments.append(contentsOf: staged); self.updateContext(); self.persist()
            } catch {
                await Task { try? await session.store.pruneStaging(discarding: Set(staged.map(\.id))) }.value
                if let self, self.isLive, !(error is CancellationError) { self.pane?.conversation?.app.showError(error) }
            }
        }
        session.notify(); updateContext()
    }

    /// Files promised by another app (Mail, Photos) dropped on the thread.
    func receivePromisedFiles(_ sources: [any PromisedFileSource]) {
        guard canCompose, !session.stopped else { return }
        let session = self.session, threadID = self.threadID, ticket = UUID()
        session.pendingFileReceipts[ticket] = threadID
        promisedReceives[ticket] = Task { [weak self] in
            var batch: PromisedFileBatch?
            var staged: [StagedAttachment] = []
            var outcome: String?
            defer {
                batch?.cleanup()
                self?.promisedReceives.removeValue(forKey: ticket)
                session.pendingFileReceipts.removeValue(forKey: ticket); session.notify()
                if let self, self.isLive { self.updateContext(); if let outcome { self.showStatus(outcome) } }
            }
            do {
                let received = try await PromisedFileReceiver.receive(sources: sources); batch = received
                try Task.checkCancellation()
                guard self?.isLive == true else { throw CancellationError() }
                for file in received.files {
                    staged.append(try await session.store.stage(file: file.url))
                    try Task.checkCancellation()
                }
                guard let self, self.isLive, !session.channelIsRevoked(threadID) else { throw CancellationError() }
                self.attachments.append(contentsOf: staged)
                if received.timedOut || !received.failures.isEmpty || received.droppedFailures > 0 {
                    outcome = "\(staged.count) files attached. \(received.timedOut ? "The file provider did not finish in time." : "Some files could not be received.")"
                }
                self.updateContext(); self.persist()
            } catch {
                await Task { try? await session.store.pruneStaging(discarding: Set(staged.map(\.id))) }.value
                if self?.isLive == true, !(error is CancellationError) { outcome = "Files could not be attached: \(error.localizedDescription)" }
            }
        }
        session.notify(); updateContext()
    }

    @objc private func cancelReceiving() { cancelPromisedFiles() }

    func cancelPromisedFiles() {
        for task in promisedReceives.values { task.cancel() }
        promisedReceives.removeAll(); updateContext()
    }

    func clearAttachments() {
        guard canCompose else { return }
        cancelPromisedFiles()
        let ids = Set(attachments.map(\.id))
        attachments = []; updateContext(); persist()
        let session = self.session, save = saveTask
        Task { await save?.value; try? await session.store.pruneStaging(discarding: ids) }
    }

    @objc private func removeAttachment(_ sender: NSButton) {
        guard canCompose, attachments.indices.contains(sender.tag) else { return }
        let removed = attachments.remove(at: sender.tag)
        updateContext(); persist()
        let session = self.session, save = saveTask
        Task { await save?.value; try? await session.store.pruneStaging(discarding: [removed.id]) }
    }
}

extension AppDelegate {
    /// A text view that edits a conversation's shared draft, and the save
    /// it has in flight.
    typealias DraftEditor = (composer: NSTextView, saveTask: Task<Void, Never>?)

    /// Every editor of `channelID`'s shared draft: the windows that show the
    /// conversation, and the thread panes that show it as their thread. A
    /// send waits for all their saves and refuses while any is composing.
    func draftEditors(session: AccountSession, channelID: String) -> [DraftEditor] {
        windows.filter { $0.session === session }.flatMap { window -> [DraftEditor] in
            var editors: [DraftEditor] = []
            if window.channel?.id == channelID { editors.append((window.activeComposer, window.saveTask)) }
            if let pane = window.threadInspector, !pane.isDetached, pane.rootMessage.id == channelID { editors.append((pane.replyField.textView, pane.replyField.saveTask)) }
            return editors
        }
    }
}
