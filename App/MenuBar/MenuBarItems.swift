import AppKit
import ApplicationServices

/// Un icono de la barra de menús, de cualquier app o del sistema.
///
/// Cada icono es una ventana pequeña al nivel de la barra de menús. En macOS 26 todas pertenecen al
/// Centro de Control (que las dibuja por las apps), así que la ventana no dice de qué app es: eso se
/// averigua por Accesibilidad (`AXExtrasMenuBar` de cada app) comparando posiciones.
struct MenuBarItem: Identifiable, Equatable {
    let windowID: CGWindowID
    /// En coordenadas de pantalla de CoreGraphics: origen arriba a la izquierda de la pantalla principal.
    var frame: CGRect
    /// Nombre de la ventana (el `autosaveName` del icono, «WiFi», «Clock»…). Solo con Grabación de pantalla.
    var windowTitle: String?
    /// La app que puso el icono, si se sabe.
    var owner: Owner?

    var id: CGWindowID { windowID }

    struct Owner: Equatable {
        let pid: pid_t
        let bundleID: String?
        let appName: String
        /// Descripción que da la propia app por Accesibilidad («Wi‑Fi, conectado, 3 barras»…), si la da.
        var label: String? = nil
        /// Identificador por Accesibilidad. Los de macOS son «com.apple.menuextra.battery» y similares.
        var identifier: String? = nil
    }

    /// Nombre para mostrar: el de los iconos de macOS, o el de la app, o el de la ventana.
    var displayName: String {
        if let system = systemItem { return system.name }
        if let owner {
            if owner.bundleID == MenuBarItems.controlCenterBundleID, let label = owner.label, !label.isEmpty {
                return label
            }
            return owner.appName
        }
        if let windowTitle, !windowTitle.isEmpty, !windowTitle.hasPrefix("Item-") { return windowTitle }
        return String(localized: "Icono sin nombre")
    }

    /// Los iconos del propio macOS se reconocen por su identificador de Accesibilidad o, sin ese
    /// permiso, por el nombre de su ventana (que solo llega con Grabación de pantalla).
    var systemKey: String? {
        if let identifier = owner?.identifier, identifier.hasPrefix(MenuBarItems.systemPrefix) {
            return String(identifier.dropFirst(MenuBarItems.systemPrefix.count))
        }
        if owner?.bundleID == MenuBarItems.inputMenuBundleID { return "textinput" }
        guard let windowTitle, owner == nil || owner?.bundleID == MenuBarItems.controlCenterBundleID else { return nil }
        let base = windowTitle.split(separator: "-").first.map(String.init) ?? windowTitle
        return MenuBarItems.windowTitleKeys[base]
    }

    var systemItem: (name: String, symbol: String)? {
        systemKey.flatMap { MenuBarItems.systemItems[$0] }
    }

    /// Lo que macOS no deja esconder: el reloj y el Centro de Control (siempre a la derecha) y el aviso
    /// de micrófono o cámara en uso, que se queda a la vista aunque esté a la izquierda de la raya.
    var isFixed: Bool {
        ["clock", "controlcenter", "audiovideo"].contains(systemKey ?? "")
    }
}

enum MenuBarItems {
    static let controlCenterBundleID = "com.apple.controlcenter"
    static let statusLevel = Int(CGWindowLevelForKey(.statusWindow))

    static let systemPrefix = "com.apple.menuextra."
    static let inputMenuBundleID = "com.apple.TextInputMenuAgent"

    /// Nombre y símbolo de los iconos de macOS, por la última parte de su identificador de Accesibilidad.
    static let systemItems: [String: (name: String, symbol: String)] = [
        "wifi": (String(localized: "Wi‑Fi"), "wifi"),
        "battery": (String(localized: "Batería"), "battery.75percent"),
        "sound": (String(localized: "Sonido"), "speaker.wave.2"),
        "bluetooth": (String(localized: "Bluetooth"), "dot.radiowaves.left.and.right"),
        "focusmode": (String(localized: "Concentración"), "moon"),
        "now-playing": (String(localized: "En reproducción"), "play.circle"),
        "user": (String(localized: "Cambio rápido de usuario"), "person.crop.circle"),
        "audiovideo": (String(localized: "Micrófono y cámara"), "video"),
        "display": (String(localized: "Pantalla"), "sun.max"),
        "screenmirroring": (String(localized: "Duplicar pantalla"), "rectangle.on.rectangle"),
        "keyboardbrightness": (String(localized: "Brillo del teclado"), "light.max"),
        "accessibility": (String(localized: "Accesibilidad"), "accessibility"),
        "hearing": (String(localized: "Audición"), "ear"),
        "stagemanager": (String(localized: "Organizador visual"), "squares.leading.rectangle"),
        "weather": (String(localized: "Tiempo"), "cloud.sun"),
        "siri": (String(localized: "Siri"), "waveform.circle"),
        "timemachine": (String(localized: "Time Machine"), "clock.arrow.circlepath"),
        "vpn": (String(localized: "VPN"), "network.badge.shield.half.filled"),
        "clock": (String(localized: "Reloj"), "clock"),
        "controlcenter": (String(localized: "Centro de Control"), "switch.2"),
        "textinput": (String(localized: "Teclado"), "keyboard"),
    ]

