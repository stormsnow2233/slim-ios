import Foundation

/// Tiny HTML DOM + CSS-subset selector engine used by RuleEngine.
/// Supports common CSS selectors, combinators, attribute operators, and text/nth-child pseudos.
final class MiniHTMLNode {
    private enum Relation: Equatable {
        case descendant
        case child
    }

    var tag: String
    var attributes: [String: String] = [:]
    var children: [MiniHTMLNode] = []
    var textContent: String = ""
    weak var parent: MiniHTMLNode?

    init(tag: String) { self.tag = tag.lowercased() }

    var ownText: String { textContent }

    var allText: String {
        var out = textContent
        for child in children { out += child.allText }
        return out
    }

    func attribute(_ name: String) -> String? { attributes[name.lowercased()] }

    func select(_ selector: String) -> [MiniHTMLNode] {
        var results: [MiniHTMLNode] = []
        walk { node in
            if Self.matches(node, selector: selector) { results.append(node) }
        }
        return results
    }

    func first(_ selector: String) -> MiniHTMLNode? {
        if Self.matches(self, selector: selector) { return self }
        for child in children { if let match = child.first(selector) { return match } }
        return nil
    }

    private func walk(_ visit: (MiniHTMLNode) -> Void) {
        visit(self)
        for child in children { child.walk(visit) }
    }

    static func matches(_ node: MiniHTMLNode, selector: String) -> Bool {
        if selector == node.tag { return true }
        return splitSelectorGroups(selector).contains { matchesChain(node, selector: $0) }
    }

    private static func splitSelectorGroups(_ selector: String) -> [String] {
        var groups: [String] = []
        var current = ""
        var bracketDepth = 0
        var parenthesisDepth = 0
        var quote: Character?

        for character in selector {
            if let activeQuote = quote {
                current.append(character)
                if character == activeQuote { quote = nil }
                continue
            }
            if (character == "\"" || character == "'") && (bracketDepth > 0 || parenthesisDepth > 0) {
                quote = character
                current.append(character)
            } else if character == "[" {
                bracketDepth += 1
                current.append(character)
            } else if character == "]" {
                bracketDepth = max(0, bracketDepth - 1)
                current.append(character)
            } else if character == "(" {
                parenthesisDepth += 1
                current.append(character)
            } else if character == ")" {
                parenthesisDepth = max(0, parenthesisDepth - 1)
                current.append(character)
            } else if character == "," && bracketDepth == 0 && parenthesisDepth == 0 {
                groups.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
            } else {
                current.append(character)
            }
        }
        groups.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        return groups.filter { !$0.isEmpty }
    }

    private static func matchesChain(_ node: MiniHTMLNode, selector: String) -> Bool {
        var parts: [String] = []
        var relations: [Relation] = []
        var currentPart = ""
        var pendingRelation: Relation?
        var bracketDepth = 0
        var parenthesisDepth = 0
        var quote: Character?

        func appendPart() {
            let part = currentPart.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty else { return }
            if !parts.isEmpty { relations.append(pendingRelation ?? .descendant) }
            parts.append(part)
            currentPart = ""
            pendingRelation = nil
        }

        for character in selector {
            if let activeQuote = quote {
                currentPart.append(character)
                if character == activeQuote { quote = nil }
                continue
            }
            if (character == "\"" || character == "'") && (bracketDepth > 0 || parenthesisDepth > 0) {
                quote = character
                currentPart.append(character)
            } else if character == "[" {
                bracketDepth += 1
                currentPart.append(character)
            } else if character == "]" {
                bracketDepth = max(0, bracketDepth - 1)
                currentPart.append(character)
            } else if character == "(" {
                parenthesisDepth += 1
                currentPart.append(character)
            } else if character == ")" {
                parenthesisDepth = max(0, parenthesisDepth - 1)
                currentPart.append(character)
            } else if bracketDepth == 0 && parenthesisDepth == 0 && character == ">" {
                appendPart()
                pendingRelation = .child
            } else if bracketDepth == 0 && parenthesisDepth == 0 && character.isWhitespace {
                appendPart()
                if !parts.isEmpty && pendingRelation == nil { pendingRelation = .descendant }
            } else {
                currentPart.append(character)
            }
        }
        appendPart()
        guard let last = parts.last, matchesSimple(node, selector: last) else { return false }
        guard parts.count > 1 else { return true }

        var current = node
        for index in stride(from: parts.count - 2, through: 0, by: -1) {
            if relations[index] == .child {
                guard let parent = current.parent, matchesSimple(parent, selector: parts[index]) else { return false }
                current = parent
            } else {
                var ancestor = current.parent
                var match: MiniHTMLNode?
                while let candidate = ancestor {
                    if matchesSimple(candidate, selector: parts[index]) {
                        match = candidate
                        break
                    }
                    ancestor = candidate.parent
                }
                guard let match else { return false }
                current = match
            }
        }
        return true
    }

