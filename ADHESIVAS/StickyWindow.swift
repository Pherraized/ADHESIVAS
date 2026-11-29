import AppKit

// MARK: Ventana

final class StickyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func performClose(_ sender: Any?) { (delegate as? StickyController)?.deleteAction() }
}

/// Márgenes transparentes alrededor del papel, para la sombra.
enum PaperInset {
    static let left: CGFloat = 12, right: CGFloat = 12, top: CGFloat = 8, bottom: CGFloat = 18
    static let bar: CGFloat = 26
}

// MARK: Controlador de una nota

final class StickyController: NSObject, NSWindowDelegate, NSTextViewDelegate {
    private(set) var sticky: Sticky
    let panel: StickyPanel
    private let paper: PaperView
    private let textView: PlaceholderTextView
    private let scroll: NSScrollView

    enum SyncState { case local, syncing, synced, error }
    private(set) var syncState: SyncState = .local { didSet { paper.toolbar.refresh() } }
    private(set) var lastSyncDate: Date?

    private(set) var syncInFlight = false
    private var dirtyWhileInFlight = false
    private var pendingSync: DispatchWorkItem?

    init(sticky: Sticky) {
        self.sticky = sticky
        panel = StickyPanel(contentRect: sticky.frame,
                            styleMask: [.borderless, .nonactivatingPanel, .resizable],
                            backing: .buffered, defer: false)
        paper = PaperView(frame: NSRect(origin: .zero, size: sticky.frame.size))
        scroll = NSScrollView()
        textView = PlaceholderTextView()
        super.init()

        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 170, height: 150)
        panel.delegate = self
        panel.contentView = paper
        panel.setFrame(Self.onScreen(sticky.frame), display: false)

