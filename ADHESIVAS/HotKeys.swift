import Carbon
import Foundation
import os

/// Atajos globales con Carbon: funcionan desde cualquier app y no piden permiso de Accesibilidad.
final class HotKeys {
    static let shared = HotKeys()
    static let controlOption = UInt32(controlKey | optionKey)
    static let shiftCommand = UInt32(shiftKey | cmdKey)

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []
    private var installed = false

    func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // Mismo destino para el manejador y los atajos: el «dispatcher» de eventos, que recibe el atajo
        // antes que nadie (con el de la aplicación, en algunos casos el evento no llegaba).
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            // Carbon nos llama ya en el hilo principal: sin saltos de cola, la nota aparece antes.
            let id = hk.id
            Log.app.info("Atajo recibido: \(id)")
            if Thread.isMainThread { HotKeys.shared.handlers[id]?() }
            else { DispatchQueue.main.async { HotKeys.shared.handlers[id]?() } }
            return noErr
        }, 1, &spec, nil, nil)
        if status != noErr { Log.app.error("No se pudo instalar el receptor de atajos: \(status)") }
    }

    /// Devuelve false si macOS no deja registrar el atajo (normalmente porque ya lo usa otra app).
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, id: UInt32, action: @escaping () -> Void) -> Bool {
        handlers[id] = action
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4144_4856), id: id) // 'ADHV'
        let status = RegisterEventHotKey(keyCode, modifiers, hid, GetEventDispatcherTarget(), 0, &ref)
        if status != noErr { Log.app.error("Atajo \(id) rechazado: \(status)") }
        refs.append(ref)
        return status == noErr
    }
}