    static func matchesSimple(_ node: MiniHTMLNode, selector: String) -> Bool {
        let trimmed = selector.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return true }
        var ok = true
        var baseSelector = trimmed
        var textPredicates: [(String, String)] = []
        var childIndex: (ofType: Bool, index: Int)?

        if trimmed.contains(":"), let pseudoRegex = try? NSRegularExpression(pattern: #":(contains|matches)\(([^()]*)\)"#) {
            let ns = baseSelector as NSString
            let range = NSRange(location: 0, length: ns.length)
            for match in pseudoRegex.matches(in: baseSelector, range: range) {
                textPredicates.append((ns.substring(with: match.range(at: 1)), ns.substring(with: match.range(at: 2))))
            }
            baseSelector = pseudoRegex.stringByReplacingMatches(
                in: baseSelector,
                range: range,
                withTemplate: ""
            )
        }
        if trimmed.contains(":nth-"), let nthRegex = try? NSRegularExpression(pattern: #":(nth-child|nth-of-type)\((\d+)\)"#),
           let match = nthRegex.firstMatch(in: baseSelector, range: NSRange(location: 0, length: (baseSelector as NSString).length)),
           let kindRange = Range(match.range(at: 1), in: baseSelector),
           let indexRange = Range(match.range(at: 2), in: baseSelector),
           let index = Int(baseSelector[indexRange]) {
            childIndex = (ofType: baseSelector[kindRange] == "nth-of-type", index: index)
            baseSelector = nthRegex.stringByReplacingMatches(
                in: baseSelector,
                range: NSRange(location: 0, length: (baseSelector as NSString).length),
                withTemplate: ""
            )
        }
        for (kind, pattern) in textPredicates {
            let text = node.allText
            if kind == "contains" {
                ok = ok && text.localizedCaseInsensitiveContains(pattern)
            } else if let regex = try? NSRegularExpression(pattern: pattern),
                      regex.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) == nil {
                ok = false
            }
        }
        if let childIndex {
            let siblings = node.parent?.children.filter { $0.tag != "#text" } ?? []
            let peers = childIndex.ofType ? siblings.filter { $0.tag == node.tag } : siblings
            guard let position = peers.firstIndex(where: { $0 === node }),
                  position + 1 == childIndex.index else { return false }
        }

