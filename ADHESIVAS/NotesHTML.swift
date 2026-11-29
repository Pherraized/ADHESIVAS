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
            if let (level, rest) = heading(line) {
                out += "<div><h\(level)>\(inlineHTML(rest))</h\(level)></div>"
            } else {
                out += line.isEmpty ? "<div><br></div>" : "<div>\(inlineHTML(line))</div>"
            }
            i += 1
        }
        return out
    }

    // MARK: Formato mínimo (como Markdown): «# Título», «## Encabezado», **negrita**, *cursiva*
    // (Notas guarda un subtítulo igual que una negrita: por eso no hay «###».)

    static let boldPattern = #"\*\*(?=\S)(.+?)(?<=\S)\*\*"#
    static let italicPattern = #"(?<![*\w])\*(?=[^\s*])(.+?)(?<=[^\s*])\*(?![*\w])"#

    /// «## Algo» → (2, «Algo»).
    static func heading(_ line: String) -> (Int, String)? {
        var n = 0
        for ch in line { if ch == "#" { n += 1 } else { break } }
        guard (1...2).contains(n), line.dropFirst(n).first == " " else { return nil }
        let rest = String(line.dropFirst(n + 1))
        return rest.trimmingCharacters(in: .whitespaces).isEmpty ? nil : (n, rest)
    }

    private static func inlineHTML(_ line: String) -> String {
        var t = escape(line)
        t = replace(t, boldPattern) { "<b>\($0[1])</b>" }
        t = replace(t, italicPattern) { "<i>\($0[1])</i>" }
        return t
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
        // Notas pone siempre un salto tras una tabla (y no guarda una línea en blanco detrás): uno solo.
        s = s.replacingOccurrences(of: #"</object>(\s*<span[^>]*>)?\s*<br\s*/?>\s*(</span>)?\s*</div>"#, with: "</object></div>", options: .regularExpression)
        // Cada línea de Notas (<div>): negrita, cursiva y títulos (Notas guarda los títulos como negrita grande).
        s = replace(s, #"<div\b[^>]*>(.*?)</div>"#) { formatLine($0[1]) + "</div>" }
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

    /// Una línea de Notas → texto con marcas. Los títulos se reconocen por <h1>/<h2> o por ser toda la línea
    /// negrita y grande (≥ 15 px título, ≥ 11 px encabezado): así es como los guarda Notas.
    private static func formatLine(_ html: String) -> String {
        struct Seg { var text: String; var b: Bool; var i: Bool; var size: Double }
        var segs: [Seg] = []
        var bold = 0, ital = 0, heading = 0
        var sizes: [Double?] = []
        for tok in matches(html, #"<[^>]+>|[^<]+"#).map({ $0[0] }) {
            guard tok.hasPrefix("<") else {
                segs.append(Seg(text: tok, b: bold > 0, i: ital > 0, size: sizes.compactMap { $0 }.last ?? 0))
                continue
            }
            let lower = tok.lowercased()
            let closing = lower.hasPrefix("</")
            let name = String(lower.dropFirst(closing ? 2 : 1).prefix { $0.isLetter || $0.isNumber })
            switch name {
            case "b", "strong": bold = max(0, bold + (closing ? -1 : 1))
            case "i", "em": ital = max(0, ital + (closing ? -1 : 1))
            case "h1", "h2", "h3", "h4", "h5", "h6": if !closing { heading = Int(name.dropFirst()) ?? 0 }
            case "span", "font":
                if closing { _ = sizes.popLast() }
                else { sizes.append(matches(lower, #"font-size:\s*([0-9.]+)px"#).first.flatMap { Double($0[1]) }) }
            case "br": segs.append(Seg(text: "\n", b: false, i: false, size: 0))
            default: break
            }
        }
        while segs.last?.text == "\n" { segs.removeLast() }
        let blank: (Seg) -> Bool = { decodeEntities($0.text).trimmingCharacters(in: .whitespaces).isEmpty }
        let visible = segs.filter { $0.text != "\n" && !blank($0) }
        let plain = segs.map(\.text).joined().trimmingCharacters(in: .whitespaces)
        if heading == 0, !visible.isEmpty, visible.allSatisfy(\.b), !segs.contains(where: { $0.text == "\n" }) {
            let big = visible.map(\.size).max() ?? 0
            if big >= 15 { heading = 1 } else if big >= 11 { heading = 2 }
        }
        if heading == 1 || heading == 2 { return String(repeating: "#", count: heading) + " " + plain }
        if heading >= 3 { return "**" + plain + "**" }          // subtítulo de Notas = negrita
        // Tramos seguidos con el mismo estilo se juntan («**PRUEBA 🟢**», no «**PRUEBA** **🟢**»).
        var merged: [Seg] = []
        for g in segs {
            if let l = merged.last, l.text != "\n", g.text != "\n", (l.b == g.b && l.i == g.i) || blank(g) {
                merged[merged.count - 1].text += g.text
            } else { merged.append(g) }
        }
        return merged.map { g in
            let mark = (g.b ? "**" : "") + (g.i ? "*" : "")
            guard !mark.isEmpty, !blank(g) else { return g.text }
            let lead = String(g.text.prefix { $0 == " " }), trail = String(g.text.reversed().prefix { $0 == " " })
            return lead + mark + g.text.trimmingCharacters(in: .whitespaces) + String(mark.reversed()) + trail
        }.joined()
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

    static func replace(_ s: String, _ pattern: String, _ f: ([String]) -> String) -> String {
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
