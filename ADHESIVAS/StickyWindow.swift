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
    private let textView: NSTextView
    private let scroll: NSScrollView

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
        textView = NSTextView()
        super.init()

        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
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
            panel.makeKeyAndOrderFront(nil)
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
        StickyStyle.setDefaults(color: sticky.color, fontName: sticky.fontName, fontSize: sticky.fontSize)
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
            NotesSync.shared.update(noteID: nid, text: text) { [weak self] ok in
                guard let self else { return }
                self.syncInFlight = false
                if ok { self.sticky.lastSynced = text; self.persist() }
                self.afterSync()
            }
        } else {
            guard !text.isEmpty else { return }
            syncInFlight = true
            NotesSync.shared.create(text: text) { [weak self] id in
                guard let self else { return }
                self.syncInFlight = false
                if let id, !id.isEmpty {
                    self.sticky.noteID = id
                    self.sticky.lastSynced = text
                    self.persist()
                }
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
        let lift = NSGradient(colors: [NSColor.black.withAlphaComponent(0.0), NSColor.black.withAlphaComponent(0.07)])
        lift?.draw(in: NSRect(x: p.midX, y: p.minY - 2, width: p.width / 2, height: p.height * 0.35), angle: -45)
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

final class StickyToolbar: NSView {
    weak var controller: StickyController?
    private var buttons: [NSButton] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        let specs: [(String, String, Selector)] = [
            ("paintpalette", "Color", #selector(colorTapped(_:))),
            ("textformat", "Tipografía", #selector(fontTapped(_:))),
            ("plus", "Nota nueva", #selector(newTapped)),
            ("xmark", "Eliminar", #selector(closeTapped)),
        ]
        for (symbol, tip, sel) in specs {
            let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip)!, target: self, action: sel)
            b.isBordered = false
            b.toolTip = tip
            b.imageScaling = .scaleProportionallyDown
            b.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            addSubview(b)
            buttons.append(b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func tint(_ c: NSColor) { buttons.forEach { $0.contentTintColor = c.withAlphaComponent(0.6) } }

    override func layout() {
        super.layout()
        var x = bounds.maxX - 8
        for b in buttons.reversed() {
            x -= 20
            b.frame = NSRect(x: x, y: (bounds.height - 18) / 2, width: 18, height: 18)
            x -= 4
        }
    }

    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }

    @objc private func colorTapped(_ sender: NSButton) {
        controller?.colorMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: sender)
    }
    @objc private func fontTapped(_ sender: NSButton) {
        controller?.fontMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: sender)
    }
    @objc private func newTapped() { controller?.newAction() }
    @objc private func closeTapped() { controller?.deleteAction() }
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
