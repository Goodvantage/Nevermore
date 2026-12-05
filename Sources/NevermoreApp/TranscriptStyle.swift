import AppKit
import UniformTypeIdentifiers
import RavenProtocol
import NevermoreCore

extension NSAttributedString.Key {
    // The "Nevermore." prefix keeps these out of copied text.
    /// A `TranscriptAvatar`, on the first character of a sender header.
    static let nevermoreAvatar = NSAttributedString.Key("Nevermore.Avatar")
    /// Marks a day divider label; the transcript draws its rule and pill.
    static let nevermoreDayDivider = NSAttributedString.Key("Nevermore.DayDivider")
    /// Marks the divider under a thread's root ("3 replies"), drawn as a
    /// label on a rule and never taken for a day by the floating day pill.
    static let nevermoreLeadDivider = NSAttributedString.Key("Nevermore.LeadDivider")
    /// One reaction; the value is true when it includes the reader's.
    static let nevermoreReactionChip = NSAttributedString.Key("Nevermore.ReactionChip")
    /// Short time of a message shown without a header, drawn in the avatar
    /// column while the message is hovered or selected.
    static let nevermoreGutterTime = NSAttributedString.Key("Nevermore.GutterTime")
    /// Replaces the run's text in copies, so a header showing "12:23"
    /// copies with its date.
    static let nevermoreCopyText = NSAttributedString.Key("Nevermore.CopyText")
    /// On a picture: its file name, which a copy carries in its place.
    /// Printouts keep the picture.
    static let nevermorePictureName = NSAttributedString.Key("Nevermore.PictureName")
    /// A reply quote; the value is the color of the bar drawn beside it.
    static let nevermoreQuoteBar = NSAttributedString.Key("Nevermore.QuoteBar")
    static let nevermoreBodyQuote = NSAttributedString.Key("Nevermore.BodyQuote")
    /// On a reply quote: the ID of the message it answers. A click on the
    /// quote goes there.
    static let nevermoreReplyTarget = NSAttributedString.Key("Nevermore.ReplyTarget")
}

/// Who sent a group of messages, drawn in the column left of the text.
final class TranscriptAvatar: NSObject {
    let userID: String
    let initials: String
    let color: NSColor

    private static let palette: [NSColor] = [.systemBlue, .systemPurple, .systemPink, .systemOrange, .systemTeal, .systemGreen, .systemIndigo, .systemRed, .systemBrown]

    init(userID: String, name: String) {
        self.userID = userID
        initials = AvatarMonogram.initials(for: name)
        color = Self.color(for: userID)
    }

    /// The author's color for monograms and reply bars: under a palette
    /// theme the color their name has, so avatar, name and bar agree.
    static func color(for userID: String) -> NSColor {
        if let theme = ActiveThemePalette.current { return NSColor(theme: theme.nameColor(for: userID)) }
        return palette[AvatarMonogram.paletteIndex(for: userID, count: palette.count)]
    }
}

/// Sizes derived from the reading text size, so ⌘+ scales the layout.
struct TranscriptMetrics: Equatable {
    let size: CGFloat
    let compact: Bool

    /// Compact mode drops avatars but keeps a narrow column for a continued
    /// message's time. The time shrinks to fit this column, so it stays
    /// narrower than the avatar column at every reading size.
    var avatarDiameter: CGFloat { compact ? 0 : (size * 2.3).rounded() }
    var gutter: CGFloat { compact ? max(34, (size * 1.5).rounded()) : avatarDiameter + 12 }
    /// Blank space after a message whose sender continues, and after the
    /// last message of a group.
    var continuationGap: CGFloat { compact ? 0 : max(3, (size * 0.3).rounded()) }
    var groupGap: CGFloat { compact ? 0 : (size * 1.15).rounded() }
    /// Compact rows have no blank separator line, so headers carry the gap.
    var compactHeaderSpacing: CGFloat { compact ? 4 : 0 }
    var detailSize: CGFloat { max(10, size - 3) }
    /// Extra leading in message bodies; 14 pt text gets 17 pt lines plus 3.
    var bodyLineSpacing: CGFloat { (size * 0.2).rounded() }
    var chipFont: NSFont { .systemFont(ofSize: max(11, size - 1)) }
    var chipPadding: CGFloat { (size * 0.5).rounded() }
    var chipVerticalPadding: CGFloat { (size * 0.25).rounded() }
}

