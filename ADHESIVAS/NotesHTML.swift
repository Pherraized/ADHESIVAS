import Foundation

/// Convierte entre el texto de una nota adhesiva y el HTML de la app Notas.
/// - Casillas: líneas que empiezan por «☐ » o «☑ » (viajan como texto).
/// - Tablas: líneas seguidas que empiezan por «|» → <table> de verdad en Notas, y al revés.
enum NotesHTML {
    static let unchecked: Character = "☐"
    static let checked: Character = "☑"

    // MARK: Texto → HTML

    static func fromText(_ text: String) -> String {
        let lines = StickyText.normalize(text).components(separatedBy: "\n")
        var out = ""
        var i = 0
        while i < lines.count {
            if isTableLine(lines[i]) {
                var rows: [[String]] = []
                while i < lines.count, isTableLine(lines[i]) {
                    if !isSeparatorLine(lines[i]) { rows.append(cells(of: lines[i])) }
                    i += 1
                }
                let cols = rows.map(\.count).max() ?? 1
                out += "<table>"
                for r in rows {
                    out += "<tr>"
                    for c in 0..<cols {
                        let v = c < r.count ? r[c] : ""
                        out += "<td>" + (v.isEmpty ? "<br>" : escape(v)) + "</td>"
                    }
                    out += "</tr>"
                }
                out += "</table>"
                continue
            }
            let line = lines[i]
            out += line.isEmpty ? "<div><br></div>" : "<div>\(escape(line))</div>"
            i += 1
        }
        return out
    }

    static func isTableLine(_ l: String) -> Bool { l.trimmingCharacters(in: .whitespaces).hasPrefix("|") }

    static func isSeparatorLine(_ l: String) -> Bool {
        let t = l.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|") && t.contains("-") && t.allSatisfy { "|-: ".contains($0) }
    }

    static func cells(of line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Filas alineadas: «| a   | bb |», con el ancho de cada columna igualado.
    static func formatTable(_ rows: [[String]]) -> [String] {
        let cols = rows.map(\.count).max() ?? 0
        guard cols > 0 else { return [] }
        var widths = Array(repeating: 1, count: cols)
        for r in rows { for (c, v) in r.enumerated() { widths[c] = max(widths[c], v.count) } }
        return rows.map { r in
            "| " + (0..<cols).map { c in
                let v = c < r.count ? r[c] : ""
                return v + String(repeating: " ", count: widths[c] - v.count)
            }.joined(separator: " | ") + " |"
        }
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: HTML → texto

    static func toText(_ html: String) -> String {
        var s = html.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        var tables: [String] = []

        // Tablas → filas «| a | b |» (se guardan aparte para que no las toque el resto).
        s = replace(s, #"<table\b[^>]*>(.*?)</table>"#) { m in
            let rows = matches(m[1], #"<tr\b[^>]*>(.*?)</tr>"#).map { row in
                matches(row[1], #"<t[dh]\b[^>]*>(.*?)</t[dh]>"#).map { inline($0[1]) }
            }
            tables.append(formatTable(rows).joined(separator: "\n"))
            return "\u{E000}\(tables.count - 1)\u{E001}"
        }
        s = s.replacingOccurrences(of: "</object><br></div>", with: "</object></div>")
        s = s.replacingOccurrences(of: #"<div[^>]*>\s*<br\s*/?>\s*</div>"#, with: "\n", options: .regularExpression)

        // Listas de Notas → viñetas (las casillas reales de Notas no se pueden leer: llegan como lista normal).
        s = replace(s, #"<li\b[^>]*>(.*?)</li>"#) { m in
            let t = inline(m[1])
            if let f = t.first, f == unchecked || f == checked { return t + "\n" }
            return "• " + t + "\n"
        }
        s = s.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"</(div|p|h[1-6]|ul|ol)>"#, with: "\n", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        s = decodeEntities(s)
        for (i, t) in tables.enumerated() { s = s.replacingOccurrences(of: "\u{E000}\(i)\u{E001}", with: t) }
        // Una línea vacía que solo venía del cierre de la lista o tabla, fuera.
        while s.contains("\n\n\n") { s = s.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return StickyText.normalize(s)
    }

    private static func inline(_ html: String) -> String {
        var t = html.replacingOccurrences(of: #"<br\s*/?>"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        t = decodeEntities(t).replacingOccurrences(of: "|", with: "/")
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeEntities(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
        t = replace(t, #"&#(x?)([0-9a-fA-F]+);"#) { m in
            let n = m[1].isEmpty ? UInt32(m[2]) : UInt32(m[2], radix: 16)
            return n.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) } ?? ""
        }
        return t.replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: Regex

    /// Las expresiones se compilan una vez (antes se recompilaban en cada nota y en cada sincronización).
    private static let regexLock = NSLock()
    nonisolated(unsafe) private static var regexCache: [String: NSRegularExpression] = [:]

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        regexLock.lock(); defer { regexLock.unlock() }
        if let r = regexCache[pattern] { return r }
        let r = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive])
        regexCache[pattern] = r
        return r
    }

    private static func matches(_ s: String, _ pattern: String) -> [[String]] {
        guard let re = regex(pattern) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    private static func replace(_ s: String, _ pattern: String, _ f: ([String]) -> String) -> String {
        guard let re = regex(pattern) else { return s }
        let ns = s as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let groups = (0..<m.numberOfRanges).map { i -> String in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
            out += f(groups)
            last = m.range.location + m.range.length
        }
        out += ns.substring(from: last)
        return out
    }
}
