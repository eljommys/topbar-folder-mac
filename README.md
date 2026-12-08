# Cajón by Racks

Un cajón para los iconos de la barra de menús de macOS. En inglés se llama *Drawer by Racks*; en el Mac aparece como «Cajón» o «Drawer», según el idioma del sistema.

**Descarga:** [eljommys.github.io/topbar-folder-mac](https://eljommys.github.io/topbar-folder-mac/) (español e inglés), firmada con Developer ID y notarizada por Apple.

Cada app pone su icono arriba y, cuando son muchos, macOS esconde los que no caben detrás de la cámara. El cajón los guarda en un desplegable y deja arriba solo los que tú elijas.

- **Una raya decide qué se ve.** Al abrirse, la app pone dos cosas en la barra: el icono del cajón y, a su izquierda, una raya fina │. Todo lo que quede a la izquierda de la raya se guarda en el cajón y deja de ocupar sitio; lo que quede a la derecha del cajón se queda a la vista.
- **Se ordena arrastrando, como siempre en macOS:** ⌘ + arrastrar un icono a un lado u otro de la raya. «Ordenar la barra» (en el cajón, en sus ajustes o con clic derecho en el icono) saca todos los iconos y marca la raya para que se vea dónde soltar; «Listo», ↩ o pulsar el cajón los vuelve a guardar. Al cambiar de modo, los iconos salen y entran deslizándose por detrás de la cámara. macOS recuerda dónde está cada icono.
- **La primera vez se guarda todo** menos el reloj y el Centro de Control (que macOS no deja mover): el cajón y la raya se colocan junto al Centro de Control. Lo que se quiera ver arriba se arrastra a la derecha del cajón.
- **Pulsar el cajón** abre un desplegable con los iconos guardados, tal y como se ven en la barra. Al elegir uno se abre su menú, como si lo hubieras pulsado arriba; al cerrarlo, el icono vuelve a guardarse. Al pasar el ratón se ve de qué app es.
- **Atajo:** ⌃⌥⌘B abre y cierra el cajón desde cualquier sitio (se cambia o se quita en los ajustes).
- **Clic derecho en el icono:** ordenar la barra, sacar o guardar los iconos, y salir.
- Al salir de la app, la raya desaparece con ella y todos los iconos vuelven a la barra.

Requiere macOS 14.2 o posterior. Probado en macOS 26.

## Compilar

Hace falta Xcode y [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
scripts/build.sh            # compila en Debug → "build.noindex/Build/Products/Debug/Drawer.app"
scripts/build.sh Release    # compila en Release
scripts/install.sh          # compila en Release, instala en /Applications y abre la app
```

También se puede abrir `Drawer.xcodeproj` en Xcode. El proyecto se genera desde `project.yml`; tras cambiarlo, ejecuta `xcodegen generate`.

El identificador (`com.rackslabs.drawer`) y el nombre en inglés se definen en `project.yml`; el nombre en español, en `App/InfoPlist.xcstrings`. Los textos de la interfaz, en español e inglés, están en `App/Localizable.xcstrings`. El icono se dibuja con `swift scripts/make-icon.swift AppStore/assets/icono-1024.png`.

Pruebas desde la terminal (solo en Debug):

```bash
APP="build.noindex/Build/Products/Debug/Drawer.app/Contents/MacOS/Drawer"
"$APP" --selftest estado              # permisos y todos los iconos de la barra, con su dueño (no toca la barra)
"$APP" --selftest barra /tmp/iconos   # pone la raya, esconde y saca los iconos y guarda la imagen de cada uno
"$APP" --selftest imagen /tmp/c.png   # dibuja el cajón con los iconos de verdad, en claro y en oscuro
"$APP" --selftest ajustes /tmp/a.png  # dibuja los ajustes en claro y en oscuro
open -n "build.noindex/Build/Products/Debug/Drawer.app" --args --selftest ax /tmp/ax.txt
                                      # lo que responde cada app por Accesibilidad, con los permisos de la app
```

Lanzada desde la terminal, la app usa los permisos de la terminal; con `open` usa los suyos (los que se le hayan dado a «Cajón»). La animación se puede probar con otra duración o velocidad: `-animationDuration 0.6 -animationFPS 30`.

`barra` dura unos tres segundos: los iconos de la izquierda de la raya desaparecen, vuelven y, al acabar la prueba, todo queda como estaba.

## Publicar una versión

```bash
scripts/release-dmg.sh --archive   # archiva, firma con Developer ID, notariza y crea docs/descargas/Drawer-<versión>.dmg
```

Igual que en el Portapapeles: espera a que Apple devuelva la app notarizada, comprueba que Gatekeeper la acepta, crea el DMG (con un acceso a Aplicaciones) y cambia el enlace y el número de versión de `docs/index.html`. La versión sale de `MARKETING_VERSION` en `project.yml`. Al subir `docs/` a `main`, GitHub Pages publica la web.

La web (`docs/`) es una sola página en español e inglés, con su política de privacidad: cada texto está en los dos idiomas (`lang="es"` y `lang="en"`) y `docs/idioma.js` muestra el del navegador (cualquier idioma que no sea español, en inglés), el de `?lang=es|en` o el elegido con los botones ES/EN, que se recuerda.

## Cómo funciona

| Pieza | Dónde | Qué hace |
| --- | --- | --- |
| Cajón y raya | `App/MenuBar/Bar.swift` | Los dos iconos propios, los modos (guardado, a la vista, ordenando), qué iconos quedan a cada lado y abrir un icono guardado. |
| Iconos de la barra | `App/MenuBar/MenuBarItems.swift` | Lee las ventanas de la barra de menús y averigua de qué app es cada una. |
| Imágenes | `App/MenuBar/ItemImages.swift` | Copia el dibujo de cada icono, recorta los márgenes y decide si es monocromo. |
| Interfaz | `App/UI`, `App/DrawerApp.swift` | El desplegable (panel flotante bajo el icono que no le quita el foco a tu app), los ajustes y el aviso de ordenar. |
| Permisos | `App/Permissions.swift` | Accesibilidad y Grabación de pantalla, y el clic por ti cuando no se puede pulsar por Accesibilidad. |
| Atajo | `App/HotKey.swift` | Atajo global con la API de Carbon, sin permisos. Por defecto ⌃⌥⌘B. |
| Siempre abierta | `App/KeepAlive.swift` | El mismo agente de macOS que el Mezclador y el Portapapeles; una sola copia en marcha; registro técnico. |

Decisiones que conviene conocer:

- **La animación** estira o encoge la raya poco a poco, a 30 imágenes por segundo durante 0,6 s: es lo más que aguanta la barra de macOS 26 (medido: a 40 o más deja de mover los iconos a mitad de camino y luego salta al final). Al sacar los iconos, macOS tarda en volver a colocar los que estaban fuera de la pantalla: primero se dejan justo detrás de la cámara y, cuando están ahí, se deslizan.
- **Esconder = estirar la raya.** No hay forma oficial de esconder el icono de otra app. La raya es un icono propio vacío: al guardar, mide 10 000 puntos y empuja todo lo que tiene a su izquierda fuera de la pantalla; al sacar los iconos, vuelve a medir 14. Es lo mismo que hacen Hidden Bar o Ice, y funciona con cualquier app porque los iconos ni se enteran.
- **Si la raya acaba a la derecha del cajón** (por arrastrarla con ⌘), estirarla escondería el propio cajón. La app lo detecta, deja todo a la vista y avisa en el desplegable de cómo arreglarlo.
- **En macOS 26 todos los iconos son ventanas del Centro de Control.** Las ventanas ya no dicen de qué app son, así que se averigua de tres formas, de mejor a peor: por Accesibilidad (cada app publica sus iconos en `AXExtrasMenuBar`, con su posición, y se casan por posición); por el nombre de la ventana, que muchas apps ponen con su identificador (`com.rackslabs.mixer.statusitem`); y, para los de macOS, por su nombre (`WiFi`, `Battery`, `FocusModes`…). Antes de macOS 26 la ventana es de la propia app.
- **Abrir un icono guardado** es sacar los iconos un momento, esperar a que el icono esté en pantalla, pulsarlo (`AXPress` por Accesibilidad o, si no se puede, un clic de verdad, y el ratón vuelve a su sitio) y volver a guardarlos cuando se cierra su menú. Para saber si sigue abierto, se mira cada cuarto de segundo si la app tiene alguna ventana por encima de la barra de menús que no sea un icono. Si en 2 s no aparece ningún menú, se guardan igualmente.
- **Las imágenes** se copian con `CGWindowListCreateImageFromArray`, que funciona también con los iconos escondidos fuera de la pantalla. Swift ya no deja llamarla directamente (pide ScreenCaptureKit), así que se busca en tiempo de ejecución. Los iconos monocromos (casi todos) se dibujan con el color del texto, para que se vean en claro y en oscuro; los de color, tal cual. Se guarda la última imagen buena de cada icono: con la barra escondida (una app a pantalla completa) macOS no los dibuja.
- **Lo que macOS no deja esconder:** el reloj, el Centro de Control y el aviso de micrófono o cámara en uso, que se queda a la vista aunque esté a la izquierda de la raya. No salen en el cajón.
- **Sin sandbox.** Hace falta para leer las ventanas de otras apps, preguntarles por sus iconos y pulsarlos. Por eso no puede ir a la App Store: se distribuye firmada con Developer ID.

## Permisos

Ninguno es obligatorio; el cajón los pide desde sus ajustes.

- **Accesibilidad** (Ajustes del Sistema › Privacidad y seguridad › Accesibilidad): para saber de qué app es cada icono y pulsarlo por ti al elegirlo en el cajón. Sin él, elegir un icono solo saca los iconos guardados a la barra para que lo pulses tú. Como en el Portapapeles, macOS solo deja mandar clics a los procesos que arrancan con el permiso: al darlo, la app se reinicia sola y vuelve a abrir el cajón.
- **Grabación de pantalla**: para enseñar cada icono tal y como se ve arriba. Solo se copia el dibujo de los iconos; no se graba ni se guarda nada. Sin él, el cajón enseña el símbolo del icono de macOS o el icono de la app, y un interrogante si no sabe de quién es. macOS pide reabrir la app al darlo.

## Siempre abierta

Igual que en el Mezclador y el Portapapeles: «Mantener siempre abierto» registra un agente de macOS (`SMAppService.agent`, archivo `App/LaunchAgents/com.rackslabs.drawer.agent.plist`) que abre la app al iniciar sesión y la vuelve a abrir si se cierra por cualquier motivo. La única forma de cerrarla del todo es «Salir del cajón», que termina con código 0; cualquier otro cierre termina con 1 y macOS la reabre en segundos.

La app guarda un registro técnico en `~/Library/Application Support/Drawer/registro.log`: arranques, cierres con su motivo, cambios de modo de la barra, iconos abiertos desde el cajón y si la raya quedó mal colocada. `vivo.txt`, en la misma carpeta, se actualiza cada minuto.

## Limitaciones conocidas

- Abrir un icono desde el cajón lo saca a la barra un instante: los iconos guardados aparecen a la izquierda de la raya mientras su menú está abierto. Si son muchos, los del extremo pueden quedar tras la cámara; el menú se abre igual, debajo.
- Con varias pantallas, si hay una a la izquierda de la principal, los iconos escondidos pueden asomar en ella.
- Algunas apps cambian su icono por otro nuevo (al reiniciarse, por ejemplo). Hasta que se vuelva a ver en la barra, el cajón enseña el icono de la app en vez de su dibujo.
- macOS 26 tiene en Ajustes del Sistema › Barra de menús una lista para quitar del todo los iconos de cada app. Lo que se quite ahí no está en la barra y tampoco sale en el cajón.