        let regex = Self.selectorTokens
        let ns = baseSelector as NSString
        let tokens = regex?.matches(in: baseSelector, range: NSRange(location: 0, length: ns.length)) ?? []
        for m in tokens {
            let token = ns.substring(with: m.range)
            if token.hasPrefix(".") {
                let classes = (node.attributes["class"] ?? "").split(separator: " ").map(String.init)
                ok = ok && classes.contains(String(token.dropFirst()))
            } else if token.hasPrefix("#") {
                ok = ok && node.attributes["id"] == String(token.dropFirst())
            } else if token.hasPrefix("[") {
                let inner = String(token.dropFirst().dropLast())
                let operators = ["*=", "^=", "$=", "~=", "|=", "="]
                if let operation = operators.first(where: { inner.contains($0) }),
                   let range = inner.range(of: operation) {
                    let attr = inner[..<range.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
                    let expected = inner[range.upperBound...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    guard let actual = node.attributes[attr] else { ok = false; break }
                    switch operation {
                    case "*=": ok = ok && actual.contains(expected)
                    case "^=": ok = ok && actual.hasPrefix(expected)
                    case "$=": ok = ok && actual.hasSuffix(expected)
                    case "~=": ok = ok && actual.split(whereSeparator: { $0.isWhitespace }).contains { String($0) == expected }
                    case "|=": ok = ok && (actual == expected || actual.hasPrefix(expected + "-"))
                    default: ok = ok && actual == expected
                    }
                } else {
                    let attr = inner.trimmingCharacters(in: .whitespaces).lowercased()
                    ok = ok && node.attributes[attr] != nil
                }
            } else {
                ok = ok && node.tag == token.lowercased()
            }
            if !ok { break }
        }
        return ok
    }
    private static let selectorTokens = try? NSRegularExpression(pattern: #"([.#]?[\w-]+|\[[^\]]+\])"#)
}

enum MiniHTML {
    private static let attrRegex = try? NSRegularExpression(pattern: #"([\w-]+)\s*=\s*("([^"]*)"|'([^']*)'|[^\s">]+)"#)
    /// Parse HTML into a DOM tree. This is a tolerant parser: unclosed tags,
    /// missing quotes and malformed markup are handled best-effort.
    static func parse(_ html: String) -> MiniHTMLNode {
        let root = MiniHTMLNode(tag: "#document")
        var stack: [MiniHTMLNode] = [root]
        var pendingText = ""

        // Preprocess: drop comments, script/style bodies.
        var cleaned = html.replacingOccurrences(of: "(?s)<!--.*?-->", with: "", options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: "(?is)<(script|style)[^>]*>.*?</\\1>", with: "", options: .regularExpression)

        let tagRegex = try? NSRegularExpression(pattern: #"<(/?)([\w-]+)((?:[^>"']|"[^"]*"|'[^']*')*)(/?)>"#)
        let ns = cleaned as NSString
        var cursor = 0 // NSRegularExpression ranges are UTF-16 offsets, not Character indices.
        let matches = tagRegex?.matches(in: cleaned, range: NSRange(location: 0, length: ns.length)) ?? []

        func flushText() {
            let decoded = Self.decodeEntities(pendingText)
            if !decoded.isEmpty {
                let node = MiniHTMLNode(tag: "#text")
                node.textContent = decoded
                let parent = stack.last!
                node.parent = parent
                parent.children.append(node)
            }
            pendingText = ""
        }

        for m in matches {
            pendingText += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            cursor = NSMaxRange(m.range)

            let closing = ns.substring(with: m.range(at: 1)) == "/"
            let tag = ns.substring(with: m.range(at: 2)).lowercased()
            let attrsRaw = ns.substring(with: m.range(at: 3))
            let selfClosing = !ns.substring(with: m.range(at: 4)).isEmpty
                || ["br", "img", "meta", "link", "input", "hr", "area", "col", "embed", "source", "wbr"].contains(tag)

            if closing {
                flushText()
                // Pop through the matching tag; malformed nesting is tolerated.
                if let idx = stack.lastIndex(where: { $0.tag == tag }), idx > 0 {
                    stack.removeSubrange(idx..<stack.count)
                }
            } else {
                flushText()
                let node = MiniHTMLNode(tag: tag)
                let ans = attrsRaw as NSString
                for am in attrRegex?.matches(in: attrsRaw, range: NSRange(location: 0, length: ans.length)) ?? [] {
                    let key = ans.substring(with: am.range(at: 1)).lowercased()
                    let group = [3, 4].first { am.range(at: $0).location != NSNotFound } ?? 2
                    var value = ans.substring(with: am.range(at: group))
                    value = Self.decodeEntities(value)
                    node.attributes[key] = value
                }
                let parent = stack.last!
                node.parent = parent
                parent.children.append(node)
                if !selfClosing { stack.append(node) }
            }
        }
        pendingText += ns.substring(from: cursor)
        flushText()
        return root
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var t = s
        for (e, c) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
                       ("&quot;", "\""), ("&apos;", "'"), ("&#39;", "'"), ("&ldquo;", "“"), ("&rdquo;", "”")] {
            t = t.replacingOccurrences(of: e, with: c)
        }
        if let regex = try? NSRegularExpression(pattern: "&#(x[0-9a-fA-F]+|\\d+);") {
            let ns = t as NSString
            let replacements: [(NSRange, String)] = regex.matches(in: t, range: NSRange(location: 0, length: ns.length)).compactMap { m -> (NSRange, String)? in
                let body = ns.substring(with: NSRange(location: m.range.location + 2, length: m.range.length - 3))
                let hex = body.hasPrefix("x") || body.hasPrefix("X")
                guard let v = UInt32(hex ? String(body.dropFirst()) : body, radix: hex ? 16 : 10),
                      v != 0, let scalar = UnicodeScalar(v) else { return nil }
                return (m.range, String(scalar))
            }
            for (range, replacement) in replacements.reversed() {
                t = (t as NSString).replacingCharacters(in: range, with: replacement)
            }
        }
        return t
    }
}

enum NovelSegment: Equatable, Sendable {
    case text(String)
    case image(URL)
}

/// Remote chapter bodies can be HTML fragments, or HTML escaped inside JSON or a text node.
enum NovelText {
    private static let imageMarkerRegex = try? NSRegularExpression(pattern: #"<!--image-->([\s\S]*?)<!--image-->"#)

    static func plain(_ raw: String) -> String {
        var text = stripHTML(raw)
        if text.contains("<!--image-->"), let regex = imageMarkerRegex {
            let ns = text as NSString
            text = regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length), withTemplate: "")
            text = text.replacingOccurrences(of: #"\n(?:[\t ]*\r?\n){2,}"#, with: "\n\n", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func richBody(_ raw: String, base: URL? = nil) -> String {
        var text = decodeEntitiesRepeatedly(raw)
        if text.contains("<") {
            text = text.replacingOccurrences(of: #"(?is)<(script|style|head)\b[^>]*>.*?</\1\s*>"#, with: "", options: .regularExpression)
            // Keep existing <!--image-->...<!--image--> markers while replacing <img> tags with markers.
            text = replaceImageTagsWithMarkers(in: text, base: base)
            text = text.replacingOccurrences(of: #"(?s)<!--(?!image-->)[\s\S]*?-->"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"(?i)<(?:br|hr)\b[^>]*>|</(?:p|div|section|article|li|h[1-6]|tr|blockquote)\s*>"#, with: "\n", options: .regularExpression)
            // Only remove HTML elements. Comparisons and angle-bracketed names in prose are text.
            text = text.replacingOccurrences(of: #"(?i)</?(?:html|body|p|div|br|hr|section|article|main|header|footer|nav|aside|li|ol|ul|h[1-6]|blockquote|pre|code|span|strong|b|em|i|a|font|small|sub|sup|ruby|rt|rp|img|figure|figcaption|center|u|s|table|tr|td|th)\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\n(?:[\t ]*\r?\n){2,}"#, with: "\n\n", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func segments(from raw: String) -> [NovelSegment] {
        guard raw.contains("<!--image-->"), let regex = imageMarkerRegex else {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [.text(trimmed)]
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        if matches.isEmpty {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [.text(trimmed)]
        }
        var result: [NovelSegment] = []
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                let slice = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !slice.isEmpty { result.append(.text(slice)) }
            }
            let urlString = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = URL(string: urlString), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                result.append(.image(url))
            }
            cursor = NSMaxRange(match.range)
        }
        if cursor < ns.length {
            let tail = ns.substring(from: cursor).trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { result.append(.text(tail)) }
        }
        return result
    }

    static func imageURLs(in raw: String) -> [URL] {
        var seen = Set<URL>()
        var urls: [URL] = []
        for segment in segments(from: raw) {
            if case let .image(url) = segment, seen.insert(url).inserted {
                urls.append(url)
            }
        }
        return urls
    }

    static func imageReferer(for url: URL) -> String {
        let abs = url.absoluteString.lowercased()
        if abs.contains("wenku8") || abs.contains("777743") { return "https://www.wenku8.cc/" }
        if abs.contains("sfacg") { return "https://m.sfacg.com/" }
        if abs.contains("esjzone") { return "https://www.esjzone.one/" }
        if abs.contains("lnovel") { return "https://lnovel.tw/" }
        if abs.contains("fanqie") || abs.contains("bytecdn") || abs.contains("byteimg") { return "https://fanqienovel.com/" }
        if let scheme = url.scheme, let host = url.host { return "\(scheme)://\(host)/" }
        return ""
    }

    private static func decodeEntitiesRepeatedly(_ raw: String) -> String {
        var text = raw
        for _ in 0..<3 where text.contains("&") {
            let decoded = MiniHTML.decodeEntities(text)
            if decoded == text { break }
            text = decoded
        }
        return text
    }

    private static func stripHTML(_ raw: String) -> String {
        var text = decodeEntitiesRepeatedly(raw)
        if text.contains("<") {
            text = text.replacingOccurrences(of: #"(?is)<!--.*?-->|<(script|style|head)\b[^>]*>.*?</\1\s*>"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"(?i)<(?:br|hr)\b[^>]*>|</(?:p|div|section|article|li|h[1-6]|tr|blockquote)\s*>"#, with: "\n", options: .regularExpression)
            // Only remove HTML elements. Comparisons and angle-bracketed names in prose are text.
            text = text.replacingOccurrences(of: #"(?i)</?(?:html|body|p|div|br|hr|section|article|main|header|footer|nav|aside|li|ol|ul|h[1-6]|blockquote|pre|code|span|strong|b|em|i|a|font|small|sub|sup|ruby|rt|rp|img|figure|figcaption|center|u|s|table|tr|td|th)\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, with: "", options: .regularExpression)
            text = text.replacingOccurrences(of: #"\n(?:[\t ]*\r?\n){2,}"#, with: "\n\n", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replaceImageTagsWithMarkers(in text: String, base: URL?) -> String {
        guard let imgRegex = try? NSRegularExpression(pattern: #"(?is)<img\b([^>]*)>"#),
              let attrRegex = try? NSRegularExpression(pattern: #"([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#) else {
            return text
        }
        let ns = text as NSString
        let matches = imgRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var output = ""
        var cursor = 0
        for match in matches {
            if match.range.location > cursor {
                output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            }
            let attrsString = ns.substring(with: match.range(at: 1))
            let ans = attrsString as NSString
            var attrs: [String: String] = [:]
            for am in attrRegex.matches(in: attrsString, range: NSRange(location: 0, length: ans.length)) {
                let key = ans.substring(with: am.range(at: 1)).lowercased()
                let valueRange = [2, 3, 4].first { am.range(at: $0).location != NSNotFound }
                if let valueRange {
                    attrs[key] = MiniHTML.decodeEntities(ans.substring(with: am.range(at: valueRange)))
                }
            }
            let isTrackingPixel = attrs["width"] == "1" && attrs["height"] == "1"
            let rawCandidate = ["data-original", "data-src", "file", "src"]
                .compactMap { attrs[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && !$0.lowercased().hasPrefix("data:") && !$0.lowercased().contains("pixel") }
            if !isTrackingPixel, let raw = rawCandidate, let resolved = resolveImageURL(raw, base: base) {
                output += "\n<!--image-->\(resolved.absoluteString)<!--image-->\n"
            }
            cursor = NSMaxRange(match.range)
        }
        if cursor < ns.length {
            output += ns.substring(from: cursor)
        }
        return output
    }

    private static func resolveImageURL(_ raw: String, base: URL?) -> URL? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//") { trimmed = "https:" + trimmed }
        if let abs = URL(string: trimmed), let scheme = abs.scheme?.lowercased(), ["http", "https"].contains(scheme), abs.host != nil {
            if let host = abs.host?.lowercased(), (host.contains("wenku8") || host.contains("777743")), trimmed.contains("picture") {
                trimmed = trimmed.replacingOccurrences(of: "http://", with: "https://")
                return URL(string: trimmed)
            }
            return abs
        }
        if let base, let resolved = URL(string: trimmed, relativeTo: base)?.absoluteURL,
           ["http", "https"].contains(resolved.scheme?.lowercased() ?? "") {
            return resolved
        }
        return nil
    }
}
