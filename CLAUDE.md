# ADHESIVAS · instrucciones para Claude Code

Lee este archivo entero antes de tocar nada. Después lee `docs/PROYECTO.md` (visión, decisiones y pendientes) y `CHANGELOG.md` (qué hay hecho, versión a versión).

## Quién y qué

- **Dueño:** Pablo Herraiz (pabloherraiz@me.com). No es programador: quiere resultados probados, no explicaciones técnicas.
- **App:** ADHESIVAS, notas adhesivas tipo post-it para macOS, sincronizadas con la app Notas (cuenta ICLOUD). Hermana pequeña de FAINDER (`~/Developer/FAINDER`), con las mismas reglas de trabajo.

## Cómo trabajar con Pablo

- **Idioma:** español, tono de asesor crítico. No le des la razón por defecto: la primera frase cuestiona o añade algo.
- **Nivel de confianza:** etiqueta las afirmaciones con [Seguro], [Probable] o [Suposición].
- **Frases prohibidas:** «Buena pregunta», «Tienes toda la razón», «Eso tiene mucho sentido», «Por supuesto», «Definitivamente».
- **Hacer antes que proponer.** Si falta un dato que cambia el resultado, pregunta; no lo rellenes con suposiciones.
- **Probarlo tú:** compila, instala y prueba antes de decir que funciona. En el CHANGELOG, «(probado)» solo para lo probado de verdad.
- **Pablo usa la app mientras trabajas:** no envíes clics ni teclas a su pantalla sin avisar. Las notas de prueba créalas con un nombre claro («PRUEBA …») y bórralas al terminar.
- **Nombres de archivo:** «AAAAMMDD nombre». Títulos de recordatorios y eventos en MAYÚSCULAS.

## Límites (no negociables)

- Nunca aceptes por él avisos de privacidad de macOS (Automatización, Accesibilidad…).
- No borres ni muevas notas suyas en Notas: solo las de prueba que crees tú.
- «Post-it» es marca registrada de 3M: no usar ese nombre ni su logotipo.

## Proyecto

- Ruta `~/Developer/ADHESIVAS`, proyecto `ADHESIVAS.xcodeproj`, esquema `ADHESIVAS`, código en `ADHESIVAS/*.swift` (AppKit puro, sin SwiftUI).
- Bundle id `com.pabloherraiz.adhesivas`. macOS 26 (el Mac de Pablo tiene macOS 27 y Xcode 26).
- Firma «Apple Development: pabloherraiz@me.com (Y377SFLYT7)», hardened runtime y entitlement `com.apple.security.automation.apple-events`. **Nunca firma ad-hoc** (macOS volvería a pedir permisos en cada instalación).
- Versión: `MARKETING_VERSION` y `CURRENT_PROJECT_VERSION` en `project.pbxproj`.
- Agente de inicio: `LaunchAgents/com.pabloherraiz.adhesivas.agent.plist`, copiado a `Contents/Library/LaunchAgents` por una fase «Copy Launch Agent». Se registra con `SMAppService.agent`. Tiene `KeepAlive` con `SuccessfulExit = false`: si la app se cae, se vuelve a abrir; con «Salir» se queda cerrada.

## Ciclo de publicación

```sh
cd ~/Developer/ADHESIVAS
# 1. subir versión (ejemplo 1.5 → 1.6, build 6 → 7)
sed -i '' 's/MARKETING_VERSION = 1.5;/MARKETING_VERSION = 1.6;/g; s/CURRENT_PROJECT_VERSION = 6;/CURRENT_PROJECT_VERSION = 7;/g' ADHESIVAS.xcodeproj/project.pbxproj
# 2. compilar (sin errores ni avisos)
xcodebuild -project ADHESIVAS.xcodeproj -scheme ADHESIVAS -configuration Release -derivedDataPath build build > release.log 2>&1
grep -E 'BUILD (SUCCEEDED|FAILED)|error:|warning:' release.log
# 3. instalar (la copia que corre la lanza launchd)
osascript -e 'tell application id "com.pabloherraiz.adhesivas" to quit'; sleep 3
rm -rf /Applications/ADHESIVAS.app && cp -R build/Build/Products/Release/ADHESIVAS.app /Applications/
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u build/Build/Products/Release/ADHESIVAS.app
launchctl kickstart gui/$(id -u)/com.pabloherraiz.adhesivas.agent
# 4. revisar el diseño sin tocar la pantalla de Pablo
build/Build/Products/Release/ADHESIVAS.app/Contents/MacOS/ADHESIVAS --snapshot /tmp/snap.png
# 5. CHANGELOG (entrada arriba, español llano, «(probado)»), git y GitHub
git add -A && git -c user.name='Pablo Herraiz' -c user.email=pabloherraiz@me.com commit -m "ADHESIVAS 1.6: resumen"
git tag -f v1.6 && git push origin main && git push -f origin v1.6
```

