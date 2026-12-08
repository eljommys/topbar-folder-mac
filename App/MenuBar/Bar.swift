import AppKit
import Observation

/// El icono del cajón y la raya que separa los iconos que se ven de los que se guardan.
///
/// Todo lo que queda a la izquierda de la raya se guarda en el cajón: la raya se estira hasta medir
/// más que la pantalla y empuja esos iconos fuera, por la izquierda. Lo que queda a su derecha se
/// sigue viendo. Para cambiar un icono de lado se arrastra con ⌘, como siempre en macOS, y macOS
/// recuerda dónde está cada uno.
///
///     [iconos guardados…] │ [cajón] [iconos a la vista…] [Centro de Control] [reloj]
@Observable
final class Bar {
    enum Mode: Equatable {
        /// La raya estirada: los iconos de su izquierda, fuera de la pantalla.
        case hiding
        /// Todo a la vista un momento, para abrir uno de los iconos guardados.
        case revealed
        /// Todo a la vista y la raya marcada, para ordenar con ⌘ + arrastrar.
        case arranging
    }

    private(set) var mode: Mode = .revealed
    /// Iconos guardados en el cajón (a la izquierda de la raya), de izquierda a derecha.
    private(set) var hiddenItems: [MenuBarItem] = []
    /// Iconos a la vista (a la derecha de la raya).
    private(set) var visibleItems: [MenuBarItem] = []
    /// La raya ha quedado a la derecha del icono del cajón: si se estirase, escondería el cajón.
    private(set) var isMisordered = false
    /// Cambia cada vez que llegan imágenes o dueños nuevos, para que la vista se redibuje.
    private(set) var revision = 0

    @ObservationIgnored let drawerItem: NSStatusItem
    @ObservationIgnored let separatorItem: NSStatusItem
    @ObservationIgnored var onModeChange: (Mode) -> Void = { _ in }
    @ObservationIgnored private var closeWatcher: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    static let drawerName = "com.rackslabs.drawer.button"
    static let separatorName = "com.rackslabs.drawer.separator"
    /// Más ancho que cualquier pantalla: basta para sacar de ella todo lo que quede a la izquierda.
    private static let hidingLength: CGFloat = 10_000
    private static let separatorLength: CGFloat = 14