        paper.autoresizingMask = [.width, .height]
        paper.controller = self

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.autoresizingMask = [.width, .height]

        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 2, height: 2)
        textView.delegate = self
        textView.string = sticky.text
        scroll.documentView = textView
        paper.addSubview(scroll, positioned: .below, relativeTo: nil)
        layoutText()
        applyStyle()
        applyLayer()
        syncState = sticky.noteID == nil ? .local : .synced
    }

    // MARK: Delante / detrás

    var isOnTop: Bool { sticky.onTop ?? true }

    private static let behindLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)

    private func applyLayer() {
        if isOnTop {
            panel.level = .floating
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        } else {
            panel.level = Self.behindLevel
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        }
        paper.toolbar.refresh()
    }

    func setOnTop(_ on: Bool) {
        sticky.onTop = on
        applyLayer()
        if on { panel.orderFrontRegardless() }
        persist()
    }

    @objc func toggleLayer() { setOnTop(!isOnTop) }

    /// Abre la nota en Notas, o sincroniza si todavía no existe allí.
    @objc func syncButtonAction() {
        if let nid = sticky.noteID, syncState == .synced { NotesSync.shared.show(noteID: nid) }
        else { scheduleSync(immediately: true) }
    }

    var syncTooltip: String {
        let place = "Notas › \(NotesSync.shared.accountName ?? "iCloud") › \(NotesSync.folderName)"
        switch syncState {
        case .local: return "Aún no está en Notas (se guarda al escribir)"
        case .syncing: return "Sincronizando con \(place)…"
        case .error: return "No se pudo sincronizar: \(NotesSync.shared.lastError ?? "error") · pulsa para reintentar"
        case .synced:
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            let when = lastSyncDate.map { " · \(f.string(from: $0))" } ?? ""
            return "Sincronizada en \(place)\(when) · pulsa para abrirla en Notas"
        }
    }

    /// La lista de Notas ha llegado bien: esta nota está al día.
    func markSyncedFromList() {
        if sticky.noteID != nil && !syncInFlight && pendingSync == nil {
            lastSyncDate = Date()
            syncState = .synced
        }
    }

    private static func onScreen(_ f: NSRect) -> NSRect {
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(f) }) { return f }
        let vf = NSScreen.main?.visibleFrame ?? .zero
        return NSRect(x: vf.maxX - f.width - 40, y: vf.maxY - f.height - 30, width: f.width, height: f.height)
    }

    func layoutText() {
        let b = paper.bounds
        scroll.frame = NSRect(x: PaperInset.left + 12,
                              y: PaperInset.bottom + 14,
                              width: b.width - PaperInset.left - PaperInset.right - 24,
                              height: b.height - PaperInset.top - PaperInset.bar - PaperInset.bottom - 14)
    }

    func show(focus: Bool) {
        if focus {
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 1
            }
            paper.showToolbar()
            NSApp.activate()
            panel.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
        } else {
            panel.orderFrontRegardless()
        }
    }

    func close() {
        pendingSync?.cancel()
        panel.orderOut(nil)
        panel.close()
    }

    func flush() {
        if pendingSync != nil { pendingSync?.cancel(); pendingSync = nil; performSync() }
    }

    // MARK: Estilo

    private func applyStyle() {
        let color = PaperColor.named(sticky.color)
        paper.color = color
        let font = StickyStyle.font(sticky.fontName, sticky.fontSize)
        let ps = NSMutableParagraphStyle()
        ps.lineSpacing = 2
        textView.font = font
        textView.textColor = color.ink
        textView.insertionPointColor = color.ink
        textView.defaultParagraphStyle = ps
        textView.typingAttributes = [.font: font, .foregroundColor: color.ink, .paragraphStyle: ps]
        if let storage = textView.textStorage {
            storage.setAttributes([.font: font, .foregroundColor: color.ink, .paragraphStyle: ps],
                                  range: NSRange(location: 0, length: storage.length))
        }
        textView.selectedTextAttributes = [.backgroundColor: color.ink.withAlphaComponent(0.18)]
        paper.needsDisplay = true
        paper.toolbar.tint(color.ink)
    }

    func setColor(_ key: String) { sticky.color = key; applyStyle(); persist() }
    func setFont(_ name: String) { sticky.fontName = name; applyStyle(); persist() }

    @objc func biggerFont() { sticky.fontSize = min(72, sticky.fontSize + 2); applyStyle(); persist() }
    @objc func smallerFont() { sticky.fontSize = max(10, sticky.fontSize - 2); applyStyle(); persist() }

    @objc func showFontPanel() {
        let fm = NSFontManager.shared
        fm.target = self
        fm.setSelectedFont(StickyStyle.font(sticky.fontName, sticky.fontSize), isMultiple: false)
        NSApp.activate()
        fm.orderFrontFontPanel(self)
    }

    @objc func changeFont(_ sender: Any?) {
        guard let fm = sender as? NSFontManager else { return }
        let f = fm.convert(StickyStyle.font(sticky.fontName, sticky.fontSize))
        sticky.fontName = f.fontName
        sticky.fontSize = f.pointSize
        applyStyle()
        persist()
    }

    func makeDefault() {
        StickyStyle.setDefaults(color: sticky.color, fontName: sticky.fontName, fontSize: sticky.fontSize, onTop: isOnTop)
    }

    // MARK: Acciones

    @objc func newAction() { AppDelegate.shared?.newSticky(focus: true) }

    @objc func deleteAction() {
        let isEmpty = StickyText.normalize(textView.string).isEmpty
        if !isEmpty {
            NSApp.activate()
            let a = NSAlert()
            a.messageText = "¿Eliminar esta nota?"
            a.informativeText = sticky.noteID != nil
                ? "También se moverá a «Eliminadas recientemente» en Notas."
                : "Esta nota no se ha guardado todavía en Notas."
            a.addButton(withTitle: "Eliminar")
            a.addButton(withTitle: "Cancelar")
            a.buttons.first?.hasDestructiveAction = true
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        AppDelegate.shared?.closeSticky(sticky.id, deleteInNotes: true)
    }

    // MARK: Texto y sincronización

    func textDidChange(_ notification: Notification) {
        sticky.text = textView.string
        persist()
        scheduleSync(immediately: false)
    }

    func scheduleSync(immediately: Bool) {
        pendingSync?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.pendingSync = nil; self?.performSync() }
        pendingSync = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediately ? 0 : 1.5), execute: w)
    }

    private func performSync() {
        let text = StickyText.normalize(sticky.text)
        if syncInFlight { dirtyWhileInFlight = true; return }
        if let nid = sticky.noteID {
            if text == StickyText.normalize(sticky.lastSynced ?? "") { return }
            syncInFlight = true
            syncState = .syncing
            NotesSync.shared.update(noteID: nid, text: text) { [weak self] ok in
                guard let self else { return }
                self.syncInFlight = false
                if ok { self.sticky.lastSynced = text; self.persist(); self.lastSyncDate = Date(); self.syncState = .synced }
                else { self.syncState = .error }
                self.afterSync()
            }
        } else {
            guard !text.isEmpty else { return }
            syncInFlight = true
            syncState = .syncing
            NotesSync.shared.create(text: text) { [weak self] id in
                guard let self else { return }
                self.syncInFlight = false
                if let id, !id.isEmpty {
                    self.sticky.noteID = id
                    self.sticky.lastSynced = text
                    self.persist()
                    self.lastSyncDate = Date()
                    self.syncState = .synced
                } else { self.syncState = .error }
                self.afterSync()
            }
        }
    }

    private func afterSync() {
        if dirtyWhileInFlight { dirtyWhileInFlight = false; performSync() }
    }

    /// Texto que llega de Notas. Si aquí no se ha tocado nada desde la última vez, manda Notas; si no, gana lo local.
    func receiveRemote(_ remoteText: String) {
        let r = StickyText.normalize(remoteText)
        let last = StickyText.normalize(sticky.lastSynced ?? "")
        guard r != last, !syncInFlight, pendingSync == nil else { return }
        let local = StickyText.normalize(textView.string)
        if local == last || local == r {
            let sel = textView.selectedRange()
            textView.string = r
            applyStyle()
            let len = (r as NSString).length
            textView.setSelectedRange(NSRange(location: min(sel.location, len), length: 0))
            sticky.text = r
            sticky.lastSynced = r
            persist()
        } else {
            scheduleSync(immediately: true)
        }
    }

    func persist() {
        sticky.frame = panel.frame
        StickyStore.shared.upsert(sticky)
    }

    // MARK: NSWindowDelegate

    func windowDidMove(_ notification: Notification) { persist() }
    func windowDidResize(_ notification: Notification) { layoutText(); persist() }

    // MARK: Menús

    func colorMenu() -> NSMenu {
        let m = NSMenu()
        for c in PaperColor.all {
            let item = NSMenuItem(title: c.name, action: #selector(colorPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.key
            item.image = Self.swatch(c.base)
            item.state = c.key == sticky.color ? .on : .off
            m.addItem(item)
        }
        m.addItem(.separator())
        let d = NSMenuItem(title: "Usar este estilo para notas nuevas", action: #selector(defaultPicked), keyEquivalent: "")
        d.target = self
        m.addItem(d)
        return m
    }

    func fontMenu() -> NSMenu {
        let m = NSMenu()
        for f in StickyStyle.fonts {
            let item = NSMenuItem(title: f.title, action: #selector(fontPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = f.name
            item.attributedTitle = NSAttributedString(string: f.title, attributes: [.font: StickyStyle.font(f.name, 14)])
            item.state = f.name == sticky.fontName ? .on : .off
            m.addItem(item)
        }
        m.addItem(.separator())
        let other = NSMenuItem(title: "Otra fuente…", action: #selector(showFontPanel), keyEquivalent: "t")
        other.target = self
        m.addItem(other)
        let big = NSMenuItem(title: "Más grande", action: #selector(biggerFont), keyEquivalent: "+")
        big.target = self
        m.addItem(big)
        let small = NSMenuItem(title: "Más pequeña", action: #selector(smallerFont), keyEquivalent: "-")
        small.target = self
        m.addItem(small)
        m.addItem(.separator())
        let d = NSMenuItem(title: "Usar este estilo para notas nuevas", action: #selector(defaultPicked), keyEquivalent: "")
        d.target = self
        m.addItem(d)
        return m
    }

    @objc private func colorPicked(_ sender: NSMenuItem) { if let k = sender.representedObject as? String { setColor(k) } }
    @objc private func fontPicked(_ sender: NSMenuItem) { if let k = sender.representedObject as? String { setFont(k) } }
    @objc private func defaultPicked() { makeDefault() }

    private static func swatch(_ c: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
            let p = NSBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), xRadius: 2, yRadius: 2)
            c.setFill(); p.fill()
            NSColor.black.withAlphaComponent(0.2).setStroke(); p.lineWidth = 0.5; p.stroke()
            return true
        }
    }
}

// MARK: Papel

final class PaperView: NSView {
    weak var controller: StickyController? { didSet { toolbar.controller = controller } }
    var color = PaperColor.all[0] { didSet { needsDisplay = true } }
    let toolbar = StickyToolbar()
    private let grip = ResizeGrip()
    private var tracking: NSTrackingArea?

    private static let grain: NSColor = {
        let size = 96
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            var g = SystemRandomNumberGenerator()
            for x in 0..<size { for y in 0..<size {
                let v = CGFloat(UInt8.random(in: 0...255, using: &g)) / 255
                NSColor(white: v, alpha: 0.045).setFill()
                NSRect(x: x, y: y, width: 1, height: 1).fill()
            } }
            return true
        }
        return NSColor(patternImage: img)
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(toolbar)
        addSubview(grip)
        toolbar.alphaValue = 0
        layoutChrome()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    var paperRect: NSRect {
        NSRect(x: PaperInset.left, y: PaperInset.bottom,
               width: bounds.width - PaperInset.left - PaperInset.right,
               height: bounds.height - PaperInset.top - PaperInset.bottom)
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        layoutChrome()
    }

    private func layoutChrome() {
        let p = paperRect
        toolbar.frame = NSRect(x: p.minX, y: p.maxY - PaperInset.bar, width: p.width, height: PaperInset.bar)
        grip.frame = NSRect(x: p.maxX - 26, y: p.minY - 4, width: 30, height: 30)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(t)
        tracking = t
    }

    func showToolbar() {
        fade(1)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            guard let self, let w = self.window else { return }
            if !NSMouseInRect(NSEvent.mouseLocation, w.frame, false) { self.fade(0) }
        }
    }

    override func mouseEntered(with event: NSEvent) { fade(1) }
    override func mouseExited(with event: NSEvent) { fade(0) }
    private func fade(_ a: CGFloat) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            toolbar.animator().alphaValue = a
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = paperRect
        let c = min(30, p.width * 0.13)
        let base = color.base

        let paperPath = NSBezierPath()
        paperPath.move(to: NSPoint(x: p.minX, y: p.maxY))
        paperPath.line(to: NSPoint(x: p.maxX, y: p.maxY))
        paperPath.line(to: NSPoint(x: p.maxX, y: p.minY + c))
        paperPath.curve(to: NSPoint(x: p.maxX - c, y: p.minY),
                        controlPoint1: NSPoint(x: p.maxX - c * 0.30, y: p.minY + c * 0.55),
                        controlPoint2: NSPoint(x: p.maxX - c * 0.55, y: p.minY + c * 0.25))
        paperPath.line(to: NSPoint(x: p.minX + 1, y: p.minY - 1.5))  // borde inferior algo levantado
        paperPath.close()

        // Sombras: una amplia (papel despegado abajo) y otra de contacto.
        NSGraphicsContext.saveGraphicsState()
        let wide = NSShadow()
        wide.shadowColor = NSColor.black.withAlphaComponent(0.30)
        wide.shadowOffset = NSSize(width: 0, height: -5)
        wide.shadowBlurRadius = 10
        wide.set()
        base.setFill()
        paperPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        let tight = NSShadow()
        tight.shadowColor = NSColor.black.withAlphaComponent(0.18)
        tight.shadowOffset = NSSize(width: 0, height: -1)
        tight.shadowBlurRadius = 1.5
        tight.set()
        base.setFill()
        paperPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Papel con degradado suave.
        NSGraphicsContext.saveGraphicsState()
        paperPath.addClip()
        let g = NSGradient(colors: [base.blended(withFraction: 0.12, of: .white) ?? base,
                                    base,
                                    base.blended(withFraction: 0.08, of: .black) ?? base])
        g?.draw(in: p.insetBy(dx: 0, dy: -2), angle: -75)

        // Franja adhesiva arriba.
        let stripH: CGFloat = 22
        let strip = NSRect(x: p.minX, y: p.maxY - stripH, width: p.width, height: stripH)
        NSGradient(colors: [base.blended(withFraction: 0.07, of: .black) ?? base,
                            base.withAlphaComponent(0)])?.draw(in: strip, angle: -90)
        NSColor.black.withAlphaComponent(0.05).setFill()
        NSRect(x: p.minX, y: p.maxY - stripH, width: p.width, height: 0.5).fill()

        // Grano del papel y luz en la esquina levantada.
        Self.grain.setFill()
        p.fill(using: .sourceOver)
        // Sombra suave donde el papel se despega (abajo a la derecha), sin bordes.
        NSGradient(colors: [NSColor.black.withAlphaComponent(0.09), NSColor.black.withAlphaComponent(0)])?
            .draw(fromCenter: NSPoint(x: p.maxX, y: p.minY), radius: 0,
                  toCenter: NSPoint(x: p.maxX, y: p.minY), radius: p.width * 0.75, options: [])
        NSGraphicsContext.restoreGraphicsState()

        // Esquina doblada (reverso del papel).
        let flap = NSBezierPath()
        flap.move(to: NSPoint(x: p.maxX, y: p.minY + c))
        flap.curve(to: NSPoint(x: p.maxX - c, y: p.minY),
                   controlPoint1: NSPoint(x: p.maxX - c * 0.30, y: p.minY + c * 0.55),
                   controlPoint2: NSPoint(x: p.maxX - c * 0.55, y: p.minY + c * 0.25))
        flap.curve(to: NSPoint(x: p.maxX, y: p.minY + c),
                   controlPoint1: NSPoint(x: p.maxX - c * 0.95, y: p.minY + c * 0.75),
                   controlPoint2: NSPoint(x: p.maxX - c * 0.55, y: p.minY + c * 1.05))
        flap.close()
        NSGraphicsContext.saveGraphicsState()
        let fs = NSShadow()
        fs.shadowColor = NSColor.black.withAlphaComponent(0.22)
        fs.shadowOffset = NSSize(width: -1.5, height: 1.5)
        fs.shadowBlurRadius = 3
        fs.set()
        (base.blended(withFraction: 0.1, of: .black) ?? base).setFill()
        flap.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        flap.addClip()
        NSGradient(colors: [base.blended(withFraction: 0.20, of: .black) ?? base,
                            base.blended(withFraction: 0.25, of: .white) ?? base])?
            .draw(in: NSRect(x: p.maxX - c, y: p.minY, width: c, height: c), angle: 135)
        NSGraphicsContext.restoreGraphicsState()
    }
}

// MARK: Barra superior (aparece al pasar el ratón; arrastrar mueve la nota)

/// Botón redondo dibujado a mano: el símbolo siempre centrado y con sus proporciones reales.
final class RoundToolButton: NSView {
    var symbol: String { didSet { needsDisplay = true } }
    var tint: NSColor = .black { didSet { needsDisplay = true } }
    var onClick: ((RoundToolButton) -> Void)?
    private var hovering = false { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }

    init(symbol: String, tip: String) {
        self.symbol = symbol
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        toolTip = tip
        setAccessibilityRole(.button)
        setAccessibilityLabel(tip)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hovering = true }
    override func mouseExited(with event: NSEvent) { hovering = false; pressed = false }
    override func mouseDown(with event: NSEvent) { pressed = true }
    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside { onClick?(self) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let d = min(bounds.width, bounds.height)
        let circle = NSRect(x: (bounds.width - d) / 2, y: (bounds.height - d) / 2, width: d, height: d).insetBy(dx: 0.5, dy: 0.5)
        let alpha: CGFloat = pressed ? 0.24 : (hovering ? 0.16 : 0.08)
        tint.withAlphaComponent(alpha).setFill()
        NSBezierPath(ovalIn: circle).fill()

        let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
            .applying(.init(paletteColors: [tint.withAlphaComponent(hovering ? 0.95 : 0.7)]))
        guard let img = NSImage(systemSymbolName: symbol, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(cfg) else { return }
        let sz = img.size
        img.draw(in: NSRect(x: circle.midX - sz.width / 2, y: circle.midY - sz.height / 2, width: sz.width, height: sz.height))
    }
}

final class StickyToolbar: NSView {
    weak var controller: StickyController? { didSet { refresh() } }
    private let close = RoundToolButton(symbol: "xmark", tip: "Eliminar nota")
    private let pinButton = RoundToolButton(symbol: "pin.fill", tip: "Delante de todo")
    private let color = RoundToolButton(symbol: "paintpalette", tip: "Color")
    private let font = RoundToolButton(symbol: "textformat", tip: "Tipografía")
    private let sync = RoundToolButton(symbol: "checkmark.icloud", tip: "Sincronización")
    private let add = RoundToolButton(symbol: "plus", tip: "Nota nueva (⌃⌥N)")
    private var all: [RoundToolButton] { [close, pinButton, color, font, sync, add] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        all.forEach(addSubview)
        close.onClick = { [weak self] _ in self?.controller?.deleteAction() }
        add.onClick = { [weak self] _ in self?.controller?.newAction() }
        pinButton.onClick = { [weak self] _ in self?.controller?.toggleLayer() }
        sync.onClick = { [weak self] _ in self?.controller?.syncButtonAction() }
        color.onClick = { [weak self] b in
            self?.controller?.colorMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: b)
        }
        font.onClick = { [weak self] b in
            self?.controller?.fontMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func tint(_ c: NSColor) { all.forEach { $0.tint = c } }

    /// Iconos que dependen del estado: chincheta (delante/detrás) y nube (sincronización).
    func refresh() {
        guard let c = controller else { return }
        pinButton.symbol = c.isOnTop ? "pin.fill" : "pin.slash"
        pinButton.toolTip = c.isOnTop ? "Delante de todas las apps · pulsa para ponerla detrás"
                                  : "Detrás de las apps · pulsa para ponerla delante"
        switch c.syncState {
        case .local: sync.symbol = "icloud.slash"
        case .syncing: sync.symbol = "arrow.triangle.2.circlepath.icloud"
        case .synced: sync.symbol = "checkmark.icloud"
        case .error: sync.symbol = "exclamationmark.icloud"
        }
        sync.toolTip = c.syncTooltip
    }

    /// Simétrica: ✕ 📌 a la izquierda, 🎨 Aa en el centro, ☁︎ ＋ a la derecha. Mismo tamaño y separación.
    override func layout() {
        super.layout()
        let s: CGFloat = 20, gap: CGFloat = 6, m: CGFloat = 8
        let y = (bounds.height - s) / 2
        close.frame = NSRect(x: m, y: y, width: s, height: s)
        pinButton.frame = NSRect(x: m + s + gap, y: y, width: s, height: s)
        add.frame = NSRect(x: bounds.maxX - m - s, y: y, width: s, height: s)
        sync.frame = NSRect(x: bounds.maxX - m - 2 * s - gap, y: y, width: s, height: s)
        color.frame = NSRect(x: bounds.midX - gap / 2 - s, y: y, width: s, height: s)
        font.frame = NSRect(x: bounds.midX + gap / 2, y: y, width: s, height: s)
    }

    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

// MARK: Esquina para redimensionar

final class ResizeGrip: NSView {
    private var startFrame = NSRect.zero
    private var startMouse = NSPoint.zero

    override func resetCursorRects() { addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all)) }

    override func mouseDown(with event: NSEvent) {
        startFrame = window?.frame ?? .zero
        startMouse = NSEvent.mouseLocation
    }

    override func mouseDragged(with event: NSEvent) {
        guard let w = window else { return }
        let m = NSEvent.mouseLocation
        let width = max(w.minSize.width, startFrame.width + (m.x - startMouse.x))
        let height = max(w.minSize.height, startFrame.height + (startMouse.y - m.y))
        w.setFrame(NSRect(x: startFrame.minX, y: startFrame.maxY - height, width: width, height: height), display: true)
    }
}

// MARK: Texto con indicación

final class PlaceholderTextView: NSTextView {
    var placeholder = "Escribe aquí…"
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let font else { return }
        let ink = (textColor ?? .black).withAlphaComponent(0.35)
        let origin = NSPoint(x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 5),
                             y: textContainerInset.height)
        (placeholder as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: ink])
    }
    override func didChangeText() { super.didChangeText(); needsDisplay = true }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return super.becomeFirstResponder() }
}