## Arquitectura (archivo → responsabilidad)

| Archivo | Qué hace |
|---|---|
| `ADHESIVASApp.swift` | `main` (modos `--snapshot` y una sola copia), `AppDelegate`: abrir y crear notas, atajos, menús (app, Dock, barra de menús), sincronización periódica (20 s) y aplicar cambios de Notas. |
| `StickyWindow.swift` | `StickyPanel` (NSPanel sin bordes y no activante), `StickyController` (una nota: estilo, delante o detrás, casillas, tablas, carpeta y sincronización), `PaperView` (dibujo del papel), `StickyToolbar` y `RoundToolButton` (barra de 9 botones), `ResizeGrip`, `PlaceholderTextView` (clic en ☐/☑) y `FolderMenu` (árbol de carpetas). |
| `StickyStore.swift` | Modelo `Sticky` y persistencia en `~/Library/Application Support/ADHESIVAS/notas.json`. `PaperColor` y `StickyStyle` (fuentes y valores por defecto en UserDefaults). |
| `NotesSync.swift` | JavaScript for Automation (`osascript -l JavaScript`) en una cola en serie: listar, crear, actualizar, mover, borrar, mostrar y árbol de carpetas. |
| `NotesHTML.swift` | Conversión entre texto y HTML de Notas: casillas ☐/☑ como texto y tablas `| a | b |` ↔ `<table>`. |
| `StickyExtras.swift` | Emojis rápidos (`Emojis`, `EmojiGrid`), categorías (`StickyCategory` en StickyStore, `CategoryUI` para crear/editar/elegir), `AttachmentBar` (etiquetas 📎) y `ClosureMenuItem`. |
| `HotKeys.swift` | Atajos globales con Carbon: ⇧⌘N y ⌃⌥N (nota nueva), ⌃⌥S (mostrar/ocultar). |
| `LaunchAgent.swift` | Agente de inicio, `Instance` (la copia de launchd tiene prioridad) y `Snapshot` (render a PNG). |

## Reglas de sincronización (aprendidas probando)

1. Las adhesivas nuevas solo salen de la carpeta **ADHESIVAS** de Notas. Las notas ya enlazadas se siguen por id estén en la carpeta que estén.
2. Una nota en «Recently Deleted» cuenta como borrada: la adhesiva se cierra sin volver a borrar nada.
3. Si cambian a la vez la adhesiva y Notas, gana la adhesiva.
4. Notas **no** acepta casillas reales por script (las convierte en viñetas y no expone si están marcadas): por eso van como texto ☐/☑.
5. Las tablas sí son tablas reales en Notas. Al leerlas se alinean con `NotesHTML.formatTable`.
6. Al sincronizar se lee `body` (HTML), no `plaintext`. Notas junta los espacios dobles.
7. `acc.folders()` devuelve todas las carpetas, también las subcarpetas; el padre se saca con `container().id()`.
8. `device_commit_files` / ediciones en remoto pueden tardar en verse: comprueba con `md5` antes de compilar.
9. Notas guarda los títulos como negrita grande (≥ 15 px título, ≥ 11 px encabezado) y el subtítulo igual que una negrita: `NotesHTML.formatLine` los deduce así.
10. Cambiar `body` por script **borra los adjuntos** de la nota: `setBody` en NotesSync los guarda en /private/tmp, cambia el texto y los vuelve a poner. `attachments()` repite cada adjunto: deduplicar por `contentIdentifier`.
11. Formato en el texto como Markdown (`# `, `## `, `**`, `*`), con las marcas ocultas al dibujar.
12. La categoría viaja como última línea «#NOMBRE-CON-GUIONES» (`CategoryTag`); Notas la deja como texto, no como etiqueta real.

## Pruebas

- Compila sin errores ni avisos.
- `--snapshot` para revisar el diseño.
- Sincronización: crear una nota «PRUEBA …» en la carpeta ADHESIVAS de Notas, esperar unos 25 s, mirar `notas.json` y borrarla al terminar.
- Atajos: con `CGEvent` solo si Pablo no está usando el Mac (desde el terminal no hay permiso: macOS descarta las teclas en silencio). Mirar el registro: `log show --last 5m --predicate 'subsystem == "com.pabloherraiz.adhesivas"' --info` → «Atajo recibido».
