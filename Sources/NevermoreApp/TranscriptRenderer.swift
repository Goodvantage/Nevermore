import AppKit
import RavenProtocol
import NevermoreCore

/// Messages as transcript text. The conversation pane and the thread pane
/// both render through this, so a message reads the same in either: sender
/// groups, day dividers, quiet System events, media, link previews,
/// reactions and thread pills.
@MainActor enum TranscriptRenderer {
    /// What the pane around the messages decides.
    struct Context {
        /// The conversation's parent, for code blocks inside a thread.
        var parentChannelID: String?
        /// Thread roots get their pill; rows inside a thread never do.
        var showsThreadPills = true
        /// The thread open beside the conversation; its pill is marked.
        var openThreadID: String?
        var firstUnreadID: String?
        var pinnedIDs: Set<String> = []
        var expandedCode: Set<String> = []
        /// False leaves out YouTube's inline play controls, for a pane with
        /// no player; the link preview card stays.
        var offersInlineYouTube = true
        /// The video playing inline, whose card gives way to the player.
        var playingYouTube: InlineYouTubePlayer.Source?
        /// Accepted sends not yet acknowledged, by their pending row's ID.
        var pendingSends: [String: SendOperation] = [:]
        /// A message shown above the others with a divider under it: a
        /// thread's root above its replies.
        var lead: Lead?
    }

    /// The message a run of messages answers, set apart from them.
    struct Lead {
        let message: RavenMessage
        /// Words on the divider between the lead and the rest ("3 replies").
        let divider: String
        /// Whether commands can act on it. A display-only lead keeps its
        /// range out of `Output.ranges`.
        let selectable: Bool
    }

    struct Output {
        var text = NSMutableAttributedString(string: "")
        /// Each server-known message's range, top to bottom. Pending sends
        /// are drawn but left out: commands act on messages the server knows.
        var ranges: [(NSRange, RavenMessage)] = []
        var commands: [URL: CodeCommand] = [:]
        var visibleCode = Set<String>()
        var youtubeLocation: Int?
        var inkPending: [InkController.Pending] = []
        var inkBodies: [String: NSRange] = [:]
        /// People whose photos the text shows: authors, and the people on
        /// thread pills.
        var authors = Set<String>()
    }