    /// Nombre de la ventana de cada icono de macOS → su clave en `systemItems`.
    static let windowTitleKeys: [String: String] = [
        "WiFi": "wifi", "Battery": "battery", "Sound": "sound", "Bluetooth": "bluetooth",
        "FocusModes": "focusmode", "NowPlaying": "now-playing", "UserSwitcher": "user",
        "AudioVideoModule": "audiovideo", "Display": "display", "ScreenMirroring": "screenmirroring",
        "KeyboardBrightness": "keyboardbrightness", "Accessibility": "accessibility", "Hearing": "hearing",
        "StageManager": "stagemanager", "Weather": "weather", "Siri": "siri", "TimeMachine": "timemachine",
        "VPN": "vpn", "Clock": "clock", "BentoBox": "controlcenter",
    ]

    /// Todos los iconos de la barra de menús de la pantalla principal, de izquierda a derecha.
    /// Incluye los que están escondidos fuera de la pantalla. No hace falta ningún permiso; sin
    /// Grabación de pantalla, las ventanas no traen nombre.
    static func list(excluding ownWindows: Set<CGWindowID> = []) -> [MenuBarItem] {
        guard let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        let ownPID = getpid()
        let apps = runningApps
        var items: [MenuBarItem] = []
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == statusLevel,
                  let number = window[kCGWindowNumber as String] as? CGWindowID,
                  !ownWindows.contains(number),
                  let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary) else { continue }
            // Solo la franja de la barra de menús de la pantalla principal (y = 0). Los paneles que
            // abren algunas apps desde su icono también van a este nivel, pero más abajo y más grandes.
            guard bounds.minY.magnitude < 2, bounds.height < 60, bounds.width < 600 else { continue }
            let pid = window[kCGWindowOwnerPID as String] as? pid_t ?? 0
            if pid == ownPID { continue }
            var item = MenuBarItem(
                windowID: number,
                frame: bounds,
                windowTitle: window[kCGWindowName as String] as? String
            )
            // Antes de macOS 26, la ventana es de la propia app. En macOS 26, muchas apps llaman a su icono
            // con su identificador («com.empresa.app.statusitem»), y así se sabe de quién es sin permisos.
            if let app = NSRunningApplication(processIdentifier: pid), app.bundleIdentifier != controlCenterBundleID {
                item.owner = owner(of: app)
            } else if let title = item.windowTitle, title.contains("."),
                      let app = apps.first(where: { app in
                          guard let id = app.bundleIdentifier else { return false }
                          return title == id || title.hasPrefix(id + ".")
                      }) {
                item.owner = owner(of: app)
            }
            items.append(item)
        }
        return items.sorted { $0.frame.minX < $1.frame.minX }
    }

    private static var runningApps: [NSRunningApplication] {
        // Los identificadores más largos primero: «com.empresa.app.ayudante» antes que «com.empresa.app».
        NSWorkspace.shared.runningApplications
            .sorted { ($0.bundleIdentifier?.count ?? 0) > ($1.bundleIdentifier?.count ?? 0) }
    }

    private static func owner(of app: NSRunningApplication) -> MenuBarItem.Owner {
        MenuBarItem.Owner(
            pid: app.processIdentifier,
            bundleID: app.bundleIdentifier,
            appName: app.localizedName ?? app.bundleIdentifier ?? "?"
        )
    }

    /// Marco actual de una ventana de la barra (para esperar a que un icono aparezca en pantalla).
    /// (`CGWindowListCopyWindowInfo` con `.optionIncludingWindow` sola no devuelve nada: se pide por lista.)
    static func frame(of windowID: CGWindowID) -> CGRect? {
        var values: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(windowID))]
        guard let array = CFArrayCreate(nil, &values, 1, nil),
              let info = (CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]])?.first,
              let dictionary = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: dictionary)
    }
}

