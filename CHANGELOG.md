# ADHESIVAS · historial de versiones

## 1.11 · 30/11/2026 — Categorías también en Notas
- Cada nota con categoría lleva en Notas una última línea con su etiqueta: «#MAKERS», «#LOCK-AND-STOCK» (sin espacios). Así se ve y se busca en el iPhone. En la adhesiva esa línea no aparece: la categoría ya sale arriba (probado con Notas: se envía, se lee y se reconoce la categoría).
- Funciona en los dos sentidos: si en Notas cambias la etiqueta por la de otra categoría, la adhesiva cambia de categoría y de color; si la borras, se queda sin categoría.
- En Notas es texto que se puede buscar, no una etiqueta de la lista de etiquetas de Notas (Notas solo las crea cuando las escribes a mano).

## 1.10 · 30/11/2026 — Categorías a la vista
- Botón 🏷 en la barra para elegir la categoría de cada nota (antes estaba escondida dentro de 🎨). La barra queda: ✕ 📌 | 🏷 🎨 Aa ☑ 📎 😀 | ☁︎ ＋ (probado con captura).
- La categoría se ve arriba como una etiqueta con fondo y bordes redondeados (probado con captura).
- Clic derecho sobre la nota: Categoría y Color al principio del menú.
- Creadas las categorías de Pablo: 🟢 LOCK AND STOCK (verde) y 🔴 MAKERS (rojo).

## 1.9 · 30/11/2026 — Nota nueva con ⇧⌘N
- Nota nueva con ⇧⌘N desde cualquier app (lo pidió Pablo: ⌃⌥N no le funcionaba). ⌃⌥N sigue también. Ojo: mientras ADHESIVAS está abierta, ⇧⌘N ya no hace «Nueva carpeta» en el Finder ni «Nueva ventana privada» en Safari o Chrome. (probado: Pablo lo pulsó y la nota salió lista para escribir).

## 1.8 · 30/11/2026 — Mover la nota desde cualquier sitio
- La nota se mueve arrastrando desde cualquier zona sin texto (márgenes, el hueco bajo el texto, la franja de abajo) y, si no la estás editando, también desde encima del texto. Un clic sin arrastrar pone el cursor donde pinchas. Mientras escribes en ella, arrastrar sobre el texto sigue seleccionando. (probado por Pablo con el ratón).
- La barra de botones se distingue del papel: franja algo más oscura, línea debajo y separadores entre los tres grupos (✕ 📌 | 🎨 Aa ☑ 📎 😀 | ☁︎ ＋) (probado con captura).

## 1.7 · 29/11/2026 — Categorías, formato, emojis y adjuntos
- **Categorías:** cada nota puede tener una categoría con emoji, nombre y color (por ejemplo «🟢 MAKERS» en verde o «🔴 BLOQUEADO» en rojo). Se ve arriba en la nota cuando no tienes el ratón encima (probado con captura). Se crean y editan en 🎨 › Categoría, o en el menú ADHESIVAS › Categorías. Al cambiar el color de una categoría cambian todas sus notas.
- «Nota nueva en ›» (una categoría) y «Ver solo ›» (solo las notas de una categoría, con cuántas hay) en el menú de la app, en el de la barra de menús y en el del Dock. Si estás viendo una categoría, ⌃⌥N crea la nota en esa categoría.
- **Colores:** nuevo rojo y «Otro color…» para elegir cualquiera (probado con captura).
- **Formato mínimo:** botón Aa › Título (⌥⌘1), Encabezado (⌥⌘2), Texto normal (⌥⌘0), Negrita (⌘B) y Cursiva (⌘I). Las marcas no se ven en la nota (probado con captura). En Notas salen como título, negrita y cursiva de verdad, y lo que pongas en negrita o cursiva en Notas llega a la adhesiva (probado en los dos sentidos con Notas). No hay «Subtítulo»: Notas lo guarda igual que una negrita y se convertiría en negrita.
- **Emojis:** botón 😀 con 32 emojis a un clic y «Más emojis y símbolos…» (⌃⌘Espacio). Los nombres de categoría también llevan emoji.
- **Adjuntos:** botón 📎 (⇧⌘A), o arrastra o pega archivos en la nota (arrastrar, probado por Pablo). Salen abajo como etiquetas: clic para abrir, clic derecho para mostrar en el Finder o quitar. Se guardan también en Notas como adjuntos reales (probado con Notas). Los que añadas en Notas o en el iPhone aparecen en la adhesiva (probado); al pulsarlos se abre la nota en Notas.
- **Arreglado un fallo grave que ya existía:** al escribir en una adhesiva, Notas borraba los adjuntos de esa nota (por ejemplo una foto añadida en el iPhone). Ahora se apartan antes de cambiar el texto y se vuelven a poner (probado con Notas).
- Atajos ⌃⌥N y ⌃⌥S registrados de otra forma más fiable, y cada pulsación queda anotada en el registro (Consola) para poder ver si llega.
- La barra de la nota ahora es: ✕ 📌 | 🎨 Aa ☑ 📎 😀 | ☁︎ ＋. La tabla está en Aa (o ⌥⌘T). Las notas tienen un ancho mínimo de 250.

