import AppKit
import Observation
import SwiftUI

@main
enum DrawerMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

/// Lo que la interfaz necesita saber del sistema. Se relee al abrir el cajón y, mientras está abierto,
/// cada poco, porque el usuario puede dar los permisos en Ajustes del Sistema en cualquier momento.
@Observable
final class SystemState {
    var canControl = false
    var canSeeIcons = false
    /// Se llama cuando el usuario acaba de dar el permiso de Accesibilidad con la app en marcha.
    @ObservationIgnored var onAccessibilityGranted: (() -> Void)?
    @ObservationIgnored private var hasChecked = false

    func refresh() {
        let control = Permissions.canControl
        let justGranted = hasChecked && control && !canControl
        hasChecked = true
        if control != canControl { canControl = control }
        let see = Permissions.canSeeIcons
        if see != canSeeIcons { canSeeIcons = see }
        if justGranted { onAccessibilityGranted?() }
    }
}

enum Preferences {
    static let hasSeenWelcome = "hasSeenWelcome"
    static let showDrawerAfterRelaunch = "showDrawerAfterRelaunch"
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let state = SystemState()
    private(set) var bar: Bar?
    private var drawer: FloatingPanel?
    private var hint: FloatingPanel?
    private var refreshTimer: Timer?
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let index = CommandLine.arguments.firstIndex(of: "--selftest") {
            SelfTest.run(arguments: Array(CommandLine.arguments.dropFirst(index + 1)), delegate: self)
            return
        }
        #endif

        // Una sola copia en marcha, registro técnico y vigilancia de macOS («siempre abierto»).
        let proceed = AppLifecycle.shared.startUp(
            onShow: { [weak self] in self?.showDrawer() },
            onShutdown: {}
        )
        guard proceed else { exit(0) }

        // macOS solo deja mandar clics a las copias que arrancan con el permiso de Accesibilidad: si se da
        // con la app en marcha, se reinicia sola y vuelve a abrir el cajón.
        state.onAccessibilityGranted = {
            UserDefaults.standard.set(true, forKey: Preferences.showDrawerAfterRelaunch)
            UserDefaults.standard.synchronize()
            AppLifecycle.shared.relaunch(reason: "se acaba de dar el permiso de Accesibilidad")
        }
        state.refresh()
        watchPermission()
        Diagnostics.log("Accesibilidad: \(state.canControl ? "sí" : "no"), Grabación de pantalla: \(state.canSeeIcons ? "sí" : "no")")

