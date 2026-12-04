import Foundation
import RavenProtocol

/// The configured accounts, kept as `accounts.json` in the app's data
/// directory. Each account's history, drafts and unsent messages live in a
/// directory named by the account's ID, so replacing this list would strand
/// all of them: a list that cannot be read is set aside, never overwritten.
public enum AccountRegistry {
    public struct Loaded: Equatable, Sendable {
        /// The accounts that could be read.
        public var accounts: [Account]
        /// Where an unreadable list was moved, keeping its bytes as they were.
        public var setAside: URL?
        public init(accounts: [Account], setAside: URL?) {
            self.accounts = accounts
            self.setAside = setAside
        }
    }

    /// Reads the list. A missing file is an empty list. A file that does not
    /// decode is moved aside under a dated name, and the entries that still
    /// decode are returned. A file that cannot even be read throws, and is
    /// left where it is.
    public static func load(from file: URL, now: Date = Date()) throws -> Loaded {
        guard FileManager.default.fileExists(atPath: file.path) else { return Loaded(accounts: [], setAside: nil) }
        let data = try Data(contentsOf: file)
        if let accounts = try? JSONDecoder().decode([Account].self, from: data) { return Loaded(accounts: accounts, setAside: nil) }
        let entries = (try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []
        let readable = entries.compactMap { entry -> Account? in
            guard let element = try? JSONSerialization.data(withJSONObject: entry) else { return nil }
            return try? JSONDecoder().decode(Account.self, from: element)
        }
        let aside = setAsideURL(for: file, now: now)
        try FileManager.default.moveItem(at: file, to: aside)
        return Loaded(accounts: readable, setAside: aside)
    }

    /// Writes the list atomically, readable only while the Mac is unlocked.
    public static func save(_ accounts: [Account], to file: URL) throws {
        try JSONEncoder().encode(accounts).write(to: file, options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    /// A dated name beside the list that no earlier set-aside file holds.
    private static func setAsideURL(for file: URL, now: Date) -> URL {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime]
        let stamp = formatter.string(from: now)
        let folder = file.deletingLastPathComponent()
        var candidate = folder.appendingPathComponent("accounts.unreadable-\(stamp).json")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("accounts.unreadable-\(stamp)-\(suffix).json")
            suffix += 1
        }
        return candidate
    }
}
