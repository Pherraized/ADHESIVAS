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
    private let attachBar = AttachmentBar()

    enum SyncState { case local, syncing, synced, error }
    private(set) var syncState: SyncState = .local { didSet { paper.toolbar.refresh() } }
    private(set) var lastSyncDate: Date?

    private(set) var syncInFlight = false
    private var dirtyWhileInFlight = false
    private var pendingSync: DispatchWorkItem?
    /// Lecturas seguidas de Notas en las que esta nota no ha aparecido.
    var missedInNotes = 0
    /// La has eliminado mientras se creaba en Notas: en cuanto Notas devuelva su id, se borra allí.
    var discardWhenCreated = false
    /// Fecha de modificación en Notas de lo último leído (solo en memoria: al arrancar se lee todo una vez).
    var remoteModified: Double?
    /// Último texto de Notas del que ya se guardó copia por conflicto (para no repetirla en cada lectura).
    private var lastConflictCopy: String?

    /// Hay cambios escritos que aún no han salido hacia Notas (se está esperando a que dejes de teclear).
    var hasPendingEdits: Bool { pendingSync != nil }

    /// Hay algo que subir a Notas y no hay nada en marcha: una nota nueva con texto, o un cambio que no llegó.
    var needsPush: Bool {
        guard !syncInFlight, pendingSync == nil else { return false }
        let t = StickyText.normalize(sticky.text)
        if sticky.noteID == nil { return !t.isEmpty || !pendingUploads.isEmpty }
        return t != StickyText.normalize(sticky.lastSynced ?? "") || !pendingUploads.isEmpty || !(sticky.removedAttachments ?? []).isEmpty
            || CategoryTag.tag(for: sticky.categoryID) != sticky.syncedCategoryTag
    }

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
        panel.minSize = NSSize(width: 250, height: 150)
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
        textView.setAccessibilityLabel("Nota adhesiva")
        textView.string = sticky.text
        scroll.documentView = textView
        paper.addSubview(scroll, positioned: .below, relativeTo: nil)
        paper.addSubview(attachBar)
        attachBar.onOpen = { [weak self] in self?.openAttachment($0) }
        attachBar.onReveal = { [weak self] in self?.revealAttachment($0) }
        attachBar.onRemove = { [weak self] in self?.removeAttachment($0) }
        textView.onDropFiles = { [weak self] in self?.addFiles($0) }
        textView.extraMenu = { [weak self] in
            guard let self else { return [] }
            let cat = NSMenuItem(title: StickyCategory.find(self.sticky.categoryID).map { "Categoría: \($0.title)" } ?? "Categoría", action: nil, keyEquivalent: "")
            cat.submenu = self.categoryMenu()
            let col = NSMenuItem(title: "Color", action: nil, keyEquivalent: "")
            col.submenu = self.colorMenu()
            return [cat, col]
        }
        attachBar.set(sticky.attachments ?? [])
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

    // MARK: Carpeta de Notas

    /// Carpeta donde está (o estará) la nota.
    var targetFolderID: String? { sticky.folderID ?? StickyStyle.defaultFolderID }

    var folderPath: String {
        NotesSync.shared.path(of: targetFolderID) ?? sticky.folderName ?? NotesSync.folderName
    }

    func syncMenu() -> NSMenu {
        NotesSync.shared.refreshFolders()          // para la próxima vez, por si has creado carpetas
        let m = NSMenu()
        let st = NSMenuItem(title: syncTooltip, action: nil, keyEquivalent: "")
        st.isEnabled = false
        m.addItem(st)
        m.addItem(.separator())
        if sticky.noteID != nil {
            let o = NSMenuItem(title: "Abrir en Notas", action: #selector(openInNotes), keyEquivalent: "")
            o.target = self
            m.addItem(o)
        }
        let sy = NSMenuItem(title: "Sincronizar ahora", action: #selector(syncNowAction), keyEquivalent: "")
        sy.target = self
        m.addItem(sy)
        m.addItem(.separator())
        let save = NSMenuItem(title: "Guardar en", action: nil, keyEquivalent: "")
        save.submenu = FolderMenu.build(selected: targetFolderID, target: self, action: #selector(folderPicked(_:)))
        m.addItem(save)
        let def = NSMenuItem(title: "Usar esta carpeta para notas nuevas", action: #selector(useFolderAsDefault), keyEquivalent: "")
        def.target = self
        m.addItem(def)
        return m
    }

    @objc func openInNotes() { if let nid = sticky.noteID { NotesSync.shared.show(noteID: nid) } }
    @objc func syncNowAction() { scheduleSync(immediately: true); AppDelegate.shared?.syncNow() }
    @objc func useFolderAsDefault() { StickyStyle.defaultFolderID = targetFolderID }

    @objc func folderPicked(_ sender: NSMenuItem) {
        guard let fid = sender.representedObject as? String else { return }
        sticky.folderID = fid
        sticky.folderName = NotesSync.shared.path(of: fid)
        persist()
        if let nid = sticky.noteID {
            syncState = .syncing
            NotesSync.shared.move(noteID: nid, toFolder: fid) { [weak self] ok in
                guard let self else { return }
                if ok { self.lastSyncDate = Date() }
                self.syncState = ok ? .synced : .error
            }
        } else {
            paper.toolbar.refresh()
            scheduleSync(immediately: true)
        }
    }

    /// Notas dice dónde está la nota (por si la has movido allí).
    func updateFolder(id: String, name: String) {
        guard sticky.folderID != id else { return }
        sticky.folderID = id
        sticky.folderName = NotesSync.shared.path(of: id) ?? name
        persist()
        paper.toolbar.refresh()
    }

    private static let hourFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm"; return f }()

    var syncTooltip: String {
        let place = "Notas › \(NotesSync.shared.accountName ?? "iCloud") › \(folderPath)"
        switch syncState {
        case .local: return "Aún no está en Notas (se guarda al escribir)"
        case .syncing: return "Sincronizando con \(place)…"
        case .error: return "No se pudo sincronizar: \(NotesSync.shared.lastError ?? "error") · pulsa para reintentar"
        case .synced:
            let when = lastSyncDate.map { " · \(Self.hourFormat.string(from: $0))" } ?? ""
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
        let hasAtt = !(sticky.attachments ?? []).isEmpty
        let barH: CGFloat = hasAtt ? 24 : 0
        let w = b.width - PaperInset.left - PaperInset.right - 24
        attachBar.isHidden = !hasAtt
        // Fila de adjuntos abajo, dejando sitio a la esquina doblada.
        attachBar.frame = NSRect(x: PaperInset.left + 12, y: PaperInset.bottom + 10, width: w - 26, height: 18)
        scroll.frame = NSRect(x: PaperInset.left + 12,
                              y: PaperInset.bottom + 14 + barH,
                              width: w,
                              height: b.height - PaperInset.top - PaperInset.bar - PaperInset.bottom - 14 - barH)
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

    private func baseAttributes() -> [NSAttributedString.Key: Any] {
        let color = PaperColor.named(sticky.color)
        let ps = NSMutableParagraphStyle()
        ps.lineSpacing = 2
        return [.font: StickyStyle.font(sticky.fontName, sticky.fontSize), .foregroundColor: color.ink, .paragraphStyle: ps]
    }

    private func applyStyle() {
        let color = PaperColor.named(sticky.color)
        paper.color = color
        let base = baseAttributes()
        textView.font = base[.font] as? NSFont
        textView.textColor = color.ink
        textView.insertionPointColor = color.ink
        textView.defaultParagraphStyle = base[.paragraphStyle] as? NSParagraphStyle
        textView.typingAttributes = base
        textView.selectedTextAttributes = [.backgroundColor: color.ink.withAlphaComponent(0.18)]
        decorate()
        paper.needsDisplay = true
        paper.toolbar.tint(color.ink)
        attachBar.tint = color.ink
        paper.setCategory(StickyCategory.find(sticky.categoryID)?.title, ink: color.ink)
    }

    /// Casillas marcadas tachadas y tablas en letra de ancho fijo con las «|» suaves.
    /// Con `range`, solo los párrafos tocados (al escribir); sin él, toda la nota (al cambiar estilo o texto de Notas).
    func decorate(_ range: NSRange? = nil) {
        guard let storage = textView.textStorage, !textView.hasMarkedText() else { return }
        let ink = PaperColor.named(sticky.color).ink
        let base = baseAttributes()
        let mono = StickyStyle.font("Courier", sticky.fontSize)
        let ns = storage.string as NSString
        var area = NSRange(location: 0, length: ns.length)
        if let range {
            let loc = min(range.location, ns.length)
            area = ns.paragraphRange(for: NSRange(location: loc, length: min(range.length, ns.length - loc)))
        }
        storage.beginEditing()
        storage.setAttributes(base, range: area)
        var loc = area.location
        while loc < NSMaxRange(area) {
            let lr = ns.lineRange(for: NSRange(location: loc, length: 0))
            let line = ns.substring(with: lr)
            if let f = line.first, f == NotesHTML.checked || f == NotesHTML.unchecked {
                storage.addAttribute(.foregroundColor, value: ink.withAlphaComponent(0.75), range: NSRange(location: lr.location, length: 1))
                if f == NotesHTML.checked && lr.length > 2 {
                    storage.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                           .foregroundColor: ink.withAlphaComponent(0.45)],
                                          range: NSRange(location: lr.location + 2, length: lr.length - 2))
                }
                formatInline(storage, ns, lr, base, ink)
            } else if NotesHTML.isTableLine(line) {
                storage.addAttribute(.font, value: mono, range: lr)
                for i in 0..<lr.length where ns.character(at: lr.location + i) == 124 { // «|»
                    storage.addAttribute(.foregroundColor, value: ink.withAlphaComponent(0.3), range: NSRange(location: lr.location + i, length: 1))
                }
            } else if let (level, _) = NotesHTML.heading(line.trimmingCharacters(in: .newlines)) {
                let size = sticky.fontSize * [1.5, 1.25][level - 1]
                let f = NSFontManager.shared.convert(StickyStyle.font(sticky.fontName, size), toHaveTrait: .boldFontMask)
                storage.addAttribute(.font, value: f, range: lr)
                formatInline(storage, ns, lr, base, ink)
                storage.addAttributes(Self.hiddenMark, range: NSRange(location: lr.location, length: level + 1))
            } else {
                formatInline(storage, ns, lr, base, ink)
            }
            loc = NSMaxRange(lr)
        }
        storage.endEditing()
        textView.typingAttributes = base
    }

    /// Las marcas de formato («**», «*», «# ») no se ven: ocupan casi nada y son transparentes.
    private static let hiddenMark: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 0.5), .foregroundColor: NSColor.clear]

    private static let boldRE = try! NSRegularExpression(pattern: NotesHTML.boldPattern)
    private static let italicRE = try! NSRegularExpression(pattern: NotesHTML.italicPattern)

    /// **negrita** y *cursiva* dentro de una línea: el texto con su estilo y las marcas en tono suave.
    private func formatInline(_ storage: NSTextStorage, _ ns: NSString, _ lr: NSRange, _ base: [NSAttributedString.Key: Any], _ ink: NSColor) {
        let line = ns.substring(with: lr)
        guard line.contains("*") else { return }
        let fm = NSFontManager.shared
        for (re, mark, trait) in [(Self.boldRE, 2, NSFontTraitMask.boldFontMask), (Self.italicRE, 1, .italicFontMask)] {
            for m in re.matches(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                let r = NSRange(location: lr.location + m.range.location, length: m.range.length)
                storage.enumerateAttribute(.font, in: r) { v, sub, _ in
                    guard let f = v as? NSFont else { return }
                    let nf = fm.convert(f, toHaveTrait: trait)
                    storage.addAttribute(.font, value: nf, range: sub)
                    // Letras sin cursiva (Marker Felt, Chalkboard…): se inclinan a mano.
                    if trait == .italicFontMask && !fm.traits(of: nf).contains(.italicFontMask) {
                        storage.addAttribute(.obliqueness, value: 0.18, range: sub)
                    }
                }
                storage.addAttributes(Self.hiddenMark, range: NSRange(location: r.location, length: mark))
                storage.addAttributes(Self.hiddenMark, range: NSRange(location: NSMaxRange(r) - mark, length: mark))
            }
        }
    }

    // MARK: Formato (negrita, cursiva, títulos)

    @objc func toggleBold() { toggleWrap("**") }
    @objc func toggleItalic() { toggleWrap("*") }

    private func toggleWrap(_ mark: String) {
        let ns = textView.string as NSString
        let sel = textView.selectedRange()
        let ml = (mark as NSString).length
        panel.makeFirstResponder(textView)
        if sel.length == 0 {
            replace(sel, with: mark + mark, caret: sel.location + ml)
            return
        }
        // Ya tiene las marcas alrededor: se quitan.
        if sel.location >= ml, NSMaxRange(sel) + ml <= ns.length,
           ns.substring(with: NSRange(location: sel.location - ml, length: ml)) == mark,
           ns.substring(with: NSRange(location: NSMaxRange(sel), length: ml)) == mark {
            let inner = ns.substring(with: sel)
            replace(NSRange(location: sel.location - ml, length: sel.length + 2 * ml), with: inner)
            textView.setSelectedRange(NSRange(location: sel.location - ml, length: sel.length))
            return
        }
        let inner = ns.substring(with: sel)
        let core = inner.trimmingCharacters(in: .whitespaces)
        guard !core.isEmpty else { return }
        let lead = String(inner.prefix { $0 == " " }), trail = String(inner.reversed().prefix { $0 == " " })
        replace(sel, with: lead + mark + core + mark + trail)
        textView.setSelectedRange(NSRange(location: sel.location + (lead as NSString).length + ml, length: (core as NSString).length))
    }

    /// 1 = Título, 2 = Encabezado, 0 = texto normal. Repetir el mismo lo quita.
    @objc func setHeading(_ sender: Any?) {
        let level = (sender as? NSMenuItem)?.tag ?? 0
        let (lr, line) = lineInfo()
        var rest = line, current = 0
        if let (lv, r) = NotesHTML.heading(line) { current = lv; rest = r }
        let newLevel = (level == current) ? 0 : level
        let new = (newLevel > 0 ? String(repeating: "#", count: newLevel) + " " : "") + rest
        replace(lr, with: new, caret: lr.location + (new as NSString).length)
        panel.makeFirstResponder(textView)
    }

    /// Clic en el papel (fuera del texto): a escribir, con el cursor al final.
    func focusText(atEnd: Bool) {
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
        if atEnd { textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0)) }
    }

    func insertText(_ t: String) {
        panel.makeFirstResponder(textView)
        replace(textView.selectedRange(), with: t, caret: textView.selectedRange().location + (t as NSString).length)
    }

    @objc func showEmojiPalette() {
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(textView)
        NSApp.orderFrontCharacterPalette(nil)
    }

    func emojiMenu() -> NSMenu { Emojis.menu { [weak self] in self?.insertText($0) } }

    func formatMenu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ a: Selector, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0) {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.target = self
            i.tag = tag
            m.addItem(i)
        }
        add("Título", #selector(setHeading(_:)), "1", [.command, .option], tag: 1)
        add("Encabezado", #selector(setHeading(_:)), "2", [.command, .option], tag: 2)
        add("Texto normal", #selector(setHeading(_:)), "0", [.command, .option], tag: 0)
        m.addItem(.separator())
        add("Negrita", #selector(toggleBold), "b")
        add("Cursiva", #selector(toggleItalic), "i")
        m.addItem(.separator())
        add("Lista con casillas", #selector(toggleChecklist), "l", [.command, .shift])
        add("Insertar tabla", #selector(insertTable), "t", [.command, .option])
        m.addItem(.separator())
        let fonts = NSMenuItem(title: "Tipo de letra", action: nil, keyEquivalent: "")
        fonts.submenu = fontMenu()
        m.addItem(fonts)
        return m
    }

    // MARK: Adjuntos

    /// Adjuntos copiados en este Mac que aún no están en Notas.
    private var pendingUploads: [StickyAttachment] {
        (sticky.attachments ?? []).filter { !$0.uploaded && $0.local }
    }

    @objc func attachFile() {
        NSApp.activate()
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.message = "Elige los archivos para adjuntar a la nota (se guardan también en Notas)"
        p.prompt = "Adjuntar"
        guard p.runModal() == .OK else { return }
        addFiles(p.urls)
    }

    func addFiles(_ urls: [URL]) {
        var list = sticky.attachments ?? []
        for u in urls where !u.hasDirectoryPath {
            guard let name = Attachments.importFile(u, into: sticky.id) else { NSSound.beep(); continue }
            list.append(StickyAttachment(name: name, uploaded: false, local: true))
            sticky.removedAttachments?.removeAll { $0 == name }
        }
        sticky.attachments = list
        attachmentsChanged()
        scheduleSync(immediately: true)
    }

    private func attachmentsChanged() {
        attachBar.set(sticky.attachments ?? [])
        layoutText()
        persist()
    }

    private func openAttachment(_ name: String) {
        let url = Attachments.url(sticky.id, name)
        if FileManager.default.fileExists(atPath: url.path) { NSWorkspace.shared.open(url) }
        else { openInNotes() }
    }

    private func revealAttachment(_ name: String) {
        NSWorkspace.shared.activateFileViewerSelecting([Attachments.url(sticky.id, name)])
    }

    private func removeAttachment(_ name: String) {
        guard let a = sticky.attachments?.first(where: { $0.name == name }) else { return }
        sticky.attachments?.removeAll { $0.name == name }
        if a.uploaded { sticky.removedAttachments = (sticky.removedAttachments ?? []) + [name] }
        // La copia local va a la papelera (se puede recuperar).
        let url = Attachments.url(sticky.id, name)
        if FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        attachmentsChanged()
        scheduleSync(immediately: true)
    }

    /// Lo que dice Notas sobre los adjuntos (p. ej. una foto añadida en el iPhone, o uno quitado allí).
    func mergeRemoteAttachments(_ names: [String]) {
        var list = sticky.attachments ?? []
        let removed = Set(sticky.removedAttachments ?? [])
        let remote = Set(names)
        // Quitados en Notas (solo los que ya habían llegado allí).
        list.removeAll { $0.uploaded && !remote.contains($0.name) }
        for n in names where !list.contains(where: { $0.name == n }) && !removed.contains(n) {
            list.append(StickyAttachment(name: n, uploaded: true,
                                         local: FileManager.default.fileExists(atPath: Attachments.url(sticky.id, n).path)))
        }
        guard list != (sticky.attachments ?? []) else { return }
        sticky.attachments = list
        attachmentsChanged()
    }

    // MARK: Categoría y color libre

    func categoryMenu() -> NSMenu {
        CategoryUI.menu(selected: sticky.categoryID) { [weak self] c in self?.setCategory(c) }
    }

    func setCategory(_ c: StickyCategory?) {
        sticky.categoryID = c?.id
        if let c { sticky.color = c.color }
        applyStyle()
        persist()
        scheduleSync(immediately: true)          // la etiqueta «#…» en Notas
    }

    /// La etiqueta ha llegado de Notas: se apunta y, si es otra, cambia la categoría (sin volver a enviarla).
    func markTagSynced(_ tag: String?, category: StickyCategory?) {
        sticky.syncedCategoryTag = tag
        if let category, category.id != sticky.categoryID {
            sticky.categoryID = category.id
            sticky.color = category.color
            applyStyle()
        } else if tag == nil, sticky.categoryID != nil {
            sticky.categoryID = nil                // la quitaste en Notas
            applyStyle()
        }
        persist()
    }

    /// La categoría ha cambiado (nombre, emoji o color) o se ha borrado.
    func categoryUpdated(_ c: StickyCategory?) {
        if sticky.categoryID != nil && StickyCategory.find(sticky.categoryID) == nil { sticky.categoryID = nil }
        if let c, c.id == sticky.categoryID { sticky.color = c.color }
        applyStyle()
        persist()
        // Si ha cambiado el nombre, la etiqueta de Notas se actualiza en la siguiente sincronización (needsPush).
    }

    @objc func customColor() {
        NSApp.activate()
        let cp = NSColorPanel.shared
        cp.showsAlpha = false
        cp.color = PaperColor.named(sticky.color).base
        cp.setTarget(self)
        cp.setAction(#selector(colorPanelChanged(_:)))
        cp.makeKeyAndOrderFront(nil)
    }

    @objc func colorPanelChanged(_ sender: NSColorPanel) { setColor(PaperColor.hex(sender.color)) }

    // MARK: Casillas y tablas

    private func lineInfo() -> (range: NSRange, text: String) {
        let ns = textView.string as NSString
        let lr = ns.lineRange(for: NSRange(location: textView.selectedRange().location, length: 0))
        var line = ns.substring(with: lr)
        if line.hasSuffix("\n") { line.removeLast() }
        return (NSRange(location: lr.location, length: (line as NSString).length), line)
    }

    private func replace(_ r: NSRange, with str: String, caret: Int? = nil) {
        guard textView.shouldChangeText(in: r, replacementString: str) else { return }
        textView.textStorage?.replaceCharacters(in: r, with: str)
        textView.didChangeText()
        if let caret { textView.setSelectedRange(NSRange(location: caret, length: 0)) }
    }

    /// ⇧⌘L: convierte las líneas seleccionadas en casillas (o las quita si ya lo son).
    @objc func toggleChecklist() {
        let ns = textView.string as NSString
        let pr = ns.paragraphRange(for: textView.selectedRange())
        var block = ns.substring(with: pr)
        let trailingNL = block.hasSuffix("\n")
        if trailingNL { block.removeLast() }
        var lines = block.components(separatedBy: "\n")
        let isBox: (String) -> Bool = { $0.hasPrefix("☐ ") || $0.hasPrefix("☑ ") }
        if lines.allSatisfy(isBox) {
            lines = lines.map { String($0.dropFirst(2)) }
        } else {
            lines = lines.map { isBox($0) ? $0 : "☐ " + $0 }
        }
        let new = lines.joined(separator: "\n") + (trailingNL ? "\n" : "")
        let endCaret = pr.location + (new as NSString).length - (trailingNL ? 1 : 0)
        replace(pr, with: new, caret: endCaret)
        panel.makeFirstResponder(textView)
    }

    /// ⌥⌘T: inserta una tabla de 2 columnas debajo de la línea actual (nunca partiendo una línea o una tabla).
    @objc func insertTable() {
        let ns = textView.string as NSString
        var (lr, line) = lineInfo()
        // Si estamos dentro de una tabla, vamos al final de toda la tabla.
        if NotesHTML.isTableLine(line) {
            var end = NSMaxRange(lr)
            while end < ns.length {
                let next = ns.lineRange(for: NSRange(location: end + 1 > ns.length ? ns.length : end + 1, length: 0))
                var t = ns.substring(with: next); if t.hasSuffix("\n") { t.removeLast() }
                guard NotesHTML.isTableLine(t) else { break }
                lr = NSRange(location: next.location, length: (t as NSString).length)
                line = t
                end = NSMaxRange(lr)
            }
        }
        let rows = NotesHTML.formatTable([["Columna 1", "Columna 2"], ["", ""]]).joined(separator: "\n")
        let insertAt: Int
        let text: String
        if line.trimmingCharacters(in: .whitespaces).isEmpty {
            insertAt = lr.location
            text = rows + (NSMaxRange(lr) < ns.length ? "" : "\n")
        } else {
            insertAt = NSMaxRange(lr)
            // Línea en blanco de separación si veníamos de otra tabla (si no, Notas las uniría).
            text = (NotesHTML.isTableLine(line) ? "\n\n" : "\n") + rows
        }
        replace(NSRange(location: insertAt, length: 0), with: text)
        let first = insertAt + (text as NSString).range(of: "Columna 1").location
        textView.setSelectedRange(NSRange(location: first, length: 9))
        panel.makeFirstResponder(textView)
    }

    func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
        let (lr, line) = lineInfo()
        if sel == #selector(NSResponder.insertNewline(_:)) {
            if line.hasPrefix("☐ ") || line.hasPrefix("☑ ") {
                if line.count <= 2 { replace(lr, with: "", caret: lr.location); return true }   // casilla vacía: fin de la lista
                let at = tv.selectedRange()
                replace(at, with: "\n☐ ", caret: at.location + 3)
                return true
            }
            if NotesHTML.isTableLine(line) {
                if NotesHTML.cells(of: line).allSatisfy(\.isEmpty) {        // fila vacía: fin de la tabla
                    replace(lr, with: "", caret: lr.location)
                    return true
                }
                let n = max(1, NotesHTML.cells(of: line).count)
                let row = "|" + String(repeating: "   |", count: n)
                let end = NSMaxRange(lr)
                replace(NSRange(location: end, length: 0), with: "\n" + row, caret: end + 3)
                return true
            }
        }
        if sel == #selector(NSResponder.insertTab(_:)), NotesHTML.isTableLine(line) {
            let ns = tv.string as NSString
            var from = tv.selectedRange().location
            var hops = 0
            while hops < 2 {
                let r = ns.range(of: "|", options: [], range: NSRange(location: from, length: ns.length - from))
                guard r.location != NSNotFound else { return true }
                let lineEnd = NSMaxRange(ns.lineRange(for: NSRange(location: r.location, length: 0)))
                let pos = r.location + 1
                let restOfLine = ns.substring(with: NSRange(location: pos, length: max(0, lineEnd - pos)))
                if restOfLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { from = pos; hops += 1; continue }
                tv.setSelectedRange(NSRange(location: min(pos + 1, ns.length), length: 0))
                return true
            }
            return true
        }
        return false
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

    /// Zona que va a cambiar (en posiciones del texto nuevo), para restilar solo esa parte.
    private var editedRange: NSRange?
    private var editedMany = false

    func textView(_ tv: NSTextView, shouldChangeTextInRanges ranges: [NSValue], replacementStrings: [String]?) -> Bool {
        if ranges.count == 1, let r = ranges.first?.rangeValue, editedRange == nil, !editedMany {
            editedRange = NSRange(location: r.location, length: (replacementStrings?.first as NSString?)?.length ?? 0)
        } else {
            editedMany = true
        }
        return true
    }

    func textDidChange(_ notification: Notification) {
        if editedMany { decorate() } else { decorate(editedRange ?? NSRange(location: 0, length: (textView.string as NSString).length)) }
        editedRange = nil
        editedMany = false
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
        let tag = CategoryTag.tag(for: sticky.categoryID)
        let notesText = CategoryTag.join(text, tag)
        if syncInFlight { dirtyWhileInFlight = true; return }
        let uploads = pendingUploads.map(\.name)
        let paths = uploads.map { Attachments.url(sticky.id, $0).path }
        if let nid = sticky.noteID {
            let removed = sticky.removedAttachments ?? []
            if text == StickyText.normalize(sticky.lastSynced ?? "") && uploads.isEmpty && removed.isEmpty
                && tag == sticky.syncedCategoryTag { return }
            syncInFlight = true
            syncState = .syncing
            NotesSync.shared.update(noteID: nid, text: notesText, attach: paths, removed: removed) { [weak self] ok in
                guard let self else { return }
                self.syncInFlight = false
                if ok {
                    self.sticky.lastSynced = text
                    self.sticky.syncedCategoryTag = tag
                    self.markUploaded(uploads)
                    self.sticky.removedAttachments?.removeAll { removed.contains($0) }
                    self.persist(); self.lastSyncDate = Date(); self.syncState = .synced
                }
                else { self.syncState = .error }
                self.afterSync()
            }
        } else {
            guard !text.isEmpty || !uploads.isEmpty else { return }
            syncInFlight = true
            syncState = .syncing
            let folder = targetFolderID
            // Referencia fuerte a propósito: si cierras la adhesiva mientras se crea, hay que saber su id para borrarla.
            NotesSync.shared.create(text: notesText, folderID: folder, attach: paths) { [self] id in
                self.syncInFlight = false
                if self.discardWhenCreated {
                    if let id, !id.isEmpty { AppDelegate.shared?.discardNote(id) }
                    return
                }
                if let id, !id.isEmpty {
                    self.sticky.noteID = id
                    self.sticky.lastSynced = text
                    self.sticky.syncedCategoryTag = tag
                    self.markUploaded(uploads)
                    if self.sticky.folderID == nil { self.sticky.folderID = folder }
                    self.persist()
                    self.lastSyncDate = Date()
                    self.syncState = .synced
                } else { self.syncState = .error }
                self.afterSync()
            }
        }
    }

    private func markUploaded(_ names: [String]) {
        guard !names.isEmpty, var list = sticky.attachments else { return }
        for i in list.indices where names.contains(list[i].name) { list[i].uploaded = true }
        sticky.attachments = list
        attachBar.set(list)
    }

    private func afterSync() {
        if dirtyWhileInFlight { dirtyWhileInFlight = false; performSync() }
    }

    /// Texto que llega de Notas. Si aquí no se ha tocado nada desde la última vez, manda Notas; si no, gana lo local.
    /// Devuelve false si no se ha podido procesar ahora (estás escribiendo o se está enviando): se reintenta luego.
    @discardableResult
    func receiveRemote(_ remoteText: String) -> Bool {
        // La última línea «#MAKERS» es la categoría: no forma parte del texto de la adhesiva.
        let (r, tag, cat) = CategoryTag.split(StickyText.normalize(remoteText))
        let last = StickyText.normalize(sticky.lastSynced ?? "")
        let tagChanged = tag != sticky.syncedCategoryTag
        if r == last && !tagChanged { return true }
        guard !syncInFlight, pendingSync == nil, !textView.hasMarkedText() else { return false }
        if tagChanged { markTagSynced(tag, category: cat) }
        if r == last { return true }
        let local = StickyText.normalize(textView.string)
        if local == last || local == r {
            let sel = textView.selectedRange()
            textView.string = r
            // Deshacer guardaba posiciones del texto anterior: tras cambiarlo desde Notas, ⌘Z podría fallar.
            textView.undoManager?.removeAllActions()
            applyStyle()
            let len = (r as NSString).length
            textView.setSelectedRange(NSRange(location: min(sel.location, len), length: 0))
            sticky.text = r
            sticky.lastSynced = r
            persist()
        } else {
            // Conflicto: cambiaron a la vez la adhesiva y Notas. Gana la adhesiva (regla 3),
            // pero lo que había en Notas se guarda antes en una nota aparte, en la misma carpeta.
            saveConflictCopy(r, last: last)
            scheduleSync(immediately: true)
        }
        return true
    }

    private func saveConflictCopy(_ remote: String, last: String) {
        // No es un cambio real si Notas solo ha reformateado lo último que le enviamos (espacios, líneas en blanco).
        let reformatted = StickyText.normalize(NotesHTML.toText(NotesHTML.fromText(last)))
        guard remote != reformatted, remote != lastConflictCopy, !remote.isEmpty else { return }
        lastConflictCopy = remote
        let f = DateFormatter()
        f.dateFormat = "dd/MM/yyyy HH:mm"
        let text = "COPIA DE NOTAS (conflicto \(f.string(from: Date())))\n\(remote)"
        NotesSync.shared.create(text: text, folderID: sticky.folderID ?? targetFolderID) { _ in }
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
        let cat = NSMenuItem(title: "Categoría", action: nil, keyEquivalent: "")
        if let c = StickyCategory.find(sticky.categoryID) { cat.title = "Categoría: \(c.title)" }
        cat.submenu = categoryMenu()
        m.addItem(cat)
        m.addItem(.separator())
        for c in PaperColor.all {
            let item = NSMenuItem(title: c.name, action: #selector(colorPicked(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = c.key
            item.image = Self.swatch(c.base)
            item.state = c.key == sticky.color ? .on : .off
            m.addItem(item)
        }
        let other = NSMenuItem(title: "Otro color…", action: #selector(customColor), keyEquivalent: "")
        other.target = self
        if sticky.color.hasPrefix("#") { other.state = .on; other.image = Self.swatch(PaperColor.named(sticky.color).base) }
        m.addItem(other)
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
    /// «🟢 MAKERS» en la franja de arriba; se aparta cuando aparece la barra.
    private let categoryLabel = TagView()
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
        addSubview(categoryLabel)
        addSubview(toolbar)
        addSubview(grip)
        toolbar.alphaValue = 0
        categoryLabel.isHidden = true
        layoutChrome()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }

    /// Arrastrar desde cualquier parte del papel sin texto (márgenes, franja de abajo) mueve la nota.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        if !WindowMover.track(event, in: w) { controller?.focusText(atEnd: true) }
    }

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
        categoryLabel.frame = NSRect(x: p.minX + 10, y: p.maxY - PaperInset.bar + 4, width: p.width - 20, height: 18)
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

    func setCategory(_ title: String?, ink: NSColor) {
        categoryLabel.isHidden = title == nil
        categoryLabel.text = (title ?? "").uppercased()
        categoryLabel.ink = ink
        categoryLabel.alphaValue = 1 - toolbar.alphaValue
    }

    override func mouseEntered(with event: NSEvent) { fade(1) }
    override func mouseExited(with event: NSEvent) { fade(0) }
    private func fade(_ a: CGFloat) {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            toolbar.animator().alphaValue = a
            categoryLabel.animator().alphaValue = 1 - a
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
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(tip)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// La etiqueta de VoiceOver sigue al texto de ayuda (chincheta y nube cambian según el estado).
    override var toolTip: String? { didSet { setAccessibilityLabel(toolTip) } }
    /// Que VoiceOver (y Control por voz) puedan pulsarlo.
    override func accessibilityPerformPress() -> Bool { onClick?(self); return true }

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

        let ink = tint.withAlphaComponent(hovering ? 0.95 : 0.7)
        // La carita con un solo color sale como un círculo lleno: con color jerárquico se ven los rasgos.
        let colors: NSImage.SymbolConfiguration = symbol == "smiley" ? .init(hierarchicalColor: ink) : .init(paletteColors: [ink])
        let cfg = NSImage.SymbolConfiguration(pointSize: symbol == "smiley" ? 11 : 10, weight: .semibold).applying(colors)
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
    private let tagButton = RoundToolButton(symbol: "tag", tip: "Categoría (etiqueta de la nota)")
    private let font = RoundToolButton(symbol: "textformat", tip: "Formato: título, negrita, cursiva, tabla y tipo de letra")
    private let check = RoundToolButton(symbol: "checklist", tip: "Lista con casillas (⇧⌘L)")
    private let clip = RoundToolButton(symbol: "paperclip", tip: "Adjuntar archivo (⇧⌘A) · también puedes arrastrarlo a la nota")
    private let emoji = RoundToolButton(symbol: "smiley", tip: "Emojis (⌃⌘Espacio)")
    private let sync = RoundToolButton(symbol: "checkmark.icloud", tip: "Sincronización")
    private let add = RoundToolButton(symbol: "plus", tip: "Nota nueva (⇧⌘N)")
    private var all: [RoundToolButton] { [close, pinButton, tagButton, color, font, check, clip, emoji, sync, add] }

    override init(frame: NSRect) {
        super.init(frame: frame)
        all.forEach(addSubview)
        close.onClick = { [weak self] _ in self?.controller?.deleteAction() }
        add.onClick = { [weak self] _ in self?.controller?.newAction() }
        pinButton.onClick = { [weak self] _ in self?.controller?.toggleLayer() }
        sync.onClick = { [weak self] b in
            self?.controller?.syncMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: b)
        }
        check.onClick = { [weak self] _ in self?.controller?.toggleChecklist() }
        clip.onClick = { [weak self] _ in self?.controller?.attachFile() }
        emoji.onClick = { [weak self] b in
            self?.controller?.emojiMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: b)
        }
        tagButton.onClick = { [weak self] b in
            self?.controller?.categoryMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: b)
        }
        color.onClick = { [weak self] b in
            self?.controller?.colorMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: b)
        }
        font.onClick = { [weak self] b in
            self?.controller?.formatMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: b)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    func tint(_ c: NSColor) { all.forEach { $0.tint = c }; needsDisplay = true }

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

    /// Simétrica: ✕ 📌 a la izquierda, 🏷 🎨 Aa ☑ 📎 😀 en el centro, ☁︎ ＋ a la derecha. Mismo tamaño y separación.
    override func layout() {
        super.layout()
        let s: CGFloat = 18, gap: CGFloat = 4, m: CGFloat = 6
        let y = (bounds.height - s) / 2
        close.frame = NSRect(x: m, y: y, width: s, height: s)
        pinButton.frame = NSRect(x: m + s + gap, y: y, width: s, height: s)
        add.frame = NSRect(x: bounds.maxX - m - s, y: y, width: s, height: s)
        sync.frame = NSRect(x: bounds.maxX - m - 2 * s - gap, y: y, width: s, height: s)
        // Centro: 🏷 🎨 Aa ☑ 📎 😀
        let cw = 6 * s + 5 * gap
        var x = bounds.midX - cw / 2
        for b in [tagButton, color, font, check, clip, emoji] { b.frame = NSRect(x: x, y: y, width: s, height: s); x += s + gap }
    }

    override func mouseDown(with event: NSEvent) { if let w = window { _ = WindowMover.track(event, in: w) } }

    /// Franja propia: fondo algo más oscuro, línea debajo y separadores entre los tres grupos.
    override func draw(_ dirtyRect: NSRect) {
        let ink = close.tint
        ink.withAlphaComponent(0.10).setFill()
        bounds.fill()
        ink.withAlphaComponent(0.30).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        ink.withAlphaComponent(0.25).setFill()
        let h: CGFloat = 12, y = (bounds.height - h) / 2
        for x in [(pinButton.frame.maxX + tagButton.frame.minX) / 2, (emoji.frame.maxX + sync.frame.minX) / 2] {
            NSRect(x: round(x), y: y, width: 1, height: h).fill()
        }
    }
}

// MARK: Mover la nota arrastrando

enum WindowMover {
    /// Sigue el ratón tras un clic: si se arrastra más de 3 pt, mueve la nota y devuelve true;
    /// si se suelta sin moverse, devuelve false (era un clic normal).
    static func track(_ down: NSEvent, in window: NSWindow) -> Bool {
        let startMouse = NSEvent.mouseLocation
        let startOrigin = window.frame.origin
        var moving = false
        while let e = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if e.type == .leftMouseUp { break }
            let m = NSEvent.mouseLocation
            if !moving && hypot(m.x - startMouse.x, m.y - startMouse.y) > 3 {
                moving = true
                NSCursor.closedHand.push()
            }
            if moving { window.setFrameOrigin(NSPoint(x: startOrigin.x + m.x - startMouse.x, y: startOrigin.y + m.y - startMouse.y)) }
        }
        if moving { NSCursor.pop() }
        return moving
    }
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
    /// Archivos soltados o pegados en la nota: se adjuntan (no se escribe su ruta).
    var onDropFiles: (([URL]) -> Void)?

    private static func fileURLs(_ pb: NSPasteboard) -> [URL] {
        (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.fileURLs(sender.draggingPasteboard).isEmpty ? super.draggingEntered(sender) : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.fileURLs(sender.draggingPasteboard).isEmpty ? super.draggingUpdated(sender) : .copy
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = Self.fileURLs(sender.draggingPasteboard)
        guard !urls.isEmpty else { return super.performDragOperation(sender) }
        onDropFiles?(urls)
        return true
    }
    override func paste(_ sender: Any?) {
        let urls = Self.fileURLs(.general)
        if !urls.isEmpty { onDropFiles?(urls) } else { super.paste(sender) }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Clic derecho: Categoría y Color arriba, y después lo de siempre (copiar, pegar…).
    var extraMenu: (() -> [NSMenuItem])?
    override func menu(for event: NSEvent) -> NSMenu? {
        let m = super.menu(for: event) ?? NSMenu()
        let items = extraMenu?() ?? []
        for (i, it) in items.enumerated() { m.insertItem(it, at: i) }
        if !items.isEmpty { m.insertItem(.separator(), at: items.count) }
        return m
    }

    /// Un clic sobre ☐/☑ al principio de línea la marca o desmarca.
    /// Se comprueba el rectángulo real de la casilla, no el índice de inserción: este también acertaba
    /// en el espacio de después, en el margen y bajo la última línea, y con doble clic la marcaba y desmarcaba.
    /// Funciona con TextKit 2 (lo normal en macOS 26) y con TextKit 1 si la vista vuelve a él.
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let plain = event.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty
        if plain, let i = checkboxIndex(at: p) {
            if event.clickCount == 1 { toggleCheckbox(at: i) }
            return      // el segundo clic de un doble clic no desmarca ni selecciona
        }
        // Mover la nota: arrastrando desde una zona sin texto, o desde cualquier sitio si no la estás editando.
        // Un clic sin arrastrar pone el cursor ahí, como siempre.
        if plain, event.clickCount == 1, let w = window,
           !(w.isKeyWindow && w.firstResponder === self) || isBelowText(p) {
            if WindowMover.track(event, in: w) { return }
            w.makeKeyAndOrderFront(nil)
            w.makeFirstResponder(self)
            let len = (string as NSString).length
            let i = isBelowText(p) ? len : min(characterIndexForInsertion(at: p), len)
            setSelectedRange(NSRange(location: i, length: 0))
            return
        }
        super.mouseDown(with: event)
    }

    /// ¿El punto está por debajo de la última línea de texto?
    private func isBelowText(_ p: NSPoint) -> Bool {
        guard !string.isEmpty else { return true }
        guard let tlm = textLayoutManager else { return false }
        tlm.ensureLayout(for: tlm.documentRange)
        return p.y > tlm.usageBoundsForTextContainer.maxY + textContainerOrigin.y + 2
    }

    /// Posición de la casilla bajo el punto (coordenadas de la vista), si la hay.
    private func checkboxIndex(at p: NSPoint) -> Int? {
        let ns = string as NSString
        guard ns.length > 0 else { return nil }
        let lineStart: Int
        if let tlm = textLayoutManager {
            let o = textContainerOrigin
            guard let frag = tlm.textLayoutFragment(for: CGPoint(x: p.x - o.x, y: p.y - o.y)) else { return nil }
            lineStart = tlm.offset(from: tlm.documentRange.location, to: frag.rangeInElement.location)
        } else {
            let idx = min(characterIndexForInsertion(at: p), ns.length - 1)
            lineStart = ns.lineRange(for: NSRange(location: max(0, idx), length: 0)).location
        }
        guard lineStart >= 0, lineStart < ns.length else { return nil }
        let c = ns.character(at: lineStart)
        guard c == 0x2610 || c == 0x2611, let box = rectOfCharacter(at: lineStart) else { return nil }
        // Algo más de margen que el dibujo, para no tener que afinar con el ratón.
        return box.insetBy(dx: -4, dy: -2).contains(p) ? lineStart : nil
    }

    /// Rectángulo de un carácter en coordenadas de la vista.
    private func rectOfCharacter(at i: Int) -> NSRect? {
        let o = textContainerOrigin
        if let tlm = textLayoutManager {
            guard let start = tlm.location(tlm.documentRange.location, offsetBy: i),
                  let end = tlm.location(start, offsetBy: 1),
                  let range = NSTextRange(location: start, end: end) else { return nil }
            var rect: NSRect?
            tlm.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
                rect = frame
                return false
            }
            return rect?.offsetBy(dx: o.x, dy: o.y)
        }
        // Solo se llega aquí si la vista ya usa TextKit 1 (tocar layoutManager en TextKit 2 lo desactivaría).
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let g = lm.glyphRange(forCharacterRange: NSRange(location: i, length: 1), actualCharacterRange: nil)
        return lm.boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: o.x, dy: o.y)
    }

    private func toggleCheckbox(at i: Int) {
        let marking = (string as NSString).character(at: i) == 0x2610
        let r = NSRange(location: i, length: 1)
        let rep = marking ? "☑" : "☐"
        breakUndoCoalescing()       // que ⌘Z deshaga solo la casilla, no también lo último que escribiste
        guard shouldChangeText(in: r, replacementString: rep) else { return }
        textStorage?.replaceCharacters(in: r, with: rep)
        didChangeText()
        undoManager?.setActionName(marking ? "Marcar casilla" : "Desmarcar casilla")
    }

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

// MARK: Menú de carpetas de Notas (con subcarpetas)

enum FolderMenu {
    static func build(selected: String?, target: AnyObject, action: Selector) -> NSMenu {
        let m = NSMenu()
        add(parent: nil, to: m, selected: selected, target: target, action: action)
        if m.items.isEmpty {
            let i = NSMenuItem(title: "Cargando carpetas… vuelve a abrir el menú", action: nil, keyEquivalent: "")
            i.isEnabled = false
            m.addItem(i)
        }
        return m
    }

    private static func contains(_ id: String, selected: String?) -> Bool {
        guard let selected else { return false }
        if id == selected { return true }
        return NotesSync.shared.children(of: id).contains { contains($0.id, selected: selected) }
    }

    private static func add(parent: String?, to menu: NSMenu, selected: String?, target: AnyObject, action: Selector) {
        for f in NotesSync.shared.children(of: parent) {
            let kids = NotesSync.shared.children(of: f.id)
            let item = NSMenuItem(title: f.name, action: nil, keyEquivalent: "")
            if kids.isEmpty {
                item.action = action
                item.target = target
                item.representedObject = f.id
                item.state = f.id == selected ? .on : .off
            } else {
                let sub = NSMenu()
                let here = NSMenuItem(title: "Guardar aquí (\(f.name))", action: action, keyEquivalent: "")
                here.target = target
                here.representedObject = f.id
                here.state = f.id == selected ? .on : .off
                sub.addItem(here)
                sub.addItem(.separator())
                add(parent: f.id, to: sub, selected: selected, target: target, action: action)
                item.submenu = sub
                if contains(f.id, selected: selected) { item.state = .mixed }
            }
            menu.addItem(item)
        }
    }
}

// MARK: Etiqueta de categoría

/// «🟢 MAKERS» como una etiqueta: fondo suave con bordes redondeados.
final class TagView: NSView {
    var text = "" { didSet { needsDisplay = true } }
    var ink: NSColor = .black { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
                                                    .foregroundColor: ink.withAlphaComponent(0.8), .kern: 0.5]
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size()
        let w = min(bounds.width, ceil(size.width) + 16)
        let pill = NSRect(x: 0, y: (bounds.height - 17) / 2, width: w, height: 17)
        let path = NSBezierPath(roundedRect: pill, xRadius: 8.5, yRadius: 8.5)
        ink.withAlphaComponent(0.12).setFill(); path.fill()
        ink.withAlphaComponent(0.25).setStroke(); path.lineWidth = 0.75; path.stroke()
        str.draw(with: NSRect(x: 8, y: pill.minY + (17 - size.height) / 2, width: w - 16, height: size.height),
                 options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
