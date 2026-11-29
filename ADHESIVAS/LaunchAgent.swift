import AppKit
import ServiceManagement

/// Arranque con el Mac mediante un agente de launchd: abre la app al iniciar sesión
/// y la vuelve a abrir si se cierra de forma inesperada. Con «Salir» se queda cerrada hasta el próximo inicio.
enum LaunchAgent {
    static let label = "com.pabloherraiz.adhesivas.agent"
    private static var service: SMAppService { SMAppService.agent(plistName: label + ".plist") }

    static var isEnabled: Bool { service.status == .enabled }
    static var needsApproval: Bool { service.status == .requiresApproval }

    /// ¿Esta copia la ha lanzado launchd?
    static var isAgentInstance: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label }

    static func setEnabled(_ on: Bool) {
        do {
            if on {
                try service.register()
                UserDefaults.standard.set(true, forKey: "loginAgentWanted")
            } else {
                try service.unregister()
                UserDefaults.standard.set(false, forKey: "loginAgentWanted")
            }
        } catch {
            NSSound.beep()
        }
    }

    static func ensureOnFirstRun() {
        // Sustituye al ítem de inicio simple de la versión 1.0.
        if SMAppService.mainApp.status == .enabled { try? SMAppService.mainApp.unregister() }
        let u = UserDefaults.standard
        if u.object(forKey: "loginAgentWanted") == nil || (u.bool(forKey: "loginAgentWanted") && service.status == .notRegistered) {
            setEnabled(true)
        }
    }
}

/// Una sola copia abierta. La copia de launchd (vigilada) tiene prioridad sobre una abierta a mano.
enum Instance {
    static func claim() -> Bool {
        let me = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me }
        guard !others.isEmpty else { return true }
        if LaunchAgent.isAgentInstance {
            others.forEach { $0.terminate() }
            // Damos tiempo a que la otra copia guarde y se cierre.
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, others.contains(where: { !$0.isTerminated }) {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            others.filter { !$0.isTerminated }.forEach { $0.forceTerminate() }
            return true
        }
        return false
    }
}

/// `ADHESIVAS --snapshot ruta.png`: dibuja una nota de muestra con la barra visible (para revisar el diseño).
enum Snapshot {
    static func render(to path: String) {
        _ = NSApplication.shared
        StickyStore.shared.readOnly = true
        var y: CGFloat = 0
        var images: [NSBitmapImageRep] = []
        for (color, font, text) in [("amarillo", "Courier", "COMPRA\n☑ Pan\n☐ Leche\n☐ Café\n| Día   | Rodaje |\n| Lunes | Madrid |"),
                                    ("rosa", "Marker Felt", ""),
                                    ("gris", ".AppleSystemUIFont", "Nota en gris")] {
            let s = Sticky(id: UUID(), noteID: nil, text: text, color: color, fontName: font, fontSize: 17,
                           frame: NSRect(x: 0, y: y, width: 260, height: 240), lastSynced: nil, onTop: color != "rosa")
            y += 250
            let c = StickyController(sticky: s)
            let v = c.panel.contentView!
            if let p = v as? PaperView { p.toolbar.alphaValue = 1 }
            v.layoutSubtreeIfNeeded()
            v.subviews.forEach { $0.layoutSubtreeIfNeeded() }
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { continue }
            v.cacheDisplay(in: v.bounds, to: rep)
            images.append(rep)
        }
        let w = images.map(\.pixelsWide).reduce(0, +), h = images.map(\.pixelsHigh).max() ?? 0
        let out = NSImage(size: NSSize(width: w, height: h), flipped: false) { _ in
            NSColor(white: 0.85, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: w, height: h).fill()
            var x = 0
            for r in images { r.draw(in: NSRect(x: x, y: 0, width: r.pixelsWide, height: r.pixelsHigh)); x += r.pixelsWide }
            return true
        }
        if let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}
