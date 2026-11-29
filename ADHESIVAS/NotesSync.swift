import Foundation

struct RemoteNote: Decodable {
    let id: String
    let text: String
}

/// Sincroniza con una carpeta de la app Notas mediante JavaScript for Automation (osascript).
/// Todo va en una cola en serie, fuera del hilo principal.
final class NotesSync {
    static let shared = NotesSync()
    static let folderName = "ADHESIVAS"

    private let queue = DispatchQueue(label: "adhesivas.notes-sync")
    private(set) var lastError: String?
    private(set) var lastSync: Date?
    /// Nombre de la cuenta de Notas donde vive la carpeta (p. ej. iCloud).
    private(set) var accountName: String?
    var onError: ((String) -> Void)?

    private static let helpers = """
    function folder(N, name) {
      const acc = N.defaultAccount();
      const f = acc.folders.whose({name: name});
      if (f.length > 0) return f[0];
      N.make({new: 'folder', at: acc, withProperties: {name: name}});
      return acc.folders.whose({name: name})[0];
    }
    """

    // MARK: API

    func list(_ done: @escaping ([RemoteNote]?) -> Void) {
        let js = Self.helpers + """
        function run(argv) {
          const N = Application('Notes');
          const f = folder(N, argv[0]);
          const ids = f.notes.id();
          const texts = f.notes.plaintext();
          const out = [];
          for (let i = 0; i < ids.length; i++) out.push({id: ids[i], text: texts[i] || ''});
          return JSON.stringify({account: N.defaultAccount().name(), notes: out});
        }
        """
        run(js, [Self.folderName]) { out in
            struct Payload: Decodable { let account: String; let notes: [RemoteNote] }
            guard let out, let data = out.data(using: .utf8),
                  let p = try? JSONDecoder().decode(Payload.self, from: data) else { done(nil); return }
            self.accountName = p.account
            done(p.notes)
        }
    }

    func create(text: String, _ done: @escaping (String?) -> Void) {
        let js = Self.helpers + """
        function run(argv) {
          const N = Application('Notes');
          const f = folder(N, argv[0]);
          const n = N.make({new: 'note', at: f, withProperties: {body: argv[1]}});
          return n.id();
        }
        """
        run(js, [Self.folderName, Self.html(text)]) { done($0?.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    func update(noteID: String, text: String, _ done: @escaping (Bool) -> Void) {
        let js = """
        function run(argv) {
          const N = Application('Notes');
          N.notes.byId(argv[0]).body = argv[1];
          return 'ok';
        }
        """
        run(js, [noteID, Self.html(text)]) { done($0 != nil) }
    }

    /// Abre la nota en la app Notas.
    func show(noteID: String) {
        let js = """
        function run(argv) {
          const N = Application('Notes');
          N.activate();
          N.show(N.notes.byId(argv[0]));
          return 'ok';
        }
        """
        run(js, [noteID]) { _ in }
    }

    func delete(noteID: String) {
        let js = """
        function run(argv) {
          const N = Application('Notes');
          N.delete(N.notes.byId(argv[0]));
          return 'ok';
        }
        """
        run(js, [noteID]) { _ in }
    }

    // MARK: Interno

    static func html(_ text: String) -> String {
        let lines = StickyText.normalize(text).components(separatedBy: "\n")
        return lines.map { line -> String in
            if line.isEmpty { return "<div><br></div>" }
            let esc = line.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return "<div>\(esc)</div>"
        }.joined()
    }

    private func run(_ script: String, _ args: [String], _ done: @escaping (String?) -> Void) {
        queue.async { [weak self] in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-l", "JavaScript", "-e", script] + args
            let out = Pipe(), err = Pipe()
            p.standardOutput = out
            p.standardError = err
            var result: String?
            var errorText: String?
            do {
                try p.run()
                let o = out.fileHandleForReading.readDataToEndOfFile()
                let e = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                if p.terminationStatus == 0 {
                    result = String(data: o, encoding: .utf8)
                } else {
                    let msg = String(data: e, encoding: .utf8) ?? ""
                    if msg.contains("-1743") || msg.localizedCaseInsensitiveContains("not authorized") || msg.localizedCaseInsensitiveContains("no autoriz") {
                        errorText = "Sin permiso para usar Notas (Ajustes › Privacidad › Automatización)"
                    } else if msg.contains("-1728") {
                        errorText = "Una nota ya no existe en Notas"
                    } else {
                        errorText = "Error con Notas"
                    }
                }
            } catch {
                errorText = "No se pudo lanzar osascript"
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if let errorText { self.lastError = errorText; self.onError?(errorText) }
                else { self.lastError = nil; self.lastSync = Date() }
                done(result)
            }
        }
    }
}