    static func render(_ rows: [RavenMessage], session: AccountSession, metrics: TranscriptMetrics, context: Context) -> Output {
        var result = Output()
        let output = result.text
        let size = metrics.size
        let lead = context.lead
        let messages = (lead.map { [$0.message] } ?? []) + rows
        // The divider under a lead goes after the event that opened the
        // thread ("… created this thread."), which belongs with the lead:
        // the count then introduces the replies it counts.
        let dividerIndex = lead.map { _ in 1 + rows.prefix(while: \.isThreadCreation).count }
        let firstUnread = context.firstUnreadID
        // Grouping is decided up front: each separator's height depends on
        // whether the next message continues the group.
        let calendar = session.displayCalendar
        let dates = messages.map { session.messageDate($0.creation) }
        var dayBreaks: [Bool] = [], continues: [Bool] = []
        var lastDate: Date?
        for (index, message) in messages.enumerated() {
            let dayBreak = TranscriptGrouping.startsNewDay(dates[index], after: lastDate, calendar: calendar)
            dayBreaks.append(dayBreak)
            // The lead stands alone: the first message after it, and after
            // the divider, starts a group.
            let previous = index > 0 && !(lead != nil && (index == 1 || index == dividerIndex)) ? TranscriptGrouping.Entry(messages[index - 1], date: dates[index - 1]) : nil
            continues.append(!dayBreak && message.id != firstUnread && TranscriptGrouping.continues(TranscriptGrouping.Entry(message, date: dates[index]), after: previous, calendar: calendar))
            if let date = dates[index] { lastDate = date }
        }
        for (index, message) in messages.enumerated() {
            if let lead, index == dividerIndex { output.append(TranscriptStyle.leadDivider(lead.divider, metrics: metrics)) }
            let isLead = lead != nil && index == 0
            if dayBreaks[index], let date = dates[index] { output.append(TranscriptStyle.dayDivider(session.dayLabel(for: date), metrics: metrics)) }
            if message.id == firstUnread { output.append(TranscriptStyle.unreadDivider(metrics: metrics)) }
            let start = output.length
            let time = session.displayTime(message.creation)
            if message.messageType == "System" {
                // Events read as one quiet line; markup adds nothing.
                let text: String
                if !message.html.isEmpty, case .parsed(let doc) = session.messageDocument(for: message) { text = RichTextCodec.plainText(doc) }
                else { text = message.raw["content"].string ?? "" }
                let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
                output.append(TranscriptStyle.systemEvent(String(line.prefix(4096)), time: time, fullTime: session.displayTimestamp(message.creation), metrics: metrics))
                // Consecutive events ("created", "added") stay together.
                let next = index + 1
                let nextIsEvent = !isLead && next < messages.count && next != dividerIndex && messages[next].messageType == "System" && !dayBreaks[next] && messages[next].id != firstUnread
                output.append(TranscriptStyle.separator(metrics: metrics, nextContinuesGroup: nextIsEvent))
                if !isLead || lead?.selectable == true { result.ranges.append((NSRange(location: start, length: output.length - start), message)) }
                continue
            }
            if !continues[index] {
                if !metrics.compact { result.authors.insert(message.authorID) }
                let avatar = metrics.compact ? nil : TranscriptAvatar(userID: message.authorID, name: session.authorName(message))
                output.append(TranscriptStyle.header(name: session.authorName(message), authorID: message.authorID, time: time, fullTime: session.displayTimestamp(message.creation), avatar: avatar, metrics: metrics))
            }
            let bodyStart = output.length
            if message.raw["is_reply"].bool {
                let target = message.raw["linked_message"].string
                let quoted = target.flatMap { id in messages.first { $0.id == id } }
                // An answered message outside the loaded window still
                // names its author; a click loads it.
                let author = quoted.map { (session.authorName($0), $0.authorID) }
                    ?? TranscriptStyle.repliedAuthorID(message.raw["replied_message_details"]).map { (session.userNames[$0] ?? $0, $0) }
                output.append(TranscriptStyle.replyQuote(author: author, preview: quoted.map(session.replyPreview) ?? "", target: target, metrics: metrics))
            }
            let inkStart = output.length
            let pendingSend = context.pendingSends[message.id]
            if !message.html.isEmpty, case .parsed(let doc) = session.messageDocument(for: message) { let presented = CodePresentation.render(doc, message: message, fontSize: size, expanded: context.expandedCode, parentChannelID: context.parentChannelID)
                output.append(InlineImagePresentation.embed(presented.text, session: session)); result.commands.merge(presented.commands) { _, new in new }; result.visibleCode.formUnion(presented.references.map(\.key))
                // A GIF message is read only by nature, so it needs no note.
                if !doc.canEdit, GIFMessage.source(in: doc) == nil { output.append(NSAttributedString(string: "\nNative formatting fallback · edit in Raven", attributes: [.font: TranscriptStyle.secondaryFont(metrics), .foregroundColor: NSColor.themeSecondaryText])) } }
            else if !message.html.isEmpty { output.append(NSAttributedString(string: "[Message cannot be safely rendered · open Raven for the full content]", attributes: [.font: ThemeFonts.readingBody(ofSize: size), .foregroundColor: NSColor.themeText])) }
            else if message.messageType == "Poll" { output.append(NSAttributedString(string: "Poll: \(message.raw["content"].string ?? "Choose View / Vote in Poll from Conversation.")", attributes: [.font: ThemeFonts.readingBody(ofSize: size), .foregroundColor: NSColor.themeText])) }
            else if message.messageType != "File" && message.messageType != "Image" { output.append(NSAttributedString(string: message.raw["content"].string.map { String($0.prefix(4096)) } ?? "[\(message.messageType) message — open in Raven for details]", attributes: [.font: ThemeFonts.readingBody(ofSize: size), .foregroundColor: NSColor.themeText])) }
            // Raven keeps edits visible: a small "(edited)" follows the text.
            if message.raw["is_edited"].bool, pendingSend == nil, output.length > inkStart {
                output.append(TranscriptStyle.editedMark(afterLineBreak: (output.string as NSString).character(at: output.length - 1) == 10, metrics: metrics))
            }
            if pendingSend == nil, let marks = TranscriptStyle.stateMarks(pinned: context.pinnedIDs.contains(message.id), saved: MessageMarks.isSaved(message, by: session.account.user), afterLineBreak: output.length == inkStart || (output.string as NSString).character(at: output.length - 1) == 10, metrics: metrics) {
                output.append(marks)
            }
            // One preview, for the message's first link, as Raven's web
            // client shows it; none when the sender hid it.
            if pendingSend == nil, !message.html.isEmpty, case .parsed(let document) = session.messageDocument(for: message),
               let raw = SentLinkPreviewPresentation.previewedLink(of: message, in: document) {
                session.sentLinkPreviews.request(raw, session: session)
                let video = context.offersInlineYouTube ? InlineYouTubePlayer.Source(messageID: message.id, raw: raw) : nil
                let expanded = video != nil && video == context.playingYouTube
                if !expanded, let preview = session.sentLinkPreviews.preview(for: raw) {
                    output.append(TranscriptMedia.linkCard(preview, image: session.sentLinkPreviews.image(for: raw), imageFailed: session.sentLinkPreviews.imageFailed(raw), metrics: metrics, afterText: output.length > bodyStart))
                }
                if let video {
                    output.append(TranscriptMedia.youtubeControls(video, expanded: expanded, metrics: metrics))
                    if expanded {
                        output.append(TranscriptMedia.youtubeSpace())
                        result.youtubeLocation = output.length - 1
                    }
                }
            }
            let attachmentLink = TranscriptStyle.attachmentLink(for: message.id)
            // Media takes a line of its own: below a caption, or at the
            // start of a message without one.
            func continuesLine() -> Bool { output.length > bodyStart && (output.string as NSString).character(at: output.length - 1) != 10 }
            if let filename = TranscriptMedia.filename(of: message) {
                if message.messageType == "Image" {
                    // The picture, or until it loads a box of its size;
                    // the file name is in its tooltip and copies.
                    let image = session.thumbnails[message.id]
                    // A GIF plays over its first frame while it is in view.
                    let animatedKey = AnimatedImageKey.message(message.id)
                    let animated = image != nil && (session.animatedSources[animatedKey] != nil || session.animatedImages.contains(animatedKey))
                    output.append(TranscriptMedia.picture(image, size: session.pictureBox(for: message), filename: filename, link: attachmentLink, animatedKey: animated ? animatedKey : nil, newLine: continuesLine(), afterText: output.length > bodyStart))
                } else {
                    let detail = AttachmentDetails.summary(filename: filename, byteCount: message.raw["file_size"].nonnegativeCount)
                    output.append(TranscriptMedia.fileCard(filename: filename, detail: detail, link: attachmentLink, metrics: metrics, newLine: continuesLine(), afterText: output.length > bodyStart))
                }
            }
            if let doctype = message.raw["link_doctype"].string, !doctype.isEmpty {
                let documentID = message.raw["link_document"].string ?? ""
                let title = documentID.isEmpty ? doctype : "\(doctype) · \(documentID)"
                output.append(NSAttributedString(
                    string: "\nLinked document: \(title)",
                    attributes: [.font: TranscriptStyle.secondaryFont(metrics), .foregroundColor: NSColor.themeSecondaryText]))
            }
            // Staged files show as the cards they will be, without a link:
            // there is nothing on the server to open yet.
            for attachment in pendingSend?.attachments ?? [] {
                let detail = AttachmentDetails.summary(filename: attachment.filename, byteCount: TranscriptMedia.stagedByteCount(attachment))
                output.append(TranscriptMedia.fileCard(filename: attachment.filename, detail: detail, link: nil, metrics: metrics, newLine: continuesLine(), afterText: output.length > bodyStart))
            }
            if metrics.bodyLineSpacing > 0, output.length > bodyStart { TranscriptStyle.addLineSpacing(metrics.bodyLineSpacing, to: output, in: NSRange(location: bodyStart, length: output.length - bodyStart)) }
            let inkBody = NSRange(location: inkStart, length: output.length - inkStart)
            result.inkBodies[message.id] = inkBody
            if let pendingSend {
                result.inkPending.append(.init(operation: pendingSend, body: inkBody))
                // Said in words too: color and the drop are not the only signals.
                if InkWetness(pendingSend.state) != .flowing { output.append(TranscriptStyle.pendingStatus(state: pendingSend.state.localizedLabel(), error: pendingSend.error, metrics: metrics)) }
            }
            let reactions = message.raw["message_reactions"].nested
            if let chips = ReactionChip.chips(reactions, currentUser: session.account.user) { output.append(TranscriptStyle.reactions(chips, metrics: metrics)) }
            else if reactions != .null && reactions != .object([:]) && reactions != .array([]) { output.append(NSAttributedString(string: "\nReactions: \(ConversationWindow.summary(of: reactions))", attributes: [.font: TranscriptStyle.secondaryFont(metrics), .foregroundColor: NSColor.themeSecondaryText])) }
            // The time attaches to the first body character; a
            // continued message with no body has nothing to mark.
            if continues[index], output.length > bodyStart { output.addAttribute(.nevermoreGutterTime, value: session.compactTime(message.creation), range: NSRange(location: bodyStart, length: 1)) }
            // A thread root says so, as in Raven's web client, after the
            // gutter time so a pill is never taken for a body. Inside a
            // thread there is no nested thread to open.
            if pendingSend == nil, context.showsThreadPills, session.startsThread(message), let link = TranscriptStyle.threadLink(for: message.id) {
                output.append(threadPill(for: message, link: link, session: session, isOpen: message.id == context.openThreadID, metrics: metrics, afterText: output.length > bodyStart, people: &result.authors))
            }
            output.append(TranscriptStyle.separator(metrics: metrics, nextContinuesGroup: !isLead && index + 1 < messages.count && continues[index + 1]))
            if pendingSend == nil, !isLead || lead?.selectable == true { result.ranges.append((NSRange(location: start, length: output.length - start), message)) }
        }
        // A lead with nothing after it still says so: "No replies yet".
        if let lead, dividerIndex == messages.count { output.append(TranscriptStyle.leadDivider(lead.divider, metrics: metrics)) }
        return result
    }

    /// A root's pill with what is known of its thread. Adds the people it
    /// shows to `shown`, so every render asks for their photos, as it does
    /// for authors: one that failed or was dropped is asked for again.
    private static func threadPill(for root: RavenMessage, link: URL, session: AccountSession, isOpen: Bool, metrics: TranscriptMetrics, afterText: Bool, people shown: inout Set<String>) -> NSAttributedString {
        let summary = session.threadSummaries.summary(for: root.id)
        let people = summary.map { Array($0.participants.prefix(TranscriptMedia.threadAvatarLimit)) } ?? []
        shown.formUnion(people)
        let avatars = people.compactMap { session.avatarImage(for: $0) }
        let names = people.map { session.userNames[$0] ?? $0 }
        return TranscriptMedia.threadPill(link: link, summary: summary, unread: session.unreadReplies(inThread: root.id), participantNames: names, avatars: avatars, isOpen: isOpen, metrics: metrics, afterText: afterText)
    }
}
