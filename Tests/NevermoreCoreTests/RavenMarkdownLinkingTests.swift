import Testing
@testable import NevermoreCore

struct RavenMarkdownLinkingTests {
    @Test func linksPlainAddressesInProse() throws {
        let source = "See https://example.com/a. Then www.example.com, done"
        let html = RichTextCodec.html(try RavenMarkdown.linkedDocument(from: source))
        #expect(html.contains(#"<a href="https://example.com/a">https://example.com/a</a>."#))
        #expect(html.contains(#"<a href="https://www.example.com">www.example.com</a>"#))
        #expect(html.contains("See <a"))
        #expect(html.contains(" done"))
    }

    @Test func linksAddressesInsideOrdinaryInlineFormatting() throws {
        let html = RichTextCodec.html(try RavenMarkdown.linkedDocument(from: "**see https://example.com/b**"))
        #expect(html.contains("<strong>see <a href=\"https://example.com/b\">https://example.com/b</a></strong>"))
    }

    @Test func parserItselfLeavesAddressesAlone() throws {
        let html = RichTextCodec.html(try RavenMarkdown.document(from: "see https://example.com/x"))
        #expect(!html.contains("<a "))
    }

    @Test func outgoingDraftBodyLinksMarkdownAddresses() throws {
        let draft = Draft(channelID: "channel", editorState: DraftEditorState(mode: .markdown, source: "see https://example.com/x"))
        let html = try draft.validatedHTML()
        #expect(html.contains(#"<a href="https://example.com/x">https://example.com/x</a>"#))
    }

    @Test func exclusionChecksIgnoreHTMLCase() throws {
        let document = RichDocument(nodes: [.element("P", [:], [
            .element("A", ["HREF": "https://example.com/link"], [.text("label")]),
            .element("CODE", [:], [.text("https://example.com/code")]),
            .element("SPAN", ["DATA-SPOILER": "true"], [.text("https://example.com/hidden")]),
            .text(" https://example.com/ok")
        ])])
        let html = RichTextCodec.html(document.linkingWebAddresses())
        #expect(html.components(separatedBy: "<a ").count - 1 == 1)
        #expect(html.contains("https://example.com/ok"))
    }

    @Test func onlySemanticAttributesMakeAnIsland() throws {
        // Raven gives meaning to data-type, data-id and data-spoiler, and the
        // codec marks markup it cannot edit. Any other data attribute leaves
        // its text ordinary prose.
        let document = RichDocument(nodes: [.element("p", [:], [
            .element("span", ["data-label": "note"], [.text("https://example.com/prose")]),
            .element("span", ["data-type": "userMention", "data-id": "user@example.com"], [.text("https://example.com/mention")]),
            .element("span", ["data-id": "x"], [.text("https://example.com/id")]),
            .element("span", ["Data-Spoiler": ""], [.text("https://example.com/hidden")]),
            .element("span", ["data-nevermore-unsupported": "sup"], [.text("https://example.com/unsupported")])
        ])])
        let html = RichTextCodec.html(document.linkingWebAddresses())
        #expect(html.contains(#"<a href="https://example.com/prose">https://example.com/prose</a>"#))
        #expect(html.components(separatedBy: "<a ").count - 1 == 1)
    }

    @Test func leavesCodeExistingLinksAndSemanticIslandsAlone() throws {
        let source = """
        `https://example.com/code` [label](https://example.com/label)

        ```
        https://example.com/fence
        ```

        <span data-spoiler="true">https://example.com/hidden</span>
        """
        let html = RichTextCodec.html(try RavenMarkdown.linkedDocument(from: source))
        #expect(html.contains("<code>https://example.com/code</code>"))
        #expect(html.contains("https://example.com/fence"))
        #expect(html.contains("https://example.com/hidden"))
        #expect(html.contains(#"data-spoiler="true""#))
        // Exactly one link: the labelled one. Code, fence and spoiler stay text.
        #expect(html.components(separatedBy: "<a ").count - 1 == 1)
        #expect(html.contains(#"href="https://example.com/label""#))
    }
}