// MARK: De qué app es cada icono

/// Averigua por Accesibilidad de qué app es cada icono y guarda el elemento para poder pulsarlo.
/// Cada app con iconos los publica en su atributo `AXExtrasMenuBar`, con su posición en pantalla.
final class ItemOwners {
    static let shared = ItemOwners()

    struct Match {
        let owner: MenuBarItem.Owner
        let element: AXUIElement
    }

    private let queue = DispatchQueue(label: "com.rackslabs.drawer.owners", qos: .userInitiated)
    private let lock = NSLock()
    private var matches: [CGWindowID: Match] = [:]

    func match(for windowID: CGWindowID) -> Match? {
        lock.lock(); defer { lock.unlock() }
        return matches[windowID]
    }

    /// Completa el dueño de los iconos que ya se conocen (sin esperar).
    func annotate(_ items: [MenuBarItem]) -> [MenuBarItem] {
        lock.lock(); defer { lock.unlock() }
        return items.map { item in
            var item = item
            if let match = matches[item.windowID] { item.owner = match.owner }
            return item
        }
    }

    /// Vuelve a preguntar a todas las apps por sus iconos, en segundo plano, y avisa al acabar.
    func refresh(_ items: [MenuBarItem], completion: @escaping () -> Void) {
        guard AXIsProcessTrusted() else {
            DispatchQueue.main.async(execute: completion)
            return
        }
        queue.async { [weak self] in
            guard let self else { return }
            let found = Self.resolve(items)
            self.lock.lock()
            self.matches = found
            self.lock.unlock()
            DispatchQueue.main.async(execute: completion)
        }
    }

    private static func resolve(_ items: [MenuBarItem]) -> [CGWindowID: Match] {
        var result: [CGWindowID: Match] = [:]
        // Los iconos pueden haberse movido desde que se listaron (al guardarlos o sacarlos): se casan con
        // la posición de ahora, que es la que da Accesibilidad.
        let items = items.map { item in
            var item = item
            if let frame = MenuBarItems.frame(of: item.windowID) { item.frame = frame }
            return item
        }
        let ownPID = getpid()
        // El Centro de Control, al final: en macOS 26 dibuja los iconos de todas las apps y no debe
        // quedarse con los que son de otra.
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.processIdentifier != ownPID && !$0.isTerminated }
            .sorted { ($0.bundleIdentifier == MenuBarItems.controlCenterBundleID ? 1 : 0) < ($1.bundleIdentifier == MenuBarItems.controlCenterBundleID ? 1 : 0) }

        for app in apps {
            let pid = app.processIdentifier
            let application = AXUIElementCreateApplication(pid)
            // Una app colgada no debe colgar el cajón.
            AXUIElementSetMessagingTimeout(application, 0.15)
            guard let extras: AXUIElement = application.attribute("AXExtrasMenuBar"),
                  let children: [AXUIElement] = extras.attribute(kAXChildrenAttribute) else { continue }
            for child in children {
                guard let position: CGPoint = child.pointAttribute(kAXPositionAttribute),
                      let size: CGSize = child.sizeAttribute(kAXSizeAttribute),
                      size.width > 0, size.height > 0 else { continue }
                // Accesibilidad da el botón de dentro, más estrecho que la ventana (en los de macOS, hasta
                // 16 puntos menos): se casa el centro del botón con la ventana que lo contiene.
                let center = CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2)
                guard let item = items
                    .filter({ result[$0.windowID] == nil && $0.frame.insetBy(dx: -1, dy: -4).contains(center) })
                    .min(by: { abs($0.frame.midX - center.x) < abs($1.frame.midX - center.x) }) else { continue }
                let label: String? = child.attribute(kAXDescriptionAttribute) ?? child.attribute(kAXTitleAttribute)
                let owner = MenuBarItem.Owner(
                    pid: pid,
                    bundleID: app.bundleIdentifier,
                    appName: app.localizedName ?? app.bundleIdentifier ?? "?",
                    label: label?.trimmingCharacters(in: .whitespacesAndNewlines),
                    identifier: child.attribute("AXIdentifier")
                )
                result[item.windowID] = Match(owner: owner, element: child)
            }
        }
        return result
    }
}

extension AXUIElement {
    func attribute<T>(_ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    func pointAttribute(_ name: String) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    func sizeAttribute(_ name: String) -> CGSize? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }
}
