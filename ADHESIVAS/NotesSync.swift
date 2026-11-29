import Foundation
import os

/// Registro de diagnóstico (Consola › subsistema com.pabloherraiz.adhesivas).
enum Log {
    static let app = Logger(subsystem: "com.pabloherraiz.adhesivas", category: "app")
    static let sync = Logger(subsystem: "com.pabloherraiz.adhesivas", category: "sync")
}

/// Una nota leída de Notas. `text` es nil si no ha cambiado desde la última lectura (no se descarga su HTML).
struct RemoteNote {
    let id: String
    let text: String?
    let folderID: String
    let folder: String
    /// Fecha de modificación en Notas (milisegundos), para no volver a descargar lo que no ha cambiado.
    let modified: Double
    /// Nombres de los adjuntos en Notas (solo si se ha descargado la nota).
    let attachments: [String]?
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
    function attNames(n) {
      try {
        const names = n.attachments.name(), cids = n.attachments.contentIdentifier();
        const seen = {}, out = [];
        for (let i = 0; i < names.length; i++) { const k = cids[i] || names[i] + i; if (seen[k]) continue; seen[k] = 1; out.push(names[i]); }
        return out;
      } catch (e) { return []; }
    }
    // Cambiar el texto de una nota por script borra sus adjuntos en Notas: se guardan antes en una carpeta
    // temporal y se vuelven a poner después (también las fotos que añadiste en el iPhone).
    function setBody(N, n, html, tmp, removed) {
      ObjC.import('Foundation');
      const fm = $.NSFileManager.defaultManager;
      const atts = n.attachments();
      const saved = [], seen = {};
      for (let i = 0; i < atts.length; i++) {
        const a = atts[i];
        let cid = ''; try { cid = a.contentIdentifier(); } catch (e) {}
        const name = a.name();
        const k = cid || name + i;
        if (seen[k]) continue; seen[k] = 1;
        if (removed.indexOf(name) >= 0) continue;
        const dir = tmp + '/' + saved.length;
        fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError(dir, true, $(), $());
        N.save(a, {in: Path(dir + '/' + name)});
        saved.push(dir + '/' + name);
      }
      n.body = html;
      for (const p of saved) N.make({new: 'attachment', at: n, withData: Path(p)});
      fm.removeItemAtPathError(tmp, $());
    }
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
    /// `known` = id → fecha de modificación ya leída: de esas notas, si no han cambiado, solo se pide la fecha
    /// (antes se descargaba y analizaba el HTML de todas cada 20 s).
    func list(tracked: [String], known: [String: Double], _ done: @escaping ([RemoteNote]?) -> Void) {
        let js = Self.helpers + """
        function run(argv) {
          const N = Application('Notes');
          const f = folder(N, argv[0]);
          const tracked = JSON.parse(argv[1]);
          const known = JSON.parse(argv[2]);
          const res = {};
          const ms = d => d ? d.getTime() : 0;
          const ids = f.notes.id();
          const dates = f.notes.modificationDate();
          const fid = f.id(), fname = f.name();
          const changed = [];
          for (let i = 0; i < ids.length; i++) {
            const m = ms(dates[i]);
            res[ids[i]] = {id: ids[i], folderID: fid, folder: fname, modified: m};
            if (known[ids[i]] !== m) changed.push(ids[i]);
          }
          if (changed.length > 0) {
            let done = false;
            if (changed.length * 2 > ids.length) {
              // Muchas cambiadas: todo de una vez, si el orden no se ha movido entre medias.
              const bodies = f.notes.body();
              const again = f.notes.id();
              if (again.length === ids.length && again.every((x, i) => x === ids[i])) {
                for (const id of changed) res[id].html = bodies[ids.indexOf(id)] || '';
                done = true;
              }
            }
            if (!done) for (const id of changed) { try { res[id].html = f.notes.byId(id).body() || ''; } catch (e) { delete res[id]; } }
            for (const id of changed) if (res[id]) res[id].att = attNames(f.notes.byId(id));
          }
          for (const id of tracked) {
            if (res[id]) continue;
            try {
              const n = N.notes.byId(id);
              const c = n.container();
              const cname = c.name();
              if (cname === 'Recently Deleted') continue;
              const m = ms(n.modificationDate());
              const r = {id: id, folderID: c.id(), folder: cname, modified: m};
              if (known[id] !== m) { r.html = n.body() || ''; r.att = attNames(n); }
              res[id] = r;
            } catch (e) {}
          }
          return JSON.stringify({account: N.defaultAccount().name(), notes: Object.values(res)});
        }
        """
        let enc = JSONEncoder()
        let trackedJSON = (try? enc.encode(tracked)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let knownJSON = (try? enc.encode(known)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        struct Raw: Decodable { let id: String; let html: String?; let folderID: String; let folder: String; let modified: Double; let att: [String]? }
        struct Payload: Decodable { let account: String; let notes: [Raw] }
        // El HTML se analiza en la cola, no en el hilo principal (que es el que dibuja y recibe el teclado).
        run(js, [Self.folderName, trackedJSON, knownJSON], parse: { out -> (String, [RemoteNote])? in
            guard let out, let data = out.data(using: .utf8),
                  let p = try? JSONDecoder().decode(Payload.self, from: data) else { return nil }
            let notes = p.notes.map { RemoteNote(id: $0.id, text: $0.html.map(NotesHTML.toText), folderID: $0.folderID,
                                                 folder: $0.folder, modified: $0.modified, attachments: $0.att) }
            return (p.account, notes)
        }) { [weak self] result in
            guard let result else { done(nil); return }
            self?.accountName = result.0
            done(result.1)
        }
    }

    /// `attach`: rutas de archivos para adjuntar a la nota nueva.
    func create(text: String, folderID: String?, attach: [String] = [], _ done: @escaping (String?) -> Void) {
        let js = Self.helpers + """
        function run(argv) {
          const N = Application('Notes');
          let f = null;
          if (argv[2]) { try { f = N.defaultAccount().folders.byId(argv[2]); f.name(); } catch (e) { f = null; } }
          if (!f) f = folder(N, argv[0]);
          const n = N.make({new: 'note', at: f, withProperties: {body: argv[1]}});
          for (const p of JSON.parse(argv[3])) N.make({new: 'attachment', at: n, withData: Path(p)});
          return n.id();
        }
        """
        run(js, [Self.folderName, NotesHTML.fromText(text), folderID ?? "", Self.json(attach)]) { done($0?.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Cambia el texto conservando los adjuntos que ya tiene en Notas, quita los de `removed` y añade los de `attach`.
    func update(noteID: String, text: String, attach: [String] = [], removed: [String] = [], _ done: @escaping (Bool) -> Void) {
        let js = Self.helpers + """
        function run(argv) {
          const N = Application('Notes');
          const n = N.notes.byId(argv[0]);
          setBody(N, n, argv[1], argv[2], JSON.parse(argv[4]));
          for (const p of JSON.parse(argv[3])) N.make({new: 'attachment', at: n, withData: Path(p)});
          return 'ok';
        }
        """
        // En /private/tmp: Notas (con sandbox) puede escribir ahí; en la carpeta temporal de la app, no.
        let tmp = "/private/tmp/adhesivas-" + UUID().uuidString
        run(js, [noteID, NotesHTML.fromText(text), tmp, Self.json(attach), Self.json(removed)]) { done($0 != nil) }
    }

    private static func json(_ a: [String]) -> String {
        (try? JSONEncoder().encode(a)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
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
        run(script, args, parse: { $0 }, done)
    }

    /// `parse` se ejecuta en la cola (fuera del hilo principal); `done`, en el hilo principal.
    private func run<T>(_ script: String, _ args: [String], parse: @escaping (String?) -> T, _ done: @escaping (T) -> Void) {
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
                // stderr en paralelo: si osascript escribe mucho en él, no se bloquea esperando a que lo leamos.
                var e = Data()
                let errDone = DispatchSemaphore(value: 0)
                DispatchQueue.global().async { e = err.fileHandleForReading.readDataToEndOfFile(); errDone.signal() }
                let o = out.fileHandleForReading.readDataToEndOfFile()
                errDone.wait()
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
                    Log.sync.error("osascript: \(msg, privacy: .public)")
                }
            } catch {
                errorText = "No se pudo lanzar osascript"
            }
            let value = parse(result)
            DispatchQueue.main.async {
                guard let self else { return }
                if let errorText { self.lastError = errorText; self.onError?(errorText) }
                else { self.lastError = nil; self.lastSync = Date() }
                done(value)
            }
        }
    }
}
