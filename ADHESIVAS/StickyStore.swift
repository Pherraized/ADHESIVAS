import AppKit

struct Sticky: Codable {
    var id: UUID
    var noteID: String?
    var text: String
    var color: String
    var fontName: String
    var fontSize: CGFloat
    var frame: NSRect
    /// Último texto que coincidía con Notas (para saber quién ha cambiado qué).
    var lastSynced: String?
    /// true: delante de todas las ventanas (post-it). false: detrás de las apps, sobre el escritorio.
    var onTop: Bool?
    /// Carpeta de Notas donde se guarda (nil = carpeta por defecto).
    var folderID: String?
    var folderName: String?
    /// Categoría (etiqueta con nombre, emoji y color) para ver de un vistazo de qué va la nota.
    var categoryID: String?
    /// Archivos adjuntos. Los que añades aquí se copian en Application Support/ADHESIVAS/Adjuntos/<id de la nota>.
    var attachments: [StickyAttachment]?
    /// Adjuntos que has quitado y aún hay que quitar en Notas.
    var removedAttachments: [String]?
    /// Etiqueta de categoría que tiene ahora la nota en Notas («#MAKERS»), para saber si hay que actualizarla.
    var syncedCategoryTag: String?
}

/// La categoría viaja a Notas como última línea «#MAKERS» / «#LOCK-AND-STOCK» (en Notas no caben espacios).
/// En la adhesiva no se ve: se quita al leer y se pone al enviar. Cambiarla en el iPhone cambia la categoría.
enum CategoryTag {
    static func tag(_ c: StickyCategory) -> String {
        let words = c.name.uppercased().split(whereSeparator: { $0.isWhitespace })
        let clean = words.map { $0.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }.filter { !$0.isEmpty }
        return "#" + clean.joined(separator: "-")
    }
    static func tag(for id: String?) -> String? { StickyCategory.find(id).map(tag) }

    static func join(_ text: String, _ tag: String?) -> String {
        guard let tag else { return text }
        return text.isEmpty ? tag : text + "\n\n" + tag
    }

    /// Separa la etiqueta de una categoría conocida si es la última línea. Devuelve (texto, etiqueta, categoría).
    static func split(_ text: String) -> (String, String?, StickyCategory?) {
        var lines = text.components(separatedBy: "\n")
        guard let last = lines.last?.trimmingCharacters(in: .whitespaces), last.hasPrefix("#"),
              let c = StickyCategory.all.first(where: { tag($0).caseInsensitiveCompare(last) == .orderedSame }) else {
            return (text, nil, nil)
        }
        lines.removeLast()
        while let l = lines.last, l.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
        return (lines.joined(separator: "\n"), tag(c), c)
    }
}

struct StickyAttachment: Codable, Equatable {
    var name: String
    /// Ya está en Notas.
    var uploaded: Bool
    /// Hay copia en este Mac (false = solo está en Notas, p. ej. una foto añadida en el iPhone).
    var local: Bool
}

enum Attachments {
    static let root: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ADHESIVAS/Adjuntos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static func folder(_ sticky: UUID) -> URL { root.appendingPathComponent(sticky.uuidString, isDirectory: true) }
    static func url(_ sticky: UUID, _ name: String) -> URL { folder(sticky).appendingPathComponent(name) }

    /// Copia el archivo junto a la nota; si ya hay uno con ese nombre, le añade « 2», « 3»…
    static func importFile(_ src: URL, into sticky: UUID) -> String? {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder(sticky), withIntermediateDirectories: true)
        let base = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension
        var name = src.lastPathComponent, n = 2
        while fm.fileExists(atPath: url(sticky, name).path) {
            name = "\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)"); n += 1
        }
        do { try fm.copyItem(at: src, to: url(sticky, name)); return name } catch { return nil }
    }
}

/// Categoría: «🟢 MAKERS» en verde. Se guarda en este Mac (UserDefaults).
struct StickyCategory: Codable, Equatable {
    var id: String
    var name: String
    var emoji: String
    var color: String          // clave de PaperColor o «#RRGGBB»

    var title: String { emoji.isEmpty ? name : "\(emoji) \(name)" }

    static var all: [StickyCategory] {
        get {
            guard let d = UserDefaults.standard.data(forKey: "categories"),
                  let c = try? JSONDecoder().decode([StickyCategory].self, from: d) else { return [] }
            return c
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: "categories") }
    }
    static func find(_ id: String?) -> StickyCategory? { id.flatMap { i in all.first { $0.id == i } } }
}

enum StickyText {
    static func normalize(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
        while let last = t.last, last.isWhitespace { t.removeLast() }
        return t
    }
}

final class StickyStore {
    static let shared = StickyStore()
    private(set) var stickies: [Sticky] = []
    private var pendingSave: DispatchWorkItem?
    /// En modo captura (--snapshot) no se escribe nada en disco.
    var readOnly = false

