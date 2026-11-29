import Foundation

struct RemoteNote: Decodable {
    let id: String
    let html: String
    let folderID: String
    let folder: String
    var text: String { NotesHTML.toText(html) }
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
    private(set) var accountID: String?
    /// Árbol de carpetas de la cuenta (sin «Eliminadas recientemente»).
    private(set) var folders: [NotesFolder] = []

    struct NotesFolder: Decodable {
        let id: String
        let name: String
        let parent: String
    }

    func children(of parent: String?) -> [NotesFolder] {
        let p = parent ?? accountID ?? ""
        let ids = Set(folders.map(\.id))
        return folders.filter { $0.parent == p || (parent == nil && !ids.contains($0.parent)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// «🤡 PERSONAL › 📝 TEXTOS»
    func path(of id: String?) -> String? {
        guard let id, var f = folders.first(where: { $0.id == id }) else { return nil }
        var parts = [f.name]
        while let p = folders.first(where: { $0.id == f.parent }) { parts.insert(p.name, at: 0); f = p }
        return parts.joined(separator: " › ")
    }

    func refreshFolders(_ done: (() -> Void)? = nil) {
        let js = """
        function run(argv) {
          const N = Application('Notes');
          const acc = N.defaultAccount();
          const out = [];
          for (const f of acc.folders()) {
            const name = f.name();
            if (name === 'Recently Deleted') continue;
            let parent = '';
            try { parent = f.container().id(); } catch (e) {}
            out.push({id: f.id(), name: name, parent: parent});
          }
          return JSON.stringify({account: acc.id(), name: acc.name(), folders: out});
        }
        """
        run(js, []) { [weak self] out in
            struct P: Decodable { let account: String; let name: String; let folders: [NotesFolder] }
            if let out, let d = out.data(using: .utf8), let p = try? JSONDecoder().decode(P.self, from: d) {
                self?.accountID = p.account
                self?.accountName = p.name
                self?.folders = p.folders
            }
            done?()
        }
    }

    func move(noteID: String, toFolder folderID: String, _ done: @escaping (Bool) -> Void) {
        let js = """
        function run(argv) {
          const N = Application('Notes');
          N.move(N.notes.byId(argv[0]), {to: N.defaultAccount().folders.byId(argv[1])});
          return 'ok';
        }
        """
        run(js, [noteID, folderID]) { done($0 != nil) }
    }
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

    /// Notas de la carpeta ADHESIVAS (de ahí salen adhesivas nuevas) y, además, las notas ya enlazadas
    /// estén en la carpeta que estén. Las que están en «Recently Deleted» cuentan como borradas.
    func list(tracked: [String], _ done: @escaping ([RemoteNote]?) -> Void) {
        let js = Self.helpers + """
        function run(argv) {
          const N = Application('Notes');
          const f = folder(N, argv[0]);
          const tracked = JSON.parse(argv[1]);
          const res = {};
          const ids = f.notes.id();
          const bodies = f.notes.body();
          const fid = f.id(), fname = f.name();
          for (let i = 0; i < ids.length; i++) res[ids[i]] = {id: ids[i], html: bodies[i] || '', folderID: fid, folder: fname};
          for (const id of tracked) {
            if (res[id]) continue;
            try {
              const n = N.notes.byId(id);
              const c = n.container();
              const cname = c.name();
              if (cname === 'Recently Deleted') continue;
              res[id] = {id: id, html: n.body() || '', folderID: c.id(), folder: cname};
            } catch (e) {}
          }
          return JSON.stringify({account: N.defaultAccount().name(), notes: Object.values(res)});
        }
        """
        let trackedJSON = (try? String(data: JSONEncoder().encode(tracked), encoding: .utf8) ?? "[]") ?? "[]"
        run(js, [Self.folderName, trackedJSON]) { out in
            struct Payload: Decodable { let account: String; let notes: [RemoteNote] }
            guard let out, let data = out.data(using: .utf8),
                  let p = try? JSONDecoder().decode(Payload.self, from: data) else { done(nil); return }
            self.accountName = p.account
            done(p.notes)
        }
    }

    func create(text: String, folderID: String?, _ done: @escaping (String?) -> Void) {
        let js = Self.helpers + """
        function run(argv) {
          const N = Application('Notes');
          let f = null;
          if (argv[2]) { try { f = N.defaultAccount().folders.byId(argv[2]); f.name(); } catch (e) { f = null; } }
          if (!f) f = folder(N, argv[0]);
          const n = N.make({new: 'note', at: f, withProperties: {body: argv[1]}});
          return n.id();
        }
        """
        run(js, [Self.folderName, NotesHTML.fromText(text), folderID ?? ""]) { done($0?.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    func update(noteID: String, text: String, _ done: @escaping (Bool) -> Void) {
        let js = """
        function run(argv) {
          const N = Application('Notes');
          N.notes.byId(argv[0]).body = argv[1];
          return 'ok';
        }
        """
        run(js, [noteID, NotesHTML.fromText(text)]) { done($0 != nil) }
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

    /// Si Notas se cuelga, osascript no vuelve nunca y la cola en serie se queda bloqueada para siempre.
    /// Margen amplio para no cortar el aviso de permiso de Automatización la primera vez.
    private static let timeout: TimeInterval = 90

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
                let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.timeout, execute: watchdog)
                let o = out.fileHandleForReading.readDataToEndOfFile()
                let e = err.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                watchdog.cancel()
                if p.terminationReason == .uncaughtSignal {
                    errorText = "Notas no responde (se reintentará)"
                } else if p.terminationStatus == 0 {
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
