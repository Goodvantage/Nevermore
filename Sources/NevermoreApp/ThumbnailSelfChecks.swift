import AppKit
import RavenProtocol

/// A picture that cannot be shown is not downloaded again on every scroll
/// and render: the session remembers the failure. The download is a
/// fixture; nothing reaches a server.
@MainActor enum ThumbnailSelfChecks {
    static func run() async throws -> [(String, Bool)] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NevermoreThumbnail-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let account = Account(origin: URL(string: "https://thumbnail.invalid")!, user: "fixture", siteName: "fixture", clientID: "fixture")
        let session = try AccountSession(account: account, directory: directory)
        defer { session.stop() }
        guard let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let png = image.representation(using: .png, properties: [:]) else { return [("thumbnail fixture has a picture", false)] }
        var downloads = 0
        var reply: () throws -> Data = { Data("not an image".utf8) }
        session.thumbnailDownload = { _ in downloads += 1; return try reply() }
        func picture(_ path: String) -> RavenMessage {
            RavenMessage(raw: .object(["name": .string("picture"), "channel_id": .string("c"), "message_type": .string("Image"), "file": .string(path)]))
        }
        func load(_ path: String) async {
            session.loadThumbnail(picture(path))
            for _ in 0..<400 where !session.thumbnailRequests.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        }
        var results: [(String, Bool)] = []
        for _ in 0..<5 { await load("/files/broken.png") }
        results.append(("an undecodable picture is downloaded once, not on every render", downloads == 1 && session.thumbnails["picture"] == nil))
        await load("/files/replaced.png")
        results.append(("a picture whose file changed is tried again", downloads == 2))
        session.thumbnailFailures.removeAll()
        reply = { throw URLError(.notConnectedToInternet) }
        for _ in 0..<3 { await load("/files/offline.png") }
        results.append(("a picture inside its retry window is not downloaded again", downloads == 3))
        session.thumbnailFailures["picture"]?.retryAt = .distantPast
        reply = { png }
        await load("/files/offline.png")
        results.append(("a failed download is tried again after its delay and shows the picture",
                        downloads == 4 && session.thumbnails["picture"] != nil && session.thumbnailFailures["picture"] == nil))
        // A full memo lets go of its oldest record only, so the others keep
        // their waits and a refused file is not downloaded again.
        session.thumbnails.removeAll()
        let start = Date(timeIntervalSinceNow: -1000)
        session.thumbnailFailures = Dictionary(uniqueKeysWithValues: (0..<512).map { index in
            ("filler-\(index)", (path: "/files/filler-\(index).png", retryAt: Date?.none, recordedAt: start.addingTimeInterval(Double(index))))
        })
        reply = { Data("not an image".utf8) }
        await load("/files/broken.png")
        results.append(("a full failure memo drops only its oldest record",
                        session.thumbnailFailures.count == 512 && session.thumbnailFailures["filler-0"] == nil
                            && session.thumbnailFailures["filler-1"] != nil && session.thumbnailFailures["picture"] != nil))
        return results
    }
}
