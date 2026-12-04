import Foundation
import RavenProtocol

/// A snapshot may authorize removal only inside the fully covered ordered span.
/// Absence in a random page, a search result or a stale HTTP generation is not deletion.
public enum MessageReconciliation {
    public static func ordered(_ a: RavenMessage, _ b: RavenMessage) -> Bool {
        (a.creation, a.id) < (b.creation, b.id)
    }
    /// `rows` merged into `existing` by message ID, in display order. The last
    /// copy by position wins: a row in `rows` replaces one in `existing`, and
    /// a later copy within either input replaces an earlier one. So each
    /// message is kept once even when an input repeats it; pass the fresher
    /// copies in `rows`.
    public static func merging(_ existing: [RavenMessage], _ rows: [RavenMessage]) -> [RavenMessage] {
        var merged: [String: RavenMessage] = [:]
        for row in existing { merged[row.id] = row }
        for row in rows { merged[row.id] = row }
        return merged.values.sorted(by: ordered)
    }
    public static func observedDeletions(existing: [RavenMessage], snapshot: [RavenMessage], channelID: String, authoritative: Bool) -> [String] {
        guard authoritative, !snapshot.isEmpty,
              snapshot.allSatisfy({ $0.channelID == channelID && !$0.id.isEmpty && !$0.creation.isEmpty }),
              Set(snapshot.map(\.id)).count == snapshot.count,
              let lower = snapshot.min(by: ordered), let upper = snapshot.max(by: ordered) else { return [] }
        let ids = Set(snapshot.map(\.id))
        return existing.filter { $0.channelID == channelID && !ordered($0, lower) && !ordered(upper, $0) && !ids.contains($0.id) }.map(\.id)
    }
}
