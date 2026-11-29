# ADHESIVAS · proyecto

## Visión
Notas adhesivas rápidas en el Mac, con aspecto de post-it real y siempre a mano (⌃⌥N desde cualquier app), guardadas en Notas de iCloud para verlas también en el iPhone.

## Decisiones de Pablo
- Sincronización con Apple Notas (cuenta ICLOUD), varias notas a la vez y ⌃⌥N para crear.
- Montada como FAINDER: proyecto Xcode en ~/Developer, firmada, CHANGELOG y git; desarrollo en Claude Code.
- Icono de post-it realista; Dock y barra de menús.
- Arranca con el Mac y se reabre sola si se cae.
- Cada nota delante de todo o detrás de las apps (chincheta).
- Courier por defecto.
- Casillas ☐/☑ como texto sincronizado (Notas no permite casillas reales por script); tablas reales.
- Elegir la carpeta o subcarpeta de Notas de cada nota y la carpeta de las nuevas.

## Pendientes / ideas
- 1.6 (rama `claude/project-thread-lex0ta`): compilar, instalar y probar en el Mac; lista en `docs/20261129 revision 1.5.md`.
- Que Pablo pruebe el clic en ☐/☑ (reescrito en 1.6, no verificado con ratón real).
- Decidir: qué hacer con lo escrito en el iPhone cuando gana la adhesiva (regla 3) y con cambios sin subir de una nota borrada en Notas (regla 2).
- Sincronizar el estilo (color, letra y posición) entre Macs: ahora solo es local.
- Firma Developer ID y notarización si se comparte con el equipo.
- App de iPhone propia (hoy se ven en Notas).
