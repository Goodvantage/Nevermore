import Foundation
import Testing
import RavenProtocol
@testable import NevermoreCore

@Suite struct AccountRegistryTests {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AccountRegistryTests-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private func account(_ user: String) -> Account {
        Account(origin: URL(string: "https://raven.example")!, user: user, siteName: "Example", clientID: "client")
    }
    private func setAsideFiles(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.hasPrefix("accounts.unreadable-") }
    }

    @Test func aMissingListIsEmptyAndASavedListReadsBack() throws {
        let folder = try directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("accounts.json")
        #expect(try AccountRegistry.load(from: file) == AccountRegistry.Loaded(accounts: [], setAside: nil))
        let accounts = [account("a@example.com"), account("b@example.com")]
        try AccountRegistry.save(accounts, to: file)
        #expect(try AccountRegistry.load(from: file) == AccountRegistry.Loaded(accounts: accounts, setAside: nil))
    }

    @Test func anUnreadableListIsSetAsideWithItsBytesInsteadOfBeingReplaced() throws {
        let folder = try directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("accounts.json")
        let garbage = Data("[{\"id\": truncated".utf8)
        try garbage.write(to: file)
        let loaded = try AccountRegistry.load(from: file)
        #expect(loaded.accounts.isEmpty)
        let aside = try #require(loaded.setAside)
        #expect(try Data(contentsOf: aside) == garbage)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        #expect(try setAsideFiles(in: folder).map(\.lastPathComponent) == [aside.lastPathComponent])
        // A later save writes a new list and leaves the kept file alone.
        try AccountRegistry.save([account("new@example.com")], to: file)
        #expect(try Data(contentsOf: aside) == garbage)
    }

    @Test func readableEntriesOfAPartlyUnreadableListAreKept() throws {
        let folder = try directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("accounts.json")
        let good = account("good@example.com")
        let entry = try JSONSerialization.jsonObject(with: JSONEncoder().encode(good))
        let data = try JSONSerialization.data(withJSONObject: [entry, ["id": "not-a-uuid", "user": 7]])
        try data.write(to: file)
        let loaded = try AccountRegistry.load(from: file)
        #expect(loaded.accounts == [good])
        #expect(try loaded.setAside.map { try Data(contentsOf: $0) } == data)
    }

    @Test func twoSetAsideListsDoNotOverwriteEachOther() throws {
        let folder = try directory(); defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("accounts.json")
        let moment = Date(timeIntervalSince1970: 1_800_000_000)
        try Data("first".utf8).write(to: file)
        let first = try AccountRegistry.load(from: file, now: moment).setAside
        try Data("second".utf8).write(to: file)
        let second = try AccountRegistry.load(from: file, now: moment).setAside
        #expect(first != nil && second != nil && first != second)
        #expect(try setAsideFiles(in: folder).count == 2)
    }
}