        start()
        HotKeySettings.shared.activate { [weak self] in self?.toggleDrawer() }
    }

    /// Pone el cajón y la raya en la barra. Al arrancar todo está a la vista un momento: se aprovecha para
    /// capturar cómo se ve cada icono, y luego se guarda lo que quede a la izquierda de la raya.
    func start() {
        let bar = Bar()
        self.bar = bar
        if let button = bar.drawerItem.button {
            button.target = self
            button.action = #selector(drawerClicked)
            // Clic derecho (o ⌃ + clic): menú rápido.
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        bar.onModeChange = { [weak self] mode in
            if mode != .arranging { self?.closeHint() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, let bar = self.bar else { return }
            // Se capturan los iconos mientras se ven, y luego se guardan.
            bar.refresh(capture: true)
            bar.setMode(.hiding)
            // Para saber qué se reconoce: el nombre de cada icono y si hay imagen (*).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                bar.refresh {
                    func names(_ items: [MenuBarItem]) -> String {
                        items.map { "\($0.displayName)\(ItemImages.shared.glyph(for: $0.windowID) == nil ? "" : "*")" }
                            .joined(separator: ", ")
                    }
                    Diagnostics.log("en el cajón (\(bar.hiddenItems.count)): \(names(bar.hiddenItems))")
                    Diagnostics.log("a la vista (\(bar.visibleItems.count)): \(names(bar.visibleItems))")
                }
            }
            let firstTime = !UserDefaults.standard.bool(forKey: Preferences.hasSeenWelcome)
            let afterRelaunch = UserDefaults.standard.bool(forKey: Preferences.showDrawerAfterRelaunch)
            UserDefaults.standard.removeObject(forKey: Preferences.showDrawerAfterRelaunch)
            if firstTime || afterRelaunch {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self.showDrawer() }
            }
        }
    }

    /// Abrir la app otra vez (Launchpad, Spotlight, Finder) abre el cajón.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showDrawer()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Solo «Salir del cajón» (o apagar el Mac) termina con 0. Cualquier otro cierre termina con 1, y
        // macOS reabre la app si «siempre abierto» está activo. Al cerrarse, la raya desaparece con ella y
        // los iconos guardados vuelven a la barra.
        let code = AppLifecycle.shared.exitCodeForTermination()
        if code != 0 { exit(code) }
    }

    /// Mientras falte el permiso de Accesibilidad se mira cada 2 s: se da en Ajustes del Sistema,
    /// normalmente con el cajón ya cerrado.
    private func watchPermission() {
        guard !state.canControl, permissionTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.state.refresh()
            if self.state.canControl {
                timer.invalidate()
                self.permissionTimer = nil
            }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        permissionTimer = timer
    }

    // MARK: El icono del cajón

    @objc private func drawerClicked() {
        if let event = NSApp.currentEvent,
           event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showQuickMenu()
            return
        }
        // Pulsar el cajón mientras se ordena es «listo».
        if bar?.mode == .arranging {
            finishArranging()
            return
        }
        toggleDrawer()
    }

    /// Menú del clic derecho: lo justo para no tener que abrir el cajón.
    private func showQuickMenu() {
        guard let bar, let button = bar.drawerItem.button else { return }
        closeDrawer()
        let menu = NSMenu()
        let arrange = NSMenuItem(title: String(localized: "Ordenar la barra…"), action: #selector(arrangeFromMenu), keyEquivalent: "")
        arrange.target = self
        menu.addItem(arrange)
        let reveal = NSMenuItem(
            title: bar.mode == .hiding ? String(localized: "Sacar los iconos guardados") : String(localized: "Guardar los iconos"),
            action: #selector(toggleRevealFromMenu), keyEquivalent: ""
        )
        reveal.target = self
        menu.addItem(reveal)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: String(localized: "Salir del cajón"), action: #selector(quitFromMenu), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
    }

    @objc private func arrangeFromMenu() {
        DispatchQueue.main.async { self.startArranging() }
    }

    @objc private func toggleRevealFromMenu() {
        guard let bar else { return }
        bar.setMode(bar.mode == .hiding ? .revealed : .hiding)
    }

    @objc private func quitFromMenu() {
        AppLifecycle.shared.userRequestedQuit = true
        NSApp.terminate(nil)
    }

    // MARK: El cajón

    private var isDrawerShown: Bool { drawer?.isVisible == true }

    func toggleDrawer() {
        isDrawerShown ? closeDrawer() : showDrawer()
    }

    func showDrawer() {
        guard let bar, !isDrawerShown else { return }
        if bar.mode == .arranging { finishArranging() }
        state.refresh()
        let panel = drawer ?? {
            let actions = DrawerActions(
                open: { [weak self] item in
                    self?.closeDrawer()
                    // El cajón se cierra antes, para que no tape el menú que se va a abrir.
                    DispatchQueue.main.async { self?.bar?.open(item) }
                },
                arrange: { [weak self] in self?.startArranging() },
                close: { [weak self] in self?.closeDrawer() }
            )
            let panel = FloatingPanel(contentViewController: Self.hosting(DrawerView(bar: bar, state: state, actions: actions)))
            panel.onClose = { [weak self] in self?.drawerDidClose() }
            drawer = panel
            return panel
        }()
        present(panel)
        startRefreshTimer()
        // Se abre con lo que ya se sabía y se pone al día enseguida (iconos nuevos, imágenes, dueños).
        DispatchQueue.main.async { bar.refresh(capture: true) }
    }

    func closeDrawer() {
        drawer?.close()
    }

    private func drawerDidClose() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// Mientras el cajón está abierto se nota enseguida cuando se da un permiso en Ajustes del Sistema.
    private func startRefreshTimer() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.state.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    // MARK: Ordenar

    func startArranging() {
        closeDrawer()
        guard let bar else { return }
        bar.setMode(.arranging)
        let panel = hint ?? {
            let panel = FloatingPanel(contentViewController: Self.hosting(ArrangeHint { [weak self] in self?.finishArranging() }))
            panel.closesOnOutsideClick = false
            panel.onClose = { [weak self] in
                // Esc en el aviso también termina.
                if self?.bar?.mode == .arranging { self?.bar?.setMode(.hiding) }
            }
            hint = panel
            return panel
        }()
        // La barra tarda un momento en sacar los iconos y recolocar el cajón.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.present(panel) }
    }

    func finishArranging() {
        bar?.setMode(.hiding)
        closeHint()
    }

    private func closeHint() {
        guard let hint, hint.isVisible else { return }
        hint.close()
    }

    // MARK: Paneles

    /// Bajo el icono del cajón si se ve; si no (tras la cámara o fuera de la pantalla), arriba a la derecha.
    private func present(_ panel: FloatingPanel) {
        panel.contentViewController?.view.layoutSubtreeIfNeeded()
        let size = panel.contentViewController?.view.fittingSize ?? panel.frame.size
        panel.setContentSize(size)
        // Aparece fundiéndose, como los menús de macOS.
        panel.alphaValue = 0
        panel.show(anchoredAt: anchor(width: size.width))
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }
    }

    private func anchor(width: CGFloat) -> CGPoint {
        let button = bar?.drawerItem.button
        if let window = button?.window, !StatusItemPlacement.isHidden(button), let screen = window.screen {
            let frame = window.frame
            let right = min(max(frame.midX + width / 2, screen.frame.minX + width + 8), screen.frame.maxX - 8)
            return CGPoint(x: right, y: screen.visibleFrame.maxY - 4)
        }
        return StatusItemPlacement.fallbackTopRight()
    }

    private static func hosting<V: View>(_ root: V) -> NSViewController {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let controller = NSHostingController(rootView: root
            .background(.regularMaterial, in: shape)
            .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
            .clipShape(shape))
        controller.sizingOptions = .preferredContentSize
        return controller
    }
}
