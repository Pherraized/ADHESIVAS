# ADHESIVAS · instrucciones para Claude

Mismas reglas de trabajo con Pablo que en `~/Developer/FAINDER/CLAUDE.md` (español, asesor crítico, [Seguro]/[Probable]/[Suposición], probar antes de decir que funciona).

- Proyecto: `ADHESIVAS.xcodeproj`, esquema `ADHESIVAS`, código en `ADHESIVAS/*.swift` (AppKit, sin SwiftUI).
- Bundle id `com.pabloherraiz.adhesivas`; firma «Apple Development: pabloherraiz@me.com (Y377SFLYT7)», hardened runtime + entitlement de Apple Events. Nunca firma ad-hoc.
- App de barra de menús (`LSUIElement`). Atajos Carbon en `HotKeys.swift`: ⌃⌥N (id 1), ⌃⌥S (id 2).
- Sync con Notas en `NotesSync.swift` vía `osascript -l JavaScript`, carpeta «ADHESIVAS» de la cuenta por defecto. Gana lo local si ambos cambian.
- Datos locales: `~/Library/Application Support/ADHESIVAS/notas.json`. Preferencias por defecto en UserDefaults (`defaultColor`, `defaultFont`, `defaultFontSize`).
- Icono: `ADHESIVAS/AppIcon.icon` (capa `postit.png` generada con `tools/icono/make_icon.py`).
- Compilar e instalar: `xcodebuild -project ADHESIVAS.xcodeproj -scheme ADHESIVAS -configuration Release -derivedDataPath build build`, luego copiar a /Applications como en FAINDER.
