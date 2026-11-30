# ADHESIVAS · proyecto

## Visión
Notas adhesivas rápidas en el Mac, con aspecto de post-it real y siempre a mano (⇧⌘N desde cualquier app; antes ⌃⌥N), guardadas en Notas de iCloud para verlas también en el iPhone.

## Decisiones de Pablo
- Sincronización con Apple Notas (cuenta ICLOUD), varias notas a la vez y ⇧⌘N para crear (30/11/2026, aunque se lo quite al Finder y a los navegadores).
- Montada como FAINDER: proyecto Xcode en ~/Developer, firmada, CHANGELOG y git; desarrollo en Claude Code.
- Icono de post-it realista; Dock y barra de menús.
- Arranca con el Mac y se reabre sola si se cae.
- Cada nota delante de todo o detrás de las apps (chincheta).
- Courier por defecto.
- Casillas ☐/☑ como texto sincronizado (Notas no permite casillas reales por script); tablas reales.
- Elegir la carpeta o subcarpeta de Notas de cada nota y la carpeta de las nuevas.
- 1.7: categorías con emoji, nombre y color (solo en este Mac), formato mínimo (título, encabezado, negrita, cursiva), emojis rápidos y adjuntos sincronizados con Notas.

## Pendientes / ideas
- ⌃⌥N: Pablo dice que no funciona (29/11/2026). Cambiado en 1.7 el destino de Carbon a GetEventDispatcherTarget y añadido registro «Atajo recibido». Desde el terminal no se pueden enviar teclas (sin permiso): lo tiene que probar Pablo.
- Categorías solo en este Mac: ¿sincronizarlas con Notas (por ejemplo como carpeta o etiqueta #)?
- Que Pablo pruebe el clic en ☐/☑ (reescrito en 1.6, no verificado con ratón real).
- Regla 3: en conflicto se guarda «COPIA DE NOTAS (conflicto …)»; regla 2 se queda como está (decisión de Pablo, 29/11/2026).
- Sincronizar el estilo (color, letra y posición) entre Macs: ahora solo es local.
- Firma Developer ID y notarización si se comparte con el equipo.
- App de iPhone propia (hoy se ven en Notas).
