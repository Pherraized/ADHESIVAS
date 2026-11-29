import Carbon
import Foundation

/// Atajos globales con Carbon: funcionan desde cualquier app y no piden permiso de Accesibilidad.
final class HotKeys {
    static let shared = HotKeys()
    static let controlOption = UInt32(controlKey | optionKey)

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef?] = []
    private var installed = false

    func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            // Carbon nos llama ya en el hilo principal: sin saltos de cola, la nota aparece antes.
            let id = hk.id
            if Thread.isMainThread { HotKeys.shared.handlers[id]?() }
            else { DispatchQueue.main.async { HotKeys.shared.handlers[id]?() } }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Devuelve false si macOS no deja registrar el atajo (normalmente porque ya lo usa otra app).
    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, id: UInt32, action: @escaping () -> Void) -> Bool {
        handlers[id] = action
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4144_4856), id: id) // 'ADHV'
        let status = RegisterEventHotKey(keyCode, modifiers, hid, GetApplicationEventTarget(), 0, &ref)
        refs.append(ref)
        return status == noErr
    }
}
