import AppKit

// MARK: Emojis rápidos

enum Emojis {
    static let quick: [String] = [
        "✅", "❗️", "⚠️", "⭐️", "🔥", "💡", "📌", "📎",
        "🔴", "🟠", "🟡", "🟢", "🔵", "🟣", "⚫️", "⚪️",
        "📅", "⏰", "📞", "✉️", "💰", "🛒", "🎬", "📷",
        "🚗", "✈️", "🏠", "💼", "🎉", "❤️", "👍", "👀",
    ]

    /// Menú con una cuadrícula de emojis y «Más emojis y símbolos…» (el selector de macOS).
    static func menu(onPick: @escaping (String) -> Void) -> NSMenu {
        let m = NSMenu()
        let item = NSMenuItem()
        let grid = EmojiGrid(onPick: { e in m.cancelTracking(); onPick(e) })
        item.view = grid
        m.addItem(item)
        m.addItem(.separator())
        let more = ClosureMenuItem(title: "Más emojis y símbolos…  ⌃⌘Espacio") { NSApp.orderFrontCharacterPalette(nil) }
        m.addItem(more)
        return m
    }
}

final class EmojiGrid: NSView {
    private let onPick: (String) -> Void
    private static let cols = 8, cell: CGFloat = 30

    init(onPick: @escaping (String) -> Void) {
        self.onPick = onPick
        let rows = (Emojis.quick.count + Self.cols - 1) / Self.cols
        super.init(frame: NSRect(x: 0, y: 0, width: CGFloat(Self.cols) * Self.cell + 16, height: CGFloat(rows) * Self.cell + 8))
        for (i, e) in Emojis.quick.enumerated() {
            let b = NSButton(title: e, target: self, action: #selector(pick(_:)))
            b.isBordered = false
            b.font = .systemFont(ofSize: 18)
            let r = i / Self.cols, c = i % Self.cols
            b.frame = NSRect(x: 8 + CGFloat(c) * Self.cell, y: bounds.height - 4 - CGFloat(r + 1) * Self.cell,
                             width: Self.cell, height: Self.cell)
            addSubview(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func pick(_ b: NSButton) { onPick(b.title) }
}

/// Elemento de menú que ejecuta un cierre (para menús hechos al vuelo).
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void
    init(title: String, state: NSControl.StateValue = .off, image: NSImage? = nil, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        self.state = state
        self.image = image
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { handler() }
}

// MARK: Categorías

enum CategoryUI {
    static func swatch(_ c: NSColor, size: CGFloat = 14) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { r in
            let p = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            c.setFill(); p.fill()
            NSColor.black.withAlphaComponent(0.2).setStroke(); p.lineWidth = 0.5; p.stroke()
            return true
        }
    }

    /// Ventana para crear o editar una categoría: emoji, nombre y color.
    static func edit(_ existing: StickyCategory?) -> StickyCategory? {
        NSApp.activate()
        let a = NSAlert()
        a.messageText = existing == nil ? "Nueva categoría" : "Editar categoría"
        a.informativeText = "Un nombre corto y un color, para ver de un vistazo de qué va cada nota (por ejemplo 🟢 MAKERS en verde)."
        a.addButton(withTitle: existing == nil ? "Crear" : "Guardar")
        a.addButton(withTitle: "Cancelar")

        let emoji = NSPopUpButton(frame: .zero, pullsDown: false)
        emoji.addItem(withTitle: "Sin emoji")
        Emojis.quick.forEach { emoji.addItem(withTitle: $0) }
        if let e = existing?.emoji, !e.isEmpty {
            if emoji.item(withTitle: e) == nil { emoji.addItem(withTitle: e) }
            emoji.selectItem(withTitle: e)
        }
        let name = NSTextField(string: existing?.name ?? "")
        name.placeholderString = "Nombre (p. ej. MAKERS)"
        let well = NSColorWell(style: .default)
        well.color = PaperColor.named(existing?.color ?? "verde").base
        let palette = NSPopUpButton(frame: .zero, pullsDown: true)
        palette.addItem(withTitle: "Colores")
        for c in PaperColor.all {
            let it = ClosureMenuItem(title: c.name, image: swatch(c.base)) { well.color = c.base }
            palette.menu?.addItem(it)
        }

        let row1 = NSStackView(views: [emoji, name]); row1.spacing = 8
        let row2 = NSStackView(views: [well, palette]); row2.spacing = 8
        let stack = NSStackView(views: [row1, row2])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        name.widthAnchor.constraint(equalToConstant: 190).isActive = true
        well.widthAnchor.constraint(equalToConstant: 44).isActive = true
        stack.frame = NSRect(x: 0, y: 0, width: 300, height: 64)
        a.accessoryView = stack
        a.window.initialFirstResponder = name
        defer { NSColorPanel.shared.orderOut(nil) }
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let n = name.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        let e = emoji.indexOfSelectedItem == 0 ? "" : (emoji.titleOfSelectedItem ?? "")
        // Si el color coincide con uno de la lista, se guarda por nombre.
        let hex = PaperColor.hex(well.color)
        let key = PaperColor.all.first { PaperColor.hex($0.base) == hex }?.key ?? hex
        return StickyCategory(id: existing?.id ?? UUID().uuidString, name: n, emoji: e, color: key)
    }

    /// Submenú de categorías: elegir una, quitarla, crear y editar.
    static func menu(selected: String?, onPick: @escaping (StickyCategory?) -> Void) -> NSMenu {
        let m = NSMenu()
        let cats = StickyCategory.all
        for c in cats {
            m.addItem(ClosureMenuItem(title: c.title, state: c.id == selected ? .on : .off,
                                      image: swatch(PaperColor.named(c.color).base)) { onPick(c) })
        }
        if !cats.isEmpty {
            m.addItem(ClosureMenuItem(title: "Sin categoría", state: selected == nil ? .on : .off) { onPick(nil) })
        }
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: "Nueva categoría…") {
            guard let c = edit(nil) else { return }
            StickyCategory.all.append(c)
            onPick(c)
        })
        if !cats.isEmpty {
            let editItem = NSMenuItem(title: "Editar categorías", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for c in cats {
                let it = NSMenuItem(title: c.title, action: nil, keyEquivalent: "")
                it.image = swatch(PaperColor.named(c.color).base)
                let s2 = NSMenu()
                s2.addItem(ClosureMenuItem(title: "Cambiar nombre, emoji o color…") {
                    guard let n = edit(c) else { return }
                    var all = StickyCategory.all
                    if let i = all.firstIndex(where: { $0.id == c.id }) { all[i] = n }
                    StickyCategory.all = all
                    AppDelegate.shared?.categoriesChanged(colorOf: n)
                })
                s2.addItem(ClosureMenuItem(title: "Eliminar categoría (las notas se quedan)") {
                    StickyCategory.all.removeAll { $0.id == c.id }
                    AppDelegate.shared?.categoriesChanged(colorOf: nil)
                })
                it.submenu = s2
                sub.addItem(it)
            }
            editItem.submenu = sub
            m.addItem(editItem)
        }
        return m
    }
}

// MARK: Barra de adjuntos (abajo en la nota)

final class AttachmentBar: NSView {
    var onOpen: ((String) -> Void)?
    var onReveal: ((String) -> Void)?
    var onRemove: ((String) -> Void)?
    var tint: NSColor = .black { didSet { rebuild() } }
    private(set) var items: [StickyAttachment] = []

    func set(_ items: [StickyAttachment]) {
        guard items != self.items else { return }
        self.items = items
        rebuild()
    }

    private func rebuild() {
        subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 0
        for (i, a) in items.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(open(_:)))
            b.isBordered = false
            b.tag = i
            let pending = a.uploaded ? "" : " ↑"
            b.attributedTitle = NSAttributedString(string: "📎 " + a.name + pending, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium),
                .foregroundColor: tint.withAlphaComponent(0.8)])
            b.toolTip = a.local ? "\(a.name) · clic para abrir · clic derecho para más opciones"
                                : "\(a.name) · está en Notas: clic para abrirla allí"
            b.wantsLayer = true
            b.layer?.cornerRadius = 9
            b.layer?.backgroundColor = tint.withAlphaComponent(0.08).cgColor
            b.sizeToFit()
            let w = min(b.frame.width + 14, 170)
            b.frame = NSRect(x: x, y: 0, width: w, height: 18)
            b.lineBreakMode = .byTruncatingMiddle
            let m = NSMenu()
            m.addItem(ClosureMenuItem(title: "Abrir") { [weak self] in self?.onOpen?(a.name) })
            if a.local { m.addItem(ClosureMenuItem(title: "Mostrar en el Finder") { [weak self] in self?.onReveal?(a.name) }) }
            m.addItem(.separator())
            m.addItem(ClosureMenuItem(title: "Quitar de la nota") { [weak self] in self?.onRemove?(a.name) })
            b.menu = m
            addSubview(b)
            x += w + 4
        }
    }

    @objc private func open(_ b: NSButton) {
        guard b.tag < items.count else { return }
        onOpen?(items[b.tag].name)
    }
}
