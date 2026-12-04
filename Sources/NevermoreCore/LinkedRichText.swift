import Foundation

extension RichDocument {
    /// Links plain web addresses in ordinary text, as the composer does for
    /// typed and pasted addresses. Raven reads a message's links from its
    /// `<a>` elements, so an address that stays plain text is not clickable
    /// for any reader and never earns a preview.
    ///
    /// Markdown authoring uses this at the boundary: the source the reader
    /// wrote is unchanged, only the outgoing HTML gains the link. Code,
    /// existing links and semantic islands (see `islandAttributes`) are
    /// left alone, so mentions, custom emoji and spoilers keep their
    /// identities.
    public func linkingWebAddresses() -> RichDocument {
        RichDocument(nodes: Self.link(nodes: nodes), canEdit: canEdit, warnings: warnings, rawHTML: rawHTML)
    }

    /// Attributes that make an element's text something other than prose:
    /// Raven's mentions and custom emoji (`data-type`, `data-id`) and
    /// spoilers (`data-spoiler`), and the codec's mark on markup it cannot
    /// edit. Other data attributes carry no meaning for Raven.
    private static let islandAttributes: Set<String> = ["data-type", "data-id", "data-spoiler", "data-nevermore-unsupported"]

    private static func link(nodes: [RichNode]) -> [RichNode] {
        nodes.flatMap(link(node:))
    }

    private static func link(node: RichNode) -> [RichNode] {
        switch node {
        case .text(let text):
            return link(text: text)
        case .element(let tag, let attributes, let children):
            // Do not rewrite inside code, an existing link, or a semantic
            // island: those texts are not ordinary prose.
            // HTML names are case-insensitive even though the codec emits
            // lower case; accept either spelling from an in-memory document.
            let normalizedTag = tag.lowercased()
            guard !["pre", "code", "a"].contains(normalizedTag),
                  !attributes.keys.contains(where: { islandAttributes.contains($0.lowercased()) }) else { return [node] }
            return [.element(tag, attributes, link(nodes: children))]
        }
    }

    private static func link(text: String) -> [RichNode] {
        let matches = LinkDetection.webAddresses(in: text)
        guard !matches.isEmpty else { return [.text(text)] }
        let value = text as NSString
        var nodes: [RichNode] = []
        var index = 0
        for match in matches {
            if match.range.location > index {
                nodes.append(.text(value.substring(with: NSRange(location: index, length: match.range.location - index))))
            }
            nodes.append(.element("a", ["href": match.url], [.text(value.substring(with: match.range))]))
            index = NSMaxRange(match.range)
        }
        if index < value.length {
            nodes.append(.text(value.substring(from: index)))
        }
        return nodes
    }
}