## 1.6 · 29/11/2026 — Más rápida y más sólida
Compilada e instalada en el Mac sin errores ni avisos (probado). Sincronización probada con una nota «PRUEBA»: llega con casilla y tabla, un cambio hecho en Notas llega a la adhesiva y, al borrarla en Notas, la adhesiva se cierra (probado). ⌃⌥N y ⌃⌥S quedan registrados sin conflicto con otras apps (probado); falta que Pablo pulse ⌃⌥N con el teclado real.

Más rápida:
- Escribir en notas largas va más fluido: en cada tecla solo se vuelve a dar estilo (casillas, tablas) al párrafo que cambias, no a toda la nota.
- La sincronización cada 20 s ya no descarga todas las notas: pregunta a Notas la fecha de cada una y solo baja las que han cambiado. Con notas con imágenes se nota mucho.
- El texto que llega de Notas se procesa en segundo plano, sin frenar la pantalla ni el teclado.
- ⌃⌥N abre la nota sin esperas intermedias.
- Si Notas devolvía muchos errores de golpe, la sincronización podía quedarse esperando; ya no.
- Registro de diagnóstico en la app Consola (subsistema com.pabloherraiz.adhesivas): atajos, notas nuevas y errores con Notas.

Más sólida (revisión de todo el código):
- Clic en ☐/☑ más fiable: ahora solo marca si pinchas sobre la casilla (antes también acertaba en el espacio de después y en el margen), un doble clic ya no la marca y desmarca a la vez, ⇧ o ⌘ + clic seleccionan texto como siempre, y ⌘Z deshace solo la casilla. Preparado para el motor de texto nuevo de macOS (TextKit 2).
- Si cambias a la vez una adhesiva y la misma nota en Notas (por ejemplo en el iPhone), sigue ganando la adhesiva, pero lo que había en Notas ya no se pierde: se guarda en una nota nueva «COPIA DE NOTAS (conflicto fecha hora)» en la misma carpeta.
- Una nota ya no desaparece por un fallo puntual al leer Notas: tiene que faltar en dos lecturas seguidas (unos 40 s). Tampoco se cierra si estabas escribiendo en ella en ese momento.
- Los cambios que no llegaron a Notas (por un error, o porque la app se cerró antes de sincronizar) se vuelven a enviar solos en la siguiente sincronización. Antes se quedaban solo en el Mac hasta que volvías a escribir en la nota.
- Si eliminas una adhesiva justo mientras se está guardando en Notas, ya no reaparece: la nota se borra en Notas en cuanto termina de crearse.
- Una adhesiva eliminada ya no vuelve a aparecer unos segundos después si coincidía con una sincronización en marcha.
- Si Notas se queda colgada, la sincronización ya no se bloquea para siempre: se corta a los 90 s, avisa «Notas no responde» y lo reintenta. Tampoco se acumulan lecturas si Notas va lenta.
- Si notas.json se estropea, se aparta una copia («AAAAMMDD notas dañado HHmmss.json», en la misma carpeta) en vez de perderlo al guardar.
- Con las notas ocultas (⌃⌥S), una nota nueva que llega de Notas ya no hace aparecer todas.
- Al cerrar sesión o desactivar «Arrancar con el Mac», la app se cierra como con «Salir», guardando lo pendiente.
- ⌘Z ya no falla después de que una nota cambie desde Notas.
- Si otra app ya usa ⌃⌥N o ⌃⌥S, el menú de la barra lo avisa (antes no funcionaba sin decir nada).
- VoiceOver puede pulsar los botones de la barra de cada nota, y lee su estado (chincheta, nube).
- En el menú Edición, «Cerrar nota» (⌘W) pasa a llamarse «Eliminar nota», que es lo que hace.

## 1.5 · 29/11/2026 — Carpetas y subcarpetas de Notas
- Cada nota se puede guardar en cualquier carpeta o subcarpeta de Notas: menú de la nube › «Guardar en», con el árbol de carpetas. Si la nota ya existe, se mueve allí.
- «Carpeta de Notas para notas nuevas» en el menú ADHESIVAS, y «Usar esta carpeta para notas nuevas» en cada nota.
- Si mueves una nota de carpeta en Notas, la adhesiva sigue enlazada y lo sabe (probado). Si la borras en Notas, esté en la carpeta que esté, la adhesiva desaparece (probado).
- La nube abre un menú: estado y carpeta, «Abrir en Notas», «Sincronizar ahora», «Guardar en».
- Las adhesivas nuevas que nacen en Notas siguen saliendo solo de la carpeta ADHESIVAS, para no llenar la pantalla con todas tus notas.
- Proyecto preparado para Claude Code: CLAUDE.md completo y docs/PROYECTO.md.