    /// Se calcula una vez (antes se recalculaba, creando la carpeta, en cada guardado).
    private lazy var fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ADHESIVAS", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("notas.json")
    }()

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            stickies = try JSONDecoder().decode([Sticky].self, from: data)
        } catch {
            // Si no se puede leer, no lo machacamos en el siguiente guardado: se aparta una copia
            // («AAAAMMDD notas dañado HHmmss.json») para poder recuperar las notas a mano.
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd"
            let day = f.string(from: Date())
            f.dateFormat = "HHmmss"
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("\(day) notas dañado \(f.string(from: Date())).json")
            try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
    }

    func upsert(_ s: Sticky) {
        if let i = stickies.firstIndex(where: { $0.id == s.id }) { stickies[i] = s } else { stickies.append(s) }
        save()
    }

    func remove(_ id: UUID) {
        stickies.removeAll { $0.id == id }
        save()
    }

    func save() {
        pendingSave?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    func saveNow() {
        pendingSave?.cancel()
        guard !readOnly else { return }
        guard let data = try? JSONEncoder().encode(stickies) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

// MARK: Estilos

struct PaperColor {
    let key: String
    let name: String
    let base: NSColor

    static let all: [PaperColor] = [
        PaperColor(key: "amarillo", name: "Amarillo clásico", base: NSColor(srgbRed: 1.00, green: 0.95, blue: 0.53, alpha: 1)),
        PaperColor(key: "rojo", name: "Rojo", base: NSColor(srgbRed: 1.00, green: 0.60, blue: 0.56, alpha: 1)),
        PaperColor(key: "naranja", name: "Naranja", base: NSColor(srgbRed: 1.00, green: 0.80, blue: 0.52, alpha: 1)),
        PaperColor(key: "rosa", name: "Rosa", base: NSColor(srgbRed: 1.00, green: 0.73, blue: 0.82, alpha: 1)),
        PaperColor(key: "lila", name: "Lila", base: NSColor(srgbRed: 0.86, green: 0.78, blue: 0.98, alpha: 1)),
        PaperColor(key: "azul", name: "Azul", base: NSColor(srgbRed: 0.67, green: 0.87, blue: 0.98, alpha: 1)),
        PaperColor(key: "verde", name: "Verde", base: NSColor(srgbRed: 0.79, green: 0.95, blue: 0.62, alpha: 1)),
        PaperColor(key: "crema", name: "Crema", base: NSColor(srgbRed: 0.98, green: 0.95, blue: 0.88, alpha: 1)),
        PaperColor(key: "gris", name: "Gris oscuro", base: NSColor(srgbRed: 0.27, green: 0.28, blue: 0.30, alpha: 1)),
    ]

    /// Clave de la lista o color libre «#RRGGBB» (elegido con «Otro color…»).
    static func named(_ key: String) -> PaperColor {
        if let c = all.first(where: { $0.key == key }) { return c }
        if key.hasPrefix("#"), key.count == 7, let v = UInt32(key.dropFirst(), radix: 16) {
            let c = NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                            blue: CGFloat(v & 0xff) / 255, alpha: 1)
            return PaperColor(key: key, name: key, base: c)
        }
        return all[0]
    }

    static func hex(_ c: NSColor) -> String {
        let s = c.usingColorSpace(.sRGB) ?? c
        return String(format: "#%02X%02X%02X", Int(round(s.redComponent * 255)), Int(round(s.greenComponent * 255)), Int(round(s.blueComponent * 255)))
    }

    var isDark: Bool { (base.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.5 }
    var ink: NSColor {
        isDark ? NSColor(white: 0.95, alpha: 1)
               : NSColor(srgbRed: 0.20, green: 0.19, blue: 0.15, alpha: 1)
    }
}

enum StickyStyle {
    static let fonts: [(name: String, title: String)] = [
        ("Courier", "Courier (máquina de escribir)"),
        ("CourierNewPSMT", "Courier New"),
        ("Marker Felt", "Marker Felt (rotulador)"),
        ("Noteworthy-Light", "Noteworthy (a mano)"),
        ("ChalkboardSE-Regular", "Chalkboard (tiza)"),
        ("BradleyHandITCTT-Bold", "Bradley Hand (caligrafía)"),
        (".AppleSystemUIFont", "San Francisco (sistema)"),
        ("NewYork-Regular", "New York (serif)"),
        ("HelveticaNeue", "Helvetica Neue"),
        ("Menlo-Regular", "Menlo (monoespaciada)"),
    ]

    static func font(_ name: String, _ size: CGFloat) -> NSFont {
        if name == ".AppleSystemUIFont" { return .systemFont(ofSize: size) }
        if name == "NewYork-Regular" {
            if let d = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif),
               let f = NSFont(descriptor: d, size: size) { return f }
        }
        return NSFont(name: name, size: size) ?? .systemFont(ofSize: size)
    }

    static var defaults: (color: String, fontName: String, fontSize: CGFloat, onTop: Bool) {
        let u = UserDefaults.standard
        if !u.bool(forKey: "defaultsV12") {          // 1.3: Courier por defecto
            u.set(true, forKey: "defaultsV12")
            u.set("Courier", forKey: "defaultFont")
            u.set(16.0, forKey: "defaultFontSize")
        }
        let size = u.double(forKey: "defaultFontSize")
        return (u.string(forKey: "defaultColor") ?? "amarillo",
                u.string(forKey: "defaultFont") ?? "Courier",
                size > 0 ? CGFloat(size) : 16,
                u.object(forKey: "defaultOnTop") as? Bool ?? true)
    }

    /// Carpeta de Notas para las notas nuevas (nil = ADHESIVAS).
    static var defaultFolderID: String? {
        get { UserDefaults.standard.string(forKey: "defaultFolderID") }
        set { UserDefaults.standard.set(newValue, forKey: "defaultFolderID") }
    }

    static func setDefaults(color: String, fontName: String, fontSize: CGFloat, onTop: Bool) {
        let u = UserDefaults.standard
        u.set(color, forKey: "defaultColor")
        u.set(fontName, forKey: "defaultFont")
        u.set(Double(fontSize), forKey: "defaultFontSize")
        u.set(onTop, forKey: "defaultOnTop")
    }
}