/// Typographic hierarchy for the transcript, after Slack: an avatar and
/// prominent sender once per group, quiet times, day dividers, and system
/// events set apart from conversation. Separators keep the characters
/// earlier builds used (one or two newlines, by the compact setting), so
/// ranges, copying and accessibility are unchanged.
@MainActor enum TranscriptStyle {
    /// Centered paragraphs (dividers, system events). The text container
    /// starts right of the avatar column; the negative tail indent moves the
    /// center back to the middle of the pane.
    static func centered(_ metrics: TranscriptMetrics, before: CGFloat, after: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle(); style.alignment = .center
        style.tailIndent = -metrics.gutter; style.paragraphSpacingBefore = before; style.paragraphSpacing = after
        return style
    }
    /// The message a reply answers, as a quote with a bar in its author's
    /// color. Copies as "↪ Name: text", as earlier builds showed it. With a
    /// target, a click on the quote shows the answered message.
    static func replyQuote(author: (name: String, id: String)?, preview: String, target: String? = nil, metrics: TranscriptMetrics) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 11; style.headIndent = 11; style.paragraphSpacing = 3; style.paragraphSpacingBefore = 2
        let font = NSFont.systemFont(ofSize: max(11, metrics.size - 1))
        let bar = author.map { TranscriptAvatar.color(for: $0.id) } ?? NSColor.themeTertiaryText
        let output = NSMutableAttributedString()
        if let author {
            output.append(NSAttributedString(string: author.name, attributes: [.font: NSFont.systemFont(ofSize: font.pointSize, weight: .semibold), .foregroundColor: NSColor.themeSecondaryText, .nevermoreCopyText: "↪ \(author.name)\(preview.isEmpty ? "" : ":")"]))
            if !preview.isEmpty { output.append(NSAttributedString(string: "  " + preview, attributes: [.font: font, .foregroundColor: NSColor.themeSecondaryText])) }
        } else {
            output.append(NSAttributedString(string: "Reply to an earlier message", attributes: [.font: font, .foregroundColor: NSColor.themeTertiaryText, .nevermoreCopyText: "↪ a message"]))
        }
        output.append(NSAttributedString(string: "\n", attributes: [.font: font]))
        output.addAttributes([.paragraphStyle: style, .nevermoreQuoteBar: bar], range: NSRange(location: 0, length: output.length))
        if let target, !target.isEmpty { output.addAttribute(.nevermoreReplyTarget, value: target, range: NSRange(location: 0, length: max(0, output.length - 1))) }
        return output
    }

    /// Who wrote the message a reply answers, from the copy Raven keeps on
    /// the reply (`replied_message_details`, JSON in a string field), for
    /// when that message is not loaded. Its `content` is the plain text of
    /// the original including any spoiler, so only the author is used.
    static func repliedAuthorID(_ details: JSONValue) -> String? {
        guard let owner = details.nested["owner"].string?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty else { return nil }
        return owner
    }

    static func header(name: String, authorID: String, time: String, fullTime: String, avatar: TranscriptAvatar?, metrics: TranscriptMetrics) -> NSAttributedString {
        let style = NSMutableParagraphStyle(); style.paragraphSpacing = 1; style.paragraphSpacingBefore = metrics.compactHeaderSpacing
        var nameAttributes = ThemeFonts.senderNameAttributes(for: authorID)
        nameAttributes[.font] = ThemeFonts.senderName(ofSize: max(12, metrics.size)); nameAttributes[.paragraphStyle] = style
        let output = NSMutableAttributedString(string: name, attributes: nameAttributes)
        if let avatar, output.length > 0 { output.addAttribute(.nevermoreAvatar, value: avatar, range: NSRange(location: 0, length: 1)) }
        output.append(NSAttributedString(string: "  ", attributes: [.font: NSFont.systemFont(ofSize: metrics.detailSize), .paragraphStyle: style]))
        output.append(NSAttributedString(string: time, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: metrics.detailSize, weight: .regular), .foregroundColor: NSColor.themeSecondaryText, .paragraphStyle: style, .toolTip: fullTime, .nevermoreCopyText: fullTime]))
        output.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: metrics.detailSize), .paragraphStyle: style]))
        return output
    }

    /// "Today", centered on a hairline. A reading control: headers copy
    /// with full timestamps instead.
    static func dayDivider(_ label: String, metrics: TranscriptMetrics) -> NSAttributedString {
        NSAttributedString(string: label + "\n", attributes: [.font: secondaryFont(metrics, weight: .semibold), .foregroundColor: NSColor.themeSecondaryText, .nevermoreReadingControl: true, .nevermoreDayDivider: true, .paragraphStyle: centered(metrics, before: metrics.compact ? 8 : 12, after: metrics.compact ? 4 : 8)])
    }

    /// The divider between a thread's root and its replies ("3 replies"): a
    /// label on a rule, as the unread divider is. In a pill, like a day's,
    /// it read as a control; the thread pill that opens a thread says the
    /// same words.
    static func leadDivider(_ label: String, metrics: TranscriptMetrics) -> NSAttributedString {
        NSAttributedString(string: label + "\n", attributes: [.font: secondaryFont(metrics, weight: .semibold), .foregroundColor: NSColor.themeSecondaryText, .nevermoreReadingControl: true, .nevermoreLeadDivider: true, .paragraphStyle: centered(metrics, before: metrics.compact ? 8 : 12, after: metrics.compact ? 4 : 8)])
    }

    /// The small "(edited)" after an edited message's text, as Raven's web
    /// client shows it. After a block such as code it takes its own line.
    static func editedMark(afterLineBreak: Bool, metrics: TranscriptMetrics) -> NSAttributedString {
        NSAttributedString(string: afterLineBreak ? "(edited)" : " (edited)", attributes: [.font: NSFont.systemFont(ofSize: max(10, metrics.size - 3)), .foregroundColor: NSColor.themeSecondaryText])
    }

    /// Pinned and saved messages say so after their text, the way "(edited)"
    /// does: a small symbol and a word. A reading control, so copies and
    /// printouts carry only the message.
    static func stateMarks(pinned: Bool, saved: Bool, afterLineBreak: Bool, metrics: TranscriptMetrics) -> NSAttributedString? {
        let marks = [pinned ? ("pin.fill", "Pinned") : nil, saved ? ("bookmark.fill", "Saved") : nil].compactMap { $0 }
        guard !marks.isEmpty else { return nil }
        let font = NSFont.systemFont(ofSize: metrics.detailSize)
        let output = NSMutableAttributedString()
        for (index, (symbol, label)) in marks.enumerated() {
            if index > 0 || !afterLineBreak { output.append(NSAttributedString(string: "  ", attributes: [.font: font])) }
            if let image = tintedSymbol(symbol, label: label, pointSize: metrics.detailSize) {
                let attachment = NSTextAttachment(); attachment.image = image
                attachment.bounds = NSRect(x: 0, y: (font.capHeight - image.size.height) / 2, width: image.size.width, height: image.size.height)
                output.append(NSAttributedString(attachment: attachment))
                output.append(NSAttributedString(string: " ", attributes: [.font: font]))
            }
            output.append(NSAttributedString(string: label, attributes: [.font: font]))
        }
        let all = NSRange(location: 0, length: output.length)
        output.addAttributes([.foregroundColor: NSColor.themeSecondaryText, .nevermoreReadingControl: true], range: all)
        return output
    }

    /// Text attachments draw symbol images untinted, so the image paints
    /// itself in `color` (the secondary text color unless asked) when
    /// drawn, which resolves the theme's dynamic color for the current
    /// appearance.
    static func tintedSymbol(_ name: String, label: String, pointSize: CGFloat, color: NSColor = .themeSecondaryText) -> NSImage? {
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: label)?.withSymbolConfiguration(.init(pointSize: pointSize - 1, weight: .medium)) else { return nil }
        let image = NSImage(size: symbol.size, flipped: false) { rect in
            symbol.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.accessibilityDescription = label
        return image
    }

    /// Lines that annotate a message (linked document, formatting fallback,
    /// unparsed reactions) and the dividers: two points under the reading
    /// size, never below 11, so they follow Make Text Bigger with the text.
    static func secondaryFont(_ metrics: TranscriptMetrics, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: max(11, metrics.size - 2), weight: weight)
    }

    static func unreadDivider(metrics: TranscriptMetrics) -> NSAttributedString {
        NSAttributedString(string: "Unread messages\n", attributes: [.font: secondaryFont(metrics, weight: .semibold), .foregroundColor: NSColor.themeAlert, .nevermoreReadingControl: true, .nevermoreUnreadDivider: true, .paragraphStyle: centered(metrics, before: 4, after: 6)])
    }

    /// "Benedikt added Lukas.  12:23", small and centered, without a sender
    /// header: an event in the conversation rather than part of it.
    static func systemEvent(_ text: String, time: String, fullTime: String, metrics: TranscriptMetrics) -> NSAttributedString {
        let style = centered(metrics, before: metrics.compact ? 2 : 4, after: 0)
        let output = NSMutableAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: max(11, metrics.size - 2)), .foregroundColor: NSColor.themeSecondaryText, .paragraphStyle: style])
        output.append(NSAttributedString(string: "  ", attributes: [.font: NSFont.systemFont(ofSize: metrics.detailSize), .paragraphStyle: style]))
        output.append(NSAttributedString(string: time, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: metrics.detailSize, weight: .regular), .foregroundColor: NSColor.themeTertiaryText, .paragraphStyle: style, .toolTip: fullTime, .nevermoreCopyText: fullTime]))
        return output
    }

    /// The end of a message: a newline, then (outside compact mode) a blank
    /// line whose height spaces messages within and between groups.
    static func separator(metrics: TranscriptMetrics, nextContinuesGroup: Bool) -> NSAttributedString {
        guard !metrics.compact else { return NSAttributedString(string: "\n") }
        let height = nextContinuesGroup ? metrics.continuationGap : metrics.groupGap
        let style = NSMutableParagraphStyle(); style.minimumLineHeight = height; style.maximumLineHeight = height
        // The first newline ends the message's last paragraph and keeps its
        // style; only the blank line gets the fixed height.
        let output = NSMutableAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 7)])
        output.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: 7), .paragraphStyle: style]))
        return output
    }

    /// Reactions as rounded chips, the reader's own tinted. Copies as
    /// "👍 2   🎉 1".
    static func reactions(_ chips: [ReactionChip], metrics: TranscriptMetrics) -> NSAttributedString {
        let padding = metrics.chipPadding, vertical = metrics.chipVerticalPadding
        // Chips are drawn larger than their line; spacing keeps them clear
        // of the text above and of each other when a narrow pane wraps them.
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = padding; style.headIndent = padding
        style.paragraphSpacingBefore = vertical + 4; style.lineSpacing = vertical * 2 + 4
        let font = metrics.chipFont
        // The leading newline ends the body paragraph, which keeps its style.
        let output = NSMutableAttributedString(string: "\n", attributes: [.font: font])
        for (index, chip) in chips.enumerated() {
            if index > 0 { output.append(NSAttributedString(string: "   ", attributes: [.font: font, .paragraphStyle: style, .kern: padding * 0.6])) }
            output.append(NSAttributedString(string: "\(chip.label) \(chip.count)", attributes: [.font: font, .foregroundColor: chip.includesCurrentUser ? NSColor.themeAccentText : NSColor.themeSecondaryText, .paragraphStyle: style, .nevermoreReactionChip: chip.includesCurrentUser]))
        }
        return output
    }

    /// Opens up message bodies, which otherwise use the tight default
    /// leading. Table cells keep their own layout.
    static func addLineSpacing(_ spacing: CGFloat, to text: NSMutableAttributedString, in range: NSRange) {
        var updates: [(NSRange, NSParagraphStyle)] = []
        text.enumerateAttribute(.paragraphStyle, in: range) { value, run, _ in
            let current = value as? NSParagraphStyle
            guard current?.textBlocks.isEmpty != false, (current?.lineSpacing ?? 0) == 0 else { return }
            let style = (current ?? .default).mutableCopy() as! NSMutableParagraphStyle
            style.lineSpacing = spacing
            updates.append((run, style))
        }
        for (run, style) in updates { text.addAttribute(.paragraphStyle, value: style, range: run) }
    }

    /// A click on a received attachment opens its preview. The message id
    /// travels in the link so the click finds the message without a caret.
    static func attachmentLink(for messageID: String) -> URL? { messageLink(scheme: "nevermore-attachment", messageID: messageID) }

    static let threadScheme = "nevermore-thread"
    /// A click on a thread root's pill opens that thread; the
    /// message id travels in the link, as an attachment's does.
    static func threadLink(for messageID: String) -> URL? { messageLink(scheme: threadScheme, messageID: messageID) }

    private static func messageLink(scheme: String, messageID: String) -> URL? {
        var allowed = CharacterSet.urlPathAllowed; allowed.remove(charactersIn: "/?#%")
        guard let id = messageID.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: "\(scheme)://message/\(id)")
    }

    /// "Not sent · Needs review · reason", under a send the outbox cannot
    /// finish by itself. A reading control: it is not part of the message.
    static func pendingStatus(state: String, error: String?, metrics: TranscriptMetrics) -> NSAttributedString {
        let detail = [state, error].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return NSAttributedString(string: "\nNot sent · \(detail)", attributes: [.font: NSFont.systemFont(ofSize: metrics.detailSize), .foregroundColor: NSColor.themeAlert, .nevermoreReadingControl: true])
    }

    private static var iconCache: [String: NSImage] = [:]
    /// File-type icons, cached per extension: a long transcript re-renders
    /// often and would otherwise ask NSWorkspace for every attachment.
    static func fileIcon(for pathExtension: String) -> NSImage {
        let key = pathExtension.lowercased()
        if let cached = iconCache[key] { return cached }
        let icon = NSWorkspace.shared.icon(for: UTType(filenameExtension: key) ?? .data)
        if iconCache.count < 256 { iconCache[key] = icon }
        return icon
    }
}