    init() {
        // macOS coloca los iconos nuevos a la izquierda del todo. La primera vez, el cajón va justo a la
        // izquierda del Centro de Control y la raya justo a su izquierda: así, al empezar, todo lo demás
        // queda guardado. La posición es la distancia al borde derecho, y algunas apps se guardan muy
        // pegadas (Wispr Flow, a 40): por eso valores tan bajos. Luego cada uno se arrastra con ⌘ adonde
        // se quiera, y macOS lo recuerda.
        let defaults = UserDefaults.standard
        for (name, position, firstVersion) in [(Self.drawerName, 4.0, 140.0), (Self.separatorName, 5.0, 150.0)] {
            let key = "NSStatusItem Preferred Position \(name)"
            let saved = defaults.object(forKey: key) as? Double
            // La primera compilación los ponía más a la izquierda; si no se han movido a mano, se corrigen.
            if saved == nil || saved == firstVersion { defaults.set(position, forKey: key) }
        }
        separatorItem = NSStatusBar.system.statusItem(withLength: Self.separatorLength)
        separatorItem.autosaveName = Self.separatorName
        separatorItem.behavior = []
        drawerItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        drawerItem.autosaveName = Self.drawerName
        drawerItem.behavior = []

        if let button = separatorItem.button {
            button.image = Self.separatorImage()
            button.imagePosition = .imageOnly
            button.toolTip = String(localized: "Lo que quede a la izquierda de esta raya se guarda en el cajón")
            button.setAccessibilityLabel(String(localized: "Separador del cajón"))
        }
        if let button = drawerItem.button {
            let image = NSImage(systemSymbolName: "tray.full", accessibilityDescription: String(localized: "Cajón"))
            image?.isTemplate = true
            button.image = image
            button.toolTip = String(localized: "Cajón")
        }

        // La barra se recoloca al abrir o cerrar apps con icono, al cambiar de pantalla o al arrastrar.
        let center = NotificationCenter.default
        for window in [drawerItem.button?.window, separatorItem.button?.window].compactMap({ $0 }) {
            observers.append(center.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
                self?.scheduleOrderCheck()
            })
        }
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleOrderCheck()
        })
    }

    // MARK: Modos

    /// `animated`: los iconos entran y salen deslizándose. Al abrir un icono guardado no se anima, para
    /// pulsarlo en cuanto esté quieto.
    func setMode(_ newMode: Mode, animated: Bool = true) {
        closeWatcher?.invalidate()
        closeWatcher = nil
        var target = newMode
        // Con la raya a la derecha del cajón, estirarla escondería el propio cajón.
        if target == .hiding, checkOrder() { target = .revealed }
        let changed = target != mode
        let wasHiding = mode == .hiding
        mode = target
        // Solo se anima al pasar de guardado a la vista o al revés; entre «a la vista» y «ordenando»
        // los iconos no se mueven.
        apply(animated: animated && changed && wasHiding != (target == .hiding))
        if changed {
            Diagnostics.log("barra: \(Self.describe(target))")
            onModeChange(target)
        }
        // Al quedar todo a la vista, se aprovecha para capturar las imágenes de los iconos.
        if target != .hiding {
            let delay = animated ? Self.animationDuration + 0.5 : 0.4
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh(capture: true) }
        }
    }

    private func apply(animated: Bool = false) {
        drawerItem.button?.appearsDisabled = false
        drawerItem.button?.highlight(mode == .arranging)
        animation?.invalidate()
        animation = nil
        let hiding = mode == .hiding
        if !hiding {
            separatorItem.button?.image = Self.separatorImage(strong: mode == .arranging || isMisordered)
        }
        let finalLength = hiding ? Self.hidingLength : Self.separatorLength
        guard animated, let offscreen = offscreenLength else {
            separatorItem.length = finalLength
            if hiding { separatorItem.button?.image = nil }
            return
        }
        // La raya crece (o encoge) entre su ancho normal y lo justo para sacar los iconos de la zona visible;
        // los iconos guardados la siguen. Al guardar, acelera hacia el final (se van); al sacarlos, frena al
        // llegar (se posan).
        let from = hiding ? min(separatorItem.length, offscreen) : offscreen
        let to = hiding ? offscreen : Self.separatorLength
        separatorItem.length = from
        let run = { [weak self] in
            guard let self else { return }
            let start = CACurrentMediaTime()
            // A 30 imágenes por segundo, que es lo más que aguanta la barra de macOS 26: medido, a 40 o más
            // deja de recolocar los iconos a mitad de camino y medio segundo después salta al final.
            let timer = Timer(timeInterval: 1.0 / Self.animationFPS, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                let t = min(1, (CACurrentMediaTime() - start) / Self.animationDuration)
                // Suave al empezar y al acabar: el movimiento se reparte entre todos los fotogramas.
                let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                self.separatorItem.length = from + (to - from) * CGFloat(eased)
                guard t >= 1 else { return }
                timer.invalidate()
                self.animation = nil
                self.separatorItem.length = finalLength
                if hiding { self.separatorItem.button?.image = nil }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.animation = timer
        }
        guard !hiding, let nearest = hiddenItems.last?.windowID else { run(); return }
        // Los iconos escondidos están fuera de la pantalla y macOS tarda un poco en volver a colocarlos:
        // primero se dejan justo detrás de la cámara, se espera a que estén ahí y luego se deslizan.
        let deadline = Date().addingTimeInterval(0.6)
        let wait = Timer(timeInterval: 0.03, repeats: true) { [weak self] timer in
            guard let self, self.mode != .hiding else { timer.invalidate(); return }
            let screenLeft = NSScreen.screens.first?.frame.minX ?? 0
            let placed = MenuBarItems.frame(of: nearest).map { $0.maxX > screenLeft } ?? true
            guard placed || Date() > deadline else { return }
            timer.invalidate()
            run()
        }
        RunLoop.main.add(wait, forMode: .common)
        animation = wait
    }

    @ObservationIgnored private var animation: Timer?
    // Se pueden cambiar para probar: `Drawer -animationDuration 0.6 -animationFPS 60`.
    private static let animationDuration: TimeInterval = {
        let value = UserDefaults.standard.double(forKey: "animationDuration")
        return value > 0 ? value : 0.6
    }()
    private static let animationFPS: Double = {
        let value = UserDefaults.standard.double(forKey: "animationFPS")
        return value > 0 ? value : 30
    }()

    /// Lo que tiene que medir la raya para sacar de la zona visible de los iconos todo lo que tiene a su
    /// izquierda: de su borde derecho (que no se mueve) al borde izquierdo de esa zona. Con notch, esa zona
    /// empieza a la derecha de la cámara: los iconos entran y salen por detrás de ella. macOS no coloca
    /// iconos a la izquierda de la cámara, así que animar más allá no se vería.
    private var offscreenLength: CGFloat? {
        guard let window = separatorItem.button?.window,
              let screen = window.screen ?? NSScreen.screens.first else { return nil }
        let left = screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX
        let length = window.frame.maxX - left
        return length > Self.separatorLength * 2 ? length : nil
    }

    // MARK: Qué iconos hay a cada lado

    /// Las ventanas de los dos iconos propios, que no cuentan como iconos de otras apps.
    private var ownWindows: Set<CGWindowID> {
        // En macOS 26 la ventana de un icono no es la del Centro de Control que lo dibuja: su número no
        // siempre es un número de ventana de CoreGraphics. Esos se descartan aquí y se quitan por posición.
        Set([drawerItem.button?.window, separatorItem.button?.window].compactMap { window in
            window.flatMap { CGWindowID(exactly: $0.windowNumber) }
        })
    }

    /// Vuelve a mirar la barra. `capture`: además, guarda la imagen de cada icono (si hay permiso).
    func refresh(capture: Bool = false, completion: (() -> Void)? = nil) {
        let separatorFrame = separatorItem.button?.window?.frame
        let drawerFrame = drawerItem.button?.window?.frame
        var items = MenuBarItems.list(excluding: ownWindows)
        // En macOS 26 las ventanas de los iconos son del Centro de Control y pueden no coincidir en número
        // con las nuestras: se quitan también por posición.
        items.removeAll { item in
            [separatorFrame, drawerFrame].contains { frame in
                guard let frame else { return false }
                return abs(item.frame.minX - frame.minX) < 1 && abs(item.frame.width - frame.width) < 1
            }
        }
        if capture { ItemImages.shared.capture(items) }
        split(ItemOwners.shared.annotate(items), separatorFrame: separatorFrame)
        ItemOwners.shared.refresh(items) { [weak self] in
            guard let self else { return }
            self.split(ItemOwners.shared.annotate(items), separatorFrame: separatorFrame)
            completion?()
        }
    }

    private func split(_ items: [MenuBarItem], separatorFrame: CGRect?) {
        guard let separatorFrame else {
            hiddenItems = []
            visibleItems = items
            revision += 1
            return
        }
        // La raya puede medir 10 000 puntos: lo que cuenta es su borde derecho.
        let edge = separatorFrame.maxX
        hiddenItems = items.filter { $0.frame.midX < edge && !$0.isFixed }
        visibleItems = items.filter { $0.frame.midX >= edge || $0.isFixed }
        revision += 1
    }

    // MARK: Orden de la raya y el cajón

    @ObservationIgnored private var orderCheck: DispatchWorkItem?

    private func scheduleOrderCheck() {
        orderCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let wasMisordered = self.isMisordered
            if self.checkOrder(), self.mode == .hiding {
                self.setMode(.revealed)
            } else if wasMisordered, !self.isMisordered, self.mode == .revealed {
                self.setMode(.hiding)
            } else {
                self.apply()
            }
        }
        orderCheck = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// `true` si la raya ha quedado a la derecha del cajón (por ejemplo, al arrastrarla con ⌘).
    @discardableResult
    private func checkOrder() -> Bool {
        guard let separator = separatorItem.button?.window?.frame,
              let drawer = drawerItem.button?.window?.frame else { return false }
        let misordered = separator.maxX > drawer.minX + 1
        if misordered != isMisordered {
            isMisordered = misordered
            Diagnostics.log(misordered ? "la raya está a la derecha del cajón: no se esconde nada" : "raya y cajón en orden")
        }
        return misordered
    }

    // MARK: Abrir un icono guardado

    /// Abre el menú de un icono guardado: saca los iconos un momento, pulsa el icono por ti y los vuelve
    /// a guardar cuando se cierra su menú. Sin permiso de Accesibilidad, solo los saca y lo pulsas tú.
    func open(_ item: MenuBarItem) {
        let match = ItemOwners.shared.match(for: item.windowID)
        Diagnostics.log("abrir: \(item.displayName)")
        setMode(.revealed, animated: false)
        guard Permissions.canControl else { return }
        waitUntilOnScreen(item.windowID, deadline: Date().addingTimeInterval(1.0)) { [weak self] frame in
            guard let self else { return }
            var pressed = false
            if let element = match?.element {
                pressed = AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
            }
            if !pressed, let frame {
                Permissions.click(at: CGPoint(x: frame.midX, y: frame.midY))
                pressed = true
            }
            self.watchMenu(of: match?.owner.pid)
        }
    }

    /// Espera a que macOS coloque el icono dentro de la pantalla (tarda unas décimas tras sacar los iconos).
    private func waitUntilOnScreen(_ windowID: CGWindowID, deadline: Date, then: @escaping (CGRect?) -> Void) {
        let frame = MenuBarItems.frame(of: windowID)
        let screen = NSScreen.screens.first?.frame ?? .zero
        if let frame, frame.minX >= screen.minX, frame.maxX <= screen.maxX {
            // Un respiro más para que la barra termine de moverse.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { then(MenuBarItems.frame(of: windowID) ?? frame) }
            return
        }
        guard Date() < deadline else { then(frame); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.waitUntilOnScreen(windowID, deadline: deadline, then: then)
        }
    }

    /// Vuelve a guardar los iconos cuando se cierra el menú que se acaba de abrir. Si en 2 s no aparece
    /// ningún menú (el icono hacía otra cosa, o no se pudo pulsar), se guardan igualmente.
    private func watchMenu(of pid: pid_t?) {
        closeWatcher?.invalidate()
        let start = Date()
        var seenOpen = false
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            guard self.mode == .revealed else { timer.invalidate(); return }
            let isOpen = Self.hasOpenMenu(pid: pid)
            if isOpen { seenOpen = true }
            if (seenOpen && !isOpen) || (!seenOpen && Date().timeIntervalSince(start) > 2) {
                timer.invalidate()
                self.setMode(.hiding)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        closeWatcher = timer
    }

    /// ¿Tiene la app un menú o un panel abierto sobre las ventanas normales? Los menús están al nivel
    /// de los menús emergentes; los paneles de los iconos, al de la barra de menús, pero más abajo.
    static func hasOpenMenu(pid: pid_t?) -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return false }
        let ownPID = getpid()
        return windows.contains { window in
            let owner = window[kCGWindowOwnerPID as String] as? pid_t ?? 0
            guard owner != ownPID, pid == nil || owner == pid else { return false }
            let layer = window[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= MenuBarItems.statusLevel, layer < Int(CGWindowLevelForKey(.screenSaverWindow)) else { return false }
            guard let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary) else { return false }
            // Los propios iconos de la barra no cuentan.
            let isBarStrip = layer == MenuBarItems.statusLevel && bounds.minY.magnitude < 2 && bounds.height < 60
            return !isBarStrip && bounds.width > 4 && bounds.height > 4
        }
    }

    // MARK: Dibujo

    /// Una raya vertical fina; más marcada al ordenar, para que se vea dónde soltar.
    private static func separatorImage(strong: Bool = false) -> NSImage {
        let size = NSSize(width: 8, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let line = NSBezierPath(roundedRect: NSRect(x: rect.midX - 0.75, y: 1, width: 1.5, height: rect.height - 2),
                                    xRadius: 0.75, yRadius: 0.75)
            NSColor.black.withAlphaComponent(strong ? 1 : 0.55).setFill()
            line.fill()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func describe(_ mode: Mode) -> String {
        switch mode {
        case .hiding: "iconos guardados"
        case .revealed: "iconos a la vista"
        case .arranging: "ordenando"
        }
    }
}
