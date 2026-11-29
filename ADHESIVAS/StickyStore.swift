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
        PaperColor(key: "naranja", name: "Naranja", base: NSColor(srgbRed: 1.00, green: 0.80, blue: 0.52, alpha: 1)),
        PaperColor(key: "rosa", name: "Rosa", base: NSColor(srgbRed: 1.00, green: 0.73, blue: 0.82, alpha: 1)),
        PaperColor(key: "lila", name: "Lila", base: NSColor(srgbRed: 0.86, green: 0.78, blue: 0.98, alpha: 1)),
        PaperColor(key: "azul", name: "Azul", base: NSColor(srgbRed: 0.67, green: 0.87, blue: 0.98, alpha: 1)),
        PaperColor(key: "verde", name: "Verde", base: NSColor(srgbRed: 0.79, green: 0.95, blue: 0.62, alpha: 1)),
        PaperColor(key: "crema", name: "Crema", base: NSColor(srgbRed: 0.98, green: 0.95, blue: 0.88, alpha: 1)),
        PaperColor(key: "gris", name: "Gris oscuro", base: NSColor(srgbRed: 0.27, green: 0.28, blue: 0.30, alpha: 1)),
    ]

    static func named(_ key: String) -> PaperColor { all.first { $0.key == key } ?? all[0] }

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
