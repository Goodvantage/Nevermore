import RavenProtocol

/// The message an explicit Mark as Unread starts from.
///
/// Raven's unread counts leave out the reader's own messages and System
/// events. Raven 3.2 anchors the mark on the newest message whoever wrote
/// it, so once the reader had replied, the mark counted nothing and
/// seemed to do nothing. Later Raven releases anchor on the newest message
/// from someone else; passing that message gives older servers the same
/// result.
public enum UnreadAnchor {
    /// The newest message in `page` that Raven counts as unread for
    /// `user`, or nil when the page holds none. Rows with the same
    /// creation time are ordered by ID, as the server orders them.
    public static func newest(in page: [RavenMessage], user: String) -> RavenMessage? {
        page.filter { $0.owner != user && $0.messageType != "System" }
            .max { ($0.creation, $0.id) < ($1.creation, $1.id) }
    }
}
