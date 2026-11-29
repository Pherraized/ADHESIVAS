# ADHESIVAS · historial de la conversación de origen (29/11/2026)

Resumen de lo que Pablo pidió y decidió en el chat donde nació la app (versiones 1.0 a 1.5). Úsalo como contexto; las reglas de trabajo están en `CLAUDE.md`.

## Petición inicial
«Una app de nota adhesiva que esté siempre encima de todas las ventanas del escritorio, que pueda sincronizar con notas o añadir yo cuando quiera con un atajo de teclado; poder personalizar el color y la tipografía.»

## Decisiones, en orden
1. **Sincronizar con Apple Notas** (no iCloud propio ni Recordatorios). Varias notas a la vez. Atajo **⌃⌥N** (nota nueva) y ⌃⌥S (mostrar/ocultar).
2. **Montada como FAINDER**: proyecto Xcode en `~/Developer`, firmada con su certificado, CHANGELOG, git. Icono de **post-it realista**.
3. «No funciona añadir nota»: en realidad sí se creaba (probado con CGEvent), pero no se notaba. Solución: la nota aparece junto al ratón, con fundido, barra visible y «Escribe aquí…».
4. «El menú de arriba es feo, iconos aplastados»: botones redondos dibujados a mano, del mismo tamaño y **simétricos**.
5. «Tiene que arrancar con el ordenador y funcionar siempre»: agente de launchd con KeepAlive (se reabre si se cae).
6. «No veo la app y su icono»: su barra de menús está llena y macOS escondía el icono. Eligió **Dock + barra de menús**; al pulsar el icono del Dock se crea una nota.
7. **Delante o detrás de las apps** por nota (chincheta), y todas a la vez desde los menús.
8. **Ver la sincronización** con Notas e iCloud: nube con estado en cada nota. Su cuenta de Notas se llama **ICLOUD**.
9. **Courier por defecto.**
10. **Listas con casillas y tablas** como en Notas. Notas no deja crear casillas reales por script, así que eligió **☐/☑ como texto sincronizado**. Las tablas sí son reales.
11. **Elegir carpeta y subcarpeta de Notas** por nota (tiene Notas organizado en carpetas; p. ej. 🤡 PERSONAL › 📝 TEXTOS › CITAS) y carpeta para las nuevas. Las adhesivas nuevas que vienen de Notas siguen saliendo solo de la carpeta ADHESIVAS (para no llenar la pantalla).
12. Pasar el desarrollo a **Claude Code**: repo privado `Pherraized/ADHESIVAS` y Proyecto ADHESIVAS en claude.ai.

## Cosas observadas
- Pablo prueba la app en vivo mientras se trabaja: crea, colorea y borra notas. No le envíes clics sin avisar.
- Las ediciones que llegan al Mac desde la nube a veces tardan; comprobar con `md5` antes de compilar.
- Un `rm` fallido dejó un archivo `build` suelto; se arregló borrándolo desde una shell en el propio Mac.

## Pendiente al cerrar la conversación
- Verificar con ratón real el clic en ☐/☑ (`PlaceholderTextView.mouseDown`).
- Revisión general de solidez: sincronización (conflictos, notas borradas, carpetas), memoria, rendimiento con muchas notas, accesibilidad, y que compile sin avisos.