// MARK: - Drawing

/// Decorations the text system cannot draw: avatars, divider rules, reaction
/// chips and the hover time. They are attributes on the text, so they move
/// with layout, and drawing visits only the visible part of the transcript.
extension TranscriptView {
    func drawDecorations(in dirtyRect: NSRect) {
        guard let storage = textStorage, storage.length > 0, let layout = layoutManager, let container = textContainer else { return }
        let origin = textContainerOrigin
        // Reach far enough up to catch the header of an avatar whose lower
        // half is the first visible line.
        let reach = max(80, metrics.avatarDiameter * 2)
        let search = dirtyRect.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -4000, dy: -reach)
        let glyphs = layout.glyphRange(forBoundingRectWithoutAdditionalLayout: search, in: container)
        let visible = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        guard visible.length > 0 else { return }

        func lineRect(at location: Int) -> NSRect? {
            guard location < storage.length else { return nil }
            let glyph = layout.glyphIndexForCharacter(at: location)
            guard glyph < layout.numberOfGlyphs else { return nil }
            return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true).offsetBy(dx: origin.x, dy: origin.y)
        }
        func labelRect(_ range: NSRange) -> NSRect {
            let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            return layout.boundingRect(forGlyphRange: glyphRange, in: container).offsetBy(dx: origin.x, dy: origin.y)
        }
        let left = readingColumnInset, right = bounds.width - readingColumnInset

        // Per attribute, not per run: font fallback splits "👍 2" into an
        // emoji run and a text run, which must still make one chip.
        let text = storage.string as NSString
        for key in [NSAttributedString.Key.nevermoreDayDivider, .nevermoreLeadDivider, .nevermoreUnreadDivider] {
            storage.enumerateAttribute(key, in: visible) { value, range, _ in
                guard value as? Bool == true else { return }
                var label = range
                if text.character(at: NSMaxRange(range) - 1) == 10 { label.length -= 1 }
                guard label.length > 0 else { return }
                let rect = labelRect(label)
                guard rect.insetBy(dx: -4000, dy: -12).intersects(dirtyRect) else { return }
                let y = rect.midY.rounded() + 0.5
                // The unread and reply dividers are labels on a rule; only a
                // day's label sits in a pill.
                if key != .nevermoreDayDivider {
                    let color = key == .nevermoreUnreadDivider ? NSColor.themeAlert.withAlphaComponent(0.55) : .separatorColor
                    drawRule(y: y, from: left, to: right, gap: rect.insetBy(dx: -10, dy: 0), color: color)
                    return
                }
                let pill = rect.insetBy(dx: -12, dy: -4)
                drawRule(y: y, from: left, to: right, gap: pill, color: .separatorColor)
                let path = NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2)
                NSColor.textBackgroundColor.setFill(); path.fill()
                NSColor.separatorColor.setStroke(); path.lineWidth = 1; path.stroke()
            }
        }
        storage.enumerateAttribute(.nevermoreReactionChip, in: visible) { value, range, _ in
            guard let mine = value as? Bool else { return }
            for chip in chipRects(for: range) where chip.intersects(dirtyRect) {
                let path = NSBezierPath(roundedRect: chip, xRadius: chip.height / 2, yRadius: chip.height / 2)
                (mine ? NSColor.themeAccent.withAlphaComponent(0.16) : NSColor.tertiarySystemFill).setFill(); path.fill()
                (mine ? NSColor.themeAccent.withAlphaComponent(0.55) : NSColor.separatorColor).setStroke(); path.lineWidth = 1; path.stroke()
            }
        }
        storage.enumerateAttribute(.nevermoreBodyQuote, in: visible) { value, range, _ in
            guard value is String, range.length > 0 else { return }
            var quote = range
            if text.character(at: NSMaxRange(quote) - 1) == 10 { quote.length -= 1 }
            guard quote.length > 0 else { return }
            let glyphRange = layout.glyphRange(forCharacterRange: quote, actualCharacterRange: nil)
            var lines = NSRect.null
            layout.enumerateLineFragments(forGlyphRange: glyphRange) { _, used, _, _, _ in lines = lines.union(used) }
            guard !lines.isNull else { return }
            let bar = NSRect(x: origin.x + container.lineFragmentPadding, y: lines.minY + origin.y, width: 3, height: lines.height)
            guard bar.intersects(dirtyRect) else { return }
            NSColor.themeTertiaryText.withAlphaComponent(0.8).setFill()
            NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }
        storage.enumerateAttribute(.nevermoreQuoteBar, in: visible) { value, range, _ in
            guard let color = value as? NSColor else { return }
            var quote = range
            if text.character(at: NSMaxRange(range) - 1) == 10 { quote.length -= 1 }
            guard quote.length > 0 else { return }
            let glyphRange = layout.glyphRange(forCharacterRange: quote, actualCharacterRange: nil)
            var lines = NSRect.null
            layout.enumerateLineFragments(forGlyphRange: glyphRange) { _, used, _, _, _ in lines = lines.union(used) }
            guard !lines.isNull else { return }
            let bar = NSRect(x: origin.x + container.lineFragmentPadding, y: lines.minY + origin.y + 1, width: 3, height: max(0, lines.height - 2))
            guard bar.intersects(dirtyRect) else { return }
            color.withAlphaComponent(0.8).setFill(); NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        }
        if metrics.avatarDiameter > 0 {
            storage.enumerateAttribute(.nevermoreAvatar, in: visible) { value, range, _ in
                guard let avatar = value as? TranscriptAvatar, let line = lineRect(at: range.location) else { return }
                let rect = NSRect(x: left, y: line.minY + 2, width: metrics.avatarDiameter, height: metrics.avatarDiameter)
                if rect.intersects(dirtyRect) { drawAvatar(avatar, in: rect) }
            }
        }

        // Compact rows have no column to show the time in.
        for location in Set([hoverMessageLocation, caretMessageLocation].compactMap { $0 }) where metrics.gutter > 0 && location < storage.length && NSLocationInRange(location, visible) {
            guard let gutter = gutterTime(at: location) else { continue }
            gutter.text.draw(at: gutter.frame.origin)
        }
    }

    /// The hover or caret time and the rectangle it occupies in view
    /// coordinates. Attachment bounds can start above the line fragment, so
    /// drawing and invalidation must both follow the time's real frame.
    func gutterTime(at location: Int) -> (text: NSAttributedString, frame: NSRect)? {
        guard metrics.gutter > 0, let storage = textStorage, location < storage.length,
              let time = storage.attribute(.nevermoreGutterTime, at: location, effectiveRange: nil) as? String,
              let layout = layoutManager else { return nil }
        let glyph = layout.glyphIndexForCharacter(at: location)
        guard glyph < layout.numberOfGlyphs else { return nil }
        let origin = textContainerOrigin
        let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true).offsetBy(dx: origin.x, dy: origin.y)
        let baseline = line.minY + layout.location(forGlyphAt: glyph).y
        // Right-aligned in the column, shrunk rather than spilling into the text.
        let room = origin.x - 8 - readingColumnInset
        var font = NSFont.monospacedDigitSystemFont(ofSize: metrics.detailSize, weight: .regular)
        let natural = NSAttributedString(string: time, attributes: [.font: font]).size().width
        if natural > room {
            let size = (metrics.detailSize * room / natural).rounded(.down)
            guard size >= 8 else { return nil }
            font = .monospacedDigitSystemFont(ofSize: size, weight: .regular)
        }
        let text = NSAttributedString(string: time, attributes: [.font: font, .foregroundColor: NSColor.themeTertiaryText])
        // Beside a picture or card that starts the message, at its top
        // edge; on its baseline the time would sit at the picture's foot.
        let top = AnimatedImageOverlay.attachmentFrame(at: location, layout: layout, origin: origin).map { $0.minY + 1 } ?? baseline - font.ascender
        let size = text.size()
        return (text, NSRect(x: origin.x - 8 - size.width, y: top, width: size.width, height: size.height))
    }

    /// The pill of the reaction chip at `range`, in view coordinates: one
    /// per line the chip occupies, should a narrow pane wrap it. Its
    /// height follows the chip font around the baseline; line rectangles
    /// also hold the paragraph's spacing. Drawing and the sticker
    /// animations share this, so stickers land exactly on chips.
    func chipRects(for range: NSRange) -> [NSRect] {
        guard let layout = layoutManager, let container = textContainer else { return [] }
        let origin = textContainerOrigin
        let chipFont = metrics.chipFont
        let padding = metrics.chipPadding, vertical = metrics.chipVerticalPadding
        var result: [NSRect] = []
        let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        layout.enumerateEnclosingRects(forGlyphRange: glyphRange, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
            let glyph = layout.glyphIndex(for: NSPoint(x: rect.midX, y: rect.midY), in: container)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil, withoutAdditionalLayout: true)
            let baseline = line.minY + layout.location(forGlyphAt: glyph).y + origin.y
            result.append(NSRect(x: rect.minX + origin.x - padding, y: baseline - chipFont.ascender - vertical, width: rect.width + padding * 2, height: chipFont.ascender - chipFont.descender + vertical * 2))
        }
        return result
    }

    private func drawRule(y: CGFloat, from left: CGFloat, to right: CGFloat, gap: NSRect, color: NSColor) {
        color.setStroke()
        let path = NSBezierPath(); path.lineWidth = 1
        if gap.minX > left { path.move(to: NSPoint(x: left, y: y)); path.line(to: NSPoint(x: gap.minX, y: y)) }
        if gap.maxX < right { path.move(to: NSPoint(x: gap.maxX, y: y)); path.line(to: NSPoint(x: right, y: y)) }
        path.stroke()
    }

    private func drawAvatar(_ avatar: TranscriptAvatar, in rect: NSRect) {
        let circle = NSBezierPath(ovalIn: rect)
        if let image = avatarImage?(avatar.userID) {
            ProfilePhoto.draw(image, in: rect)
            return
        }
        avatar.color.withAlphaComponent(0.22).setFill(); circle.fill()
        let font = NSFont.systemFont(ofSize: (rect.height * (avatar.initials.count > 1 ? 0.36 : 0.42)).rounded(), weight: .semibold)
        let text = NSAttributedString(string: avatar.initials, attributes: [.font: font, .foregroundColor: avatar.color])
        let size = text.size()
        text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
    }
}