## 1.4 · 29/11/2026 — Listas con casillas y tablas
- Listas con casillas ☐/☑: botón de lista en la barra o ⇧⌘L (como en Notas). Intro crea otra casilla; Intro en una casilla vacía termina la lista. Las marcadas se ven tachadas (probado con captura). Clic en la casilla para marcarla (pendiente de que lo pruebe Pablo).
- En Notas las casillas llegan como texto ☐/☑, que se ve en el Mac y en el iPhone y se sincroniza en los dos sentidos. Notas no deja crear casillas de verdad desde otra app.
- Tablas: botón de tabla o ⌥⌘T. En la adhesiva se ven como filas «| a | b |» en letra de ancho fijo; en Notas son tablas de verdad, y las tablas hechas en Notas llegan alineadas a la adhesiva (probado en los dos sentidos). Tab salta a la celda siguiente; Intro añade fila; Intro en una fila vacía termina la tabla.
- Al insertar una tabla con el cursor dentro de otra, la nueva va debajo y no parte la fila.
- La sincronización lee el HTML de Notas en vez del texto plano.

## 1.3 · 29/11/2026 — Delante o detrás, estado de sincronización y Courier
- Chincheta en cada nota: delante de todas las apps (como un post-it) o detrás de las apps, sobre el escritorio. En el menú de la app y en el del Dock: «Todas delante» / «Todas detrás».
- Nube en cada nota con el estado: sin guardar en Notas, sincronizando, sincronizada (con hora) o error. Al pulsarla con la nota sincronizada, la abre en Notas. Su texto de ayuda dice dónde está: Notas › ICLOUD › ADHESIVAS.
- Los menús muestran la última sincronización y la cuenta (ICLOUD).
- Courier por defecto en las notas nuevas (también Courier New en la lista).
- Barra simétrica de 6 botones: ✕ y chincheta | color y letra | nube y + (probado con captura).

## 1.2 · 29/11/2026 — Icono en el Dock
- ADHESIVAS aparece en el Dock con su icono de post-it (probado: macOS la registra como app con Dock). Al pulsar el icono se crea una nota nueva; con clic derecho, menú con Nota nueva, Mostrar/Ocultar y Sincronizar.
- Se mantiene el icono pequeño de la barra de menús (en tu barra, muy llena, macOS puede esconderlo).
- Menú de la app arriba: Acerca de, Nota nueva (⌘N), Mostrar u ocultar (⌃⌥S), Sincronizar, Ocultar y Salir.

## 1.1 · 29/11/2026 — Nota nueva visible, barra rediseñada y siempre abierta
- La nota nueva aparece junto al puntero del ratón, con un fundido, la barra visible y el texto «Escribe aquí…» para saber que puedes escribir al momento (probado: ⌃⌥N crea la nota y lo que tecleas entra en ella).
- Barra superior nueva: cuatro botones redondos del mismo tamaño con iconos centrados y sin deformar; ✕ a la izquierda, ＋ a la derecha y color y letra en el centro (probado con captura).
- Arranca sola al iniciar sesión y, si se cierra de forma inesperada, se vuelve a abrir en segundos (probado: tras forzar el cierre, se reabrió sola). Con «Salir» se queda cerrada hasta el siguiente inicio.
- Solo puede haber una copia abierta a la vez.
- Quitado un recuadro que se veía en la sombra de la esquina inferior derecha.

## 1.0 · 29/11/2026 — Primera versión
- Notas adhesivas siempre encima de todas las ventanas, en todos los escritorios y sobre apps a pantalla completa (probado).
- ⌃⌥N crea una nota nueva desde cualquier app; ⌃⌥S muestra u oculta todas (compila; pendiente de prueba con teclado real).
- Aspecto de post-it: franja adhesiva, grano de papel, sombra y esquina doblada (probado).
- Color y tipografía por nota desde la barra que aparece al pasar el ratón; «Otra fuente…» abre el panel de fuentes; «Usar este estilo para notas nuevas» (probado por Pablo).
- Mover arrastrando la barra superior; redimensionar desde la esquina doblada.
- Sincronización con la carpeta «ADHESIVAS» de Notas, en ambos sentidos: nota creada en Notas → aparece adhesiva; adhesiva escrita → nota en Notas; borrada en Notas → desaparece la adhesiva (probado).
- Icono de la barra de menús con «Abrir al iniciar sesión».
