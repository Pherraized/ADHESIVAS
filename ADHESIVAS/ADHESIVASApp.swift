import AppKit
import ServiceManagement

@main
enum ADHESIVASMain {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            Snapshot.render(to: args[i + 1])
            return
        }
        if !Instance.claim() { exit(0) }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static private(set) weak var shared: AppDelegate?

    private var controllers: [UUID: StickyController] = [:]
    private var statusItem: NSStatusItem!
    private var syncTimer: Timer?
    private var folderTimer: Timer?
    private let defaultFolderMenu = NSMenu(title: "Carpeta para notas nuevas")
    private let categoryMenu = NSMenu(title: "Categorías")
    private var hidden = false
    /// Mostrar solo las notas de una categoría (nil = todas).
    private var filterCategory: String?
    private var cascade = 0
    /// Hay una lectura de Notas en marcha: no se encola otra (si Notas va lento, se apilarían cada 20 s).
    private var listing = false
    /// Notas que has eliminado desde una adhesiva en esta sesión: si una lectura ya en marcha
    /// todavía las trae, no se vuelven a abrir como adhesivas nuevas.
    private var deletedNoteIDs = Set<String>()
    /// Atajos que macOS no ha dejado registrar (los usa otra app).
    private var hotKeyProblems: [String] = []
    private var termSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        buildMainMenu()
        buildStatusItem()

        HotKeys.shared.install()
        // ⇧⌘N nota nueva (elegido por Pablo, 30/11/2026; ojo: se lo quita al Finder y a los navegadores)
        // · ⌃⌥N, el de antes, también · ⌃⌥S mostrar/ocultar todas
        if !HotKeys.shared.register(keyCode: 45, modifiers: HotKeys.shiftCommand, id: 3, action: { [weak self] in self?.newSticky(focus: true) }) {
            hotKeyProblems.append("⇧⌘N")
        }
        if !HotKeys.shared.register(keyCode: 45, modifiers: HotKeys.controlOption, id: 1, action: { [weak self] in self?.newSticky(focus: true) }) {
            hotKeyProblems.append("⌃⌥N")
        }
        if !HotKeys.shared.register(keyCode: 1, modifiers: HotKeys.controlOption, id: 2, action: { [weak self] in self?.toggleAll() }) {
            hotKeyProblems.append("⌃⌥S")
        }

        Log.app.info("Atajos: \(self.hotKeyProblems.isEmpty ? "registrados" : "fallan " + self.hotKeyProblems.joined(separator: ","), privacy: .public)")

        // launchd cierra el agente con SIGTERM (al cerrar sesión o al desactivar el arranque):
        // así se cierra como con «Salir», guardando antes lo pendiente.
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { NSApp.terminate(nil) }
        term.resume()
        termSource = term

        StickyStore.shared.load()
        for s in StickyStore.shared.stickies { open(s, focus: false) }
        if StickyStore.shared.stickies.isEmpty && !UserDefaults.standard.bool(forKey: "launchedBefore") {
            UserDefaults.standard.set(true, forKey: "launchedBefore")
            newSticky(focus: true, text: "Bienvenido a ADHESIVAS\n⇧⌘N  nota nueva\n⌃⌥S  mostrar / ocultar\nPasa el ratón por arriba para cambiar color y letra.")
        }

        LaunchAgent.ensureOnFirstRun()

        // El menú de la barra se rehace al abrirlo (menuNeedsUpdate): no hace falta rehacerlo en cada sincronización.
        NotesSync.shared.refreshFolders()
        folderTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { _ in NotesSync.shared.refreshFolders() }
        syncNow()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.syncNow() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Pulsar el icono del Dock crea una nota nueva.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Log.app.info("Nota nueva desde el Dock")
        newSticky(focus: true)
        return false
    }

    @objc func allOnTop() { controllers.values.forEach { $0.setOnTop(true) } }
    @objc func allBehind() { controllers.values.forEach { $0.setOnTop(false) } }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let m = NSMenu()
        m.addItem(withTitle: "Todas delante de las apps", action: #selector(allOnTop), keyEquivalent: "").target = self
        m.addItem(withTitle: "Todas detrás de las apps", action: #selector(allBehind), keyEquivalent: "").target = self
        m.addItem(.separator())
        m.addItem(withTitle: "Nota nueva", action: #selector(newStickyAction), keyEquivalent: "").target = self
        addCategoryItems(to: m)
        m.addItem(withTitle: hidden ? "Mostrar notas" : "Ocultar notas", action: #selector(toggleAll), keyEquivalent: "").target = self
        m.addItem(withTitle: "Sincronizar con Notas ahora", action: #selector(syncNow), keyEquivalent: "").target = self
        let st = m.addItem(withTitle: syncStatusLine(), action: nil, keyEquivalent: "")
        st.isEnabled = false
        return m
    }

    func applicationWillTerminate(_ notification: Notification) {
        controllers.values.forEach { $0.flush() }
        StickyStore.shared.saveNow()
    }

    // MARK: Notas adhesivas

    @discardableResult
    func newSticky(focus: Bool, text: String = "", noteID: String? = nil, category: StickyCategory? = nil) -> StickyController {
        // Solo una nota que creas tú muestra las ocultas; una que llega de Notas no.
        if hidden && focus { showAll() }
        // Si estás viendo una categoría, la nota nueva que creas va a esa categoría.
        let cat = category ?? (focus ? StickyCategory.find(filterCategory) : nil)
        let d = StickyStyle.defaults
        let size = NSSize(width: 260, height: 240)
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var origin: NSPoint
        if focus {
            // Aparece donde está el ratón, para que se vea al momento.
            let m = NSEvent.mouseLocation
            origin = NSPoint(x: m.x - 40, y: m.y - size.height + 30)
        } else {
            let off = CGFloat(cascade % 8) * 28
            cascade += 1
            origin = NSPoint(x: vf.maxX - size.width - 40 - off, y: vf.maxY - size.height - 30 - off)
        }
        origin.x = min(max(origin.x, vf.minX + 4), vf.maxX - size.width - 4)
        origin.y = min(max(origin.y, vf.minY + 4), vf.maxY - size.height - 4)
        var s = Sticky(id: UUID(), noteID: noteID, text: text, color: d.color, fontName: d.fontName, fontSize: d.fontSize,
                       frame: NSRect(origin: origin, size: size), lastSynced: noteID != nil ? text : nil, onTop: d.onTop)
        if let cat { s.categoryID = cat.id; s.color = cat.color }
        StickyStore.shared.upsert(s)
        let c = open(s, focus: focus)
        if focus { Log.app.info("Nota nueva (activa: \(NSApp.isActive), teclado en la nota: \(c.panel.isKeyWindow))") }
        if noteID == nil && !text.isEmpty { c.scheduleSync(immediately: true) }
        return c
    }

    @discardableResult
    private func open(_ s: Sticky, focus: Bool) -> StickyController {
        let c = StickyController(sticky: s)
        controllers[s.id] = c
        if isVisible(c) || focus { c.show(focus: focus) }      // si están ocultas, aparecerá con «Mostrar notas»
        return c
    }

    func closeSticky(_ id: UUID, deleteInNotes: Bool) {
        guard let c = controllers[id] else { return }
        if deleteInNotes {
            if let nid = c.sticky.noteID { discardNote(nid) }
            else { c.discardWhenCreated = true }      // si se está creando en Notas ahora mismo, se borra al terminar
        }
        c.close()
        controllers[id] = nil
        StickyStore.shared.remove(id)
    }

    /// Elimina en Notas una nota que has eliminado aquí y evita que vuelva a aparecer.
    func discardNote(_ noteID: String) {
        deletedNoteIDs.insert(noteID)
        NotesSync.shared.delete(noteID: noteID)
    }

    @objc func newStickyAction() { newSticky(focus: true) }

    @objc func toggleAll() { hidden ? showAll() : hideAll() }

    private func isVisible(_ c: StickyController) -> Bool {
        !hidden && (filterCategory == nil || c.sticky.categoryID == filterCategory)
    }

    /// «Ver solo» una categoría (nil = todas).
    func showCategory(_ id: String?) {
        filterCategory = id
        hidden = false
        for c in controllers.values { isVisible(c) ? c.panel.orderFrontRegardless() : c.panel.orderOut(nil) }
        refreshStatusMenu()
    }

    /// Una categoría ha cambiado o se ha borrado: se repintan sus notas.
    func categoriesChanged(colorOf c: StickyCategory?) {
        if let f = filterCategory, StickyCategory.find(f) == nil { showCategory(nil) }
        controllers.values.forEach { $0.categoryUpdated(c) }
    }

    /// «Nota nueva en» y «Ver solo» por categoría.
    private func addCategoryItems(to m: NSMenu) {
        let cats = StickyCategory.all
        let newIn = NSMenuItem(title: "Nota nueva en", action: nil, keyEquivalent: "")
        let ni = NSMenu()
        for c in cats {
            ni.addItem(ClosureMenuItem(title: c.title, image: CategoryUI.swatch(PaperColor.named(c.color).base)) { [weak self] in
                self?.newSticky(focus: true, category: c)
            })
        }
        if !cats.isEmpty { ni.addItem(.separator()) }
        ni.addItem(ClosureMenuItem(title: "Nueva categoría…") { [weak self] in
            guard let c = CategoryUI.edit(nil) else { return }
            StickyCategory.all.append(c)
            self?.newSticky(focus: true, category: c)
        })
        newIn.submenu = ni
        m.addItem(newIn)
        guard !cats.isEmpty else { return }
        let view = NSMenuItem(title: filterCategory.flatMap { StickyCategory.find($0) }.map { "Viendo solo: \($0.title)" } ?? "Ver solo",
                              action: nil, keyEquivalent: "")
        let vm = NSMenu()
        vm.addItem(ClosureMenuItem(title: "Todas las notas", state: filterCategory == nil ? .on : .off) { [weak self] in self?.showCategory(nil) })
        vm.addItem(.separator())
        for c in cats {
            let n = controllers.values.filter { $0.sticky.categoryID == c.id }.count
            vm.addItem(ClosureMenuItem(title: "\(c.title)  (\(n))", state: filterCategory == c.id ? .on : .off,
                                       image: CategoryUI.swatch(PaperColor.named(c.color).base)) { [weak self] in self?.showCategory(c.id) })
        }
        view.submenu = vm
        m.addItem(view)
    }

    private func hideAll() {
        hidden = true
        controllers.values.forEach { $0.panel.orderOut(nil) }
        refreshStatusMenu()
    }

    private func showAll() {
        hidden = false
        controllers.values.forEach { if isVisible($0) { $0.panel.orderFrontRegardless() } }
        refreshStatusMenu()
    }

    // MARK: Sincronización con Notas

    @objc func syncNow() {
        // Primero subimos lo pendiente: notas que aún no están en Notas y cambios que no llegaron
        // (un error, o la app cerrada antes de sincronizar). Después leemos Notas.
        for c in controllers.values where c.needsPush { c.scheduleSync(immediately: true) }
        guard !listing else { return }
        listing = true
        var tracked: [String] = [], known: [String: Double] = [:]
        for c in controllers.values {
            guard let nid = c.sticky.noteID else { continue }
            tracked.append(nid)
            if let m = c.remoteModified { known[nid] = m }
        }
        NotesSync.shared.list(tracked: tracked, known: known) { [weak self] remote in
            self?.listing = false
            guard let self, let remote else { return }
            self.apply(remote: remote)
        }
    }

    private func apply(remote: [RemoteNote]) {
        var byID: [String: RemoteNote] = [:]
        for r in remote { byID[r.id] = r }
        var known = Set<String>()

        for c in Array(controllers.values) {
            guard let nid = c.sticky.noteID else { continue }
            known.insert(nid)
            if let r = byID[nid] {
                c.missedInNotes = 0
                // Solo se apunta la fecha si el texto se ha procesado: si la nota estaba ocupada
                // (escribiendo, enviando), se vuelve a leer en la siguiente sincronización.
                if let text = r.text, c.receiveRemote(text) {
                    c.remoteModified = r.modified
                    if let att = r.attachments { c.mergeRemoteAttachments(att) }
                }
                c.updateFolder(id: r.folderID, name: r.folder)
                c.markSyncedFromList()
            } else if c.sticky.lastSynced != nil && !c.syncInFlight && !c.hasPendingEdits {
                // La nota se borró en Notas: retiramos la adhesiva (sin volver a borrar nada).
                // Hace falta que falte dos lecturas seguidas: un fallo puntual al leer una nota
                // no debe cerrar la adhesiva ni borrarla de notas.json.
                c.missedInNotes += 1
                if c.missedInNotes >= 2 { closeSticky(c.sticky.id, deleteInNotes: false) }
            }
        }
        for r in remote where !known.contains(r.id) && !deletedNoteIDs.contains(r.id) {
            guard let text = r.text else { continue }
            let (body, tag, cat) = CategoryTag.split(StickyText.normalize(text))
            let c = newSticky(focus: false, text: body, noteID: r.id, category: cat)
            c.markTagSynced(tag, category: cat)
            c.remoteModified = r.modified
            if let att = r.attachments, !att.isEmpty { c.mergeRemoteAttachments(att) }
            Log.sync.info("Nota nueva desde Notas")
        }
    }

    private static let timeFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    func syncStatusLine() -> String {
        if let e = NotesSync.shared.lastError { return "⚠︎ " + e }
        let place = "Notas › \(NotesSync.shared.accountName ?? "iCloud") · notas nuevas en \(defaultFolderPath)"
        guard let d = NotesSync.shared.lastSync else { return place }
        return "✓ Sincronizado con \(place) · \(Self.timeFormat.string(from: d))"
    }

    // MARK: Menús

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Acerca de ADHESIVAS", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let nn = appMenu.addItem(withTitle: "Nota nueva", action: #selector(newStickyAction), keyEquivalent: "n")
        nn.keyEquivalentModifierMask = [.shift, .command]
        nn.target = self
        let ci = appMenu.addItem(withTitle: "Categorías", action: nil, keyEquivalent: "")
        categoryMenu.delegate = self
        ci.submenu = categoryMenu
        let tg = appMenu.addItem(withTitle: "Mostrar u ocultar notas", action: #selector(toggleAll), keyEquivalent: "s")
        tg.keyEquivalentModifierMask = [.control, .option]
        tg.target = self
        appMenu.addItem(withTitle: "Sincronizar con Notas ahora", action: #selector(syncNow), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        let df = appMenu.addItem(withTitle: "Carpeta de Notas para notas nuevas", action: nil, keyEquivalent: "")
        defaultFolderMenu.delegate = self
        df.submenu = defaultFolderMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Todas delante de las apps", action: #selector(allOnTop), keyEquivalent: "").target = self
        appMenu.addItem(withTitle: "Todas detrás de las apps", action: #selector(allBehind), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Ocultar ADHESIVAS", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Salir de ADHESIVAS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edición")
        edit.addItem(withTitle: "Deshacer", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Rehacer", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Eliminar nota", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        main.addItem(editItem)

        let fmtItem = NSMenuItem()
        let fmt = NSMenu(title: "Formato")
        let cl = fmt.addItem(withTitle: "Lista con casillas", action: #selector(StickyController.toggleChecklist), keyEquivalent: "l")
        cl.keyEquivalentModifierMask = [.command, .shift]
        let tb = fmt.addItem(withTitle: "Insertar tabla", action: #selector(StickyController.insertTable), keyEquivalent: "t")
        tb.keyEquivalentModifierMask = [.command, .option]
        fmt.addItem(.separator())
        for (title, key, tag) in [("Título", "1", 1), ("Encabezado", "2", 2), ("Texto normal", "0", 0)] {
            let h = fmt.addItem(withTitle: title, action: #selector(StickyController.setHeading(_:)), keyEquivalent: key)
            h.keyEquivalentModifierMask = [.command, .option]
            h.tag = tag
        }
        fmt.addItem(withTitle: "Negrita", action: #selector(StickyController.toggleBold), keyEquivalent: "b")
        fmt.addItem(withTitle: "Cursiva", action: #selector(StickyController.toggleItalic), keyEquivalent: "i")
        fmt.addItem(.separator())
        let at = fmt.addItem(withTitle: "Adjuntar archivo…", action: #selector(StickyController.attachFile), keyEquivalent: "a")
        at.keyEquivalentModifierMask = [.command, .shift]
        let em = fmt.addItem(withTitle: "Emojis y símbolos", action: #selector(StickyController.showEmojiPalette), keyEquivalent: " ")
        em.keyEquivalentModifierMask = [.command, .control]
        fmt.addItem(.separator())
        fmt.addItem(withTitle: "Letra más grande", action: #selector(StickyController.biggerFont), keyEquivalent: "+")
        fmt.addItem(withTitle: "Letra más pequeña", action: #selector(StickyController.smallerFont), keyEquivalent: "-")
        fmtItem.submenu = fmt
        main.addItem(fmtItem)
        NSApp.mainMenu = main
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = statusItem.button {
            b.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "ADHESIVAS")
            b.image?.isTemplate = true
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshStatusMenu()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === categoryMenu {
            menu.removeAllItems()
            addCategoryItems(to: menu)
            return
        }
        if menu === defaultFolderMenu {
            menu.removeAllItems()
            let built = FolderMenu.build(selected: StickyStyle.defaultFolderID, target: self, action: #selector(defaultFolderPicked(_:)))
            for item in built.items { built.removeItem(item); menu.addItem(item) }
            NotesSync.shared.refreshFolders()
            return
        }
        refreshStatusMenu()
    }

    @objc func defaultFolderPicked(_ sender: NSMenuItem) {
        StickyStyle.defaultFolderID = sender.representedObject as? String
    }

    var defaultFolderPath: String {
        NotesSync.shared.path(of: StickyStyle.defaultFolderID) ?? NotesSync.folderName
    }

    func refreshStatusMenu() {
        guard let menu = statusItem?.menu else { return }
        menu.removeAllItems()
        let n = menu.addItem(withTitle: "Nota nueva", action: #selector(newStickyAction), keyEquivalent: "n")
        n.keyEquivalentModifierMask = [.shift, .command]
        let t = menu.addItem(withTitle: hidden ? "Mostrar notas" : "Ocultar notas", action: #selector(toggleAll), keyEquivalent: "s")
        t.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(.separator())
        let firstCat = menu.items.count
        addCategoryItems(to: menu)
        let catItems = Array(menu.items[firstCat...])
        menu.addItem(.separator())
        menu.addItem(withTitle: "Sincronizar con Notas ahora", action: #selector(syncNow), keyEquivalent: "")
        menu.addItem(withTitle: "Abrir Notas", action: #selector(openNotes), keyEquivalent: "")
        let s = menu.addItem(withTitle: syncStatusLine(), action: nil, keyEquivalent: "")
        s.isEnabled = false
        if !hotKeyProblems.isEmpty {
            let hk = menu.addItem(withTitle: "⚠︎ No funciona \(hotKeyProblems.joined(separator: " ni ")): lo usa otra app", action: nil, keyEquivalent: "")
            hk.isEnabled = false
        }
        menu.addItem(.separator())
        let login = menu.addItem(withTitle: "Arrancar con el Mac y mantener siempre abierta", action: #selector(toggleLogin), keyEquivalent: "")
        login.state = LaunchAgent.isEnabled ? .on : .off
        if LaunchAgent.needsApproval {
            let w = menu.addItem(withTitle: "⚠︎ Actívala en Ajustes › General › Ítems de inicio", action: #selector(openLoginSettings), keyEquivalent: "")
            w.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Salir", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) && !catItems.contains(item) { item.target = self }
    }

    @objc private func openNotes() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Notes") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    @objc private func toggleLogin() {
        // Al desactivarlo, launchd puede cerrar esta copia al momento: guardamos antes.
        controllers.values.forEach { $0.flush() }
        StickyStore.shared.saveNow()
        LaunchAgent.setEnabled(!LaunchAgent.isEnabled)
        refreshStatusMenu()
    }

    @objc private func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}
