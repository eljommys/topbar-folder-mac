import AppKit
import Darwin
import Observation
import ServiceManagement

// MARK: Registro técnico

/// Registro local de arranques, cierres y señales, para saber qué pasó si la app desaparece.
/// Se escribe al momento (no con UserDefaults, que puede perderse si el proceso muere de golpe)
/// y solo vive en el contenedor de la app.
enum Diagnostics {
    private static let queue = DispatchQueue(label: "com.rackslabs.drawer.diagnostics")
    private static let maxBytes = 256 * 1024

    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Drawer", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static var logURL: URL { folder.appendingPathComponent("registro.log") }
    /// Se sobrescribe cada minuto: su fecha dice hasta cuándo estuvo viva la app.
    static var heartbeatURL: URL { folder.appendingPathComponent("vivo.txt") }

    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = .current
        return formatter
    }()

    static func log(_ message: String) {
        let line = "\(formatter.string(from: Date())) [\(getpid())] \(message)\n"
        queue.sync { append(line) }
    }

    /// Versión para usar dentro de un manejador de señal o justo antes de `exit`.
    static func logNow(_ message: String) {
        log(message)
    }

    static func heartbeat() {
        let text = "\(formatter.string(from: Date())) pid=\(getpid()) memoria=\(memoryMegabytes()) MB\n"
        queue.async { try? text.write(to: heartbeatURL, atomically: true, encoding: .utf8) }
    }

    private static func append(_ line: String) {
        let url = logURL
        if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
           let size = attributes[.size] as? Int, size > maxBytes,
           let data = try? Data(contentsOf: url) {
            // Se conserva la mitad más reciente.
            try? data.suffix(maxBytes / 2).write(to: url, options: .atomic)
        }
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.synchronize()
            try? handle.close()
        } else {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func memoryMegabytes() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}

// MARK: Siempre abierta

/// «Mantener siempre abierto»: un agente de macOS (launchd) arranca la app al iniciar sesión y la
/// vuelve a abrir si se cierra por algo que no sea «Salir del cajón». Lo decide el usuario.
@Observable
final class LoginItem {
    static let shared = LoginItem()
    static let agentLabel = "com.rackslabs.drawer.agent"

    @ObservationIgnored private let agent = SMAppService.agent(plistName: "com.rackslabs.drawer.agent.plist")
    private(set) var isEnabled = false

    /// Esta copia la ha arrancado el agente (y macOS la vigila).
    static var isManagedByLaunchd: Bool {
        ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == agentLabel
    }

    private init() {
        isEnabled = agent.status == .enabled
    }

    func set(_ enabled: Bool) {
        do {
            if enabled {
                try agent.register()
                Diagnostics.log("siempre abierto: activado")
            } else if Self.isManagedByLaunchd {
                // Al quitar el agente, macOS cierra la copia que vigila (esta): antes se abre una
                // copia normal que toma el relevo.
                AppLifecycle.shared.handOverToUnmanagedCopy { try? self.agent.unregister() }
                Diagnostics.log("siempre abierto: desactivado (relevo a copia normal)")
            } else {
                try agent.unregister()
                Diagnostics.log("siempre abierto: desactivado")
            }
        } catch {
            Diagnostics.log("siempre abierto: error al cambiarlo: \(error.localizedDescription)")
        }
        refresh()
    }

    /// El usuario también puede cambiarlo desde Ajustes del Sistema.
    func refresh() {
        let enabled = agent.status == .enabled
        if enabled != isEnabled { isEnabled = enabled }
    }

    /// Se llama al arrancar una copia que no vigila macOS. Devuelve `true` si se ha pedido a macOS
    /// que arranque la copia vigilada (y esta debe esperar el relevo).
    func adoptIfNeeded() -> Bool {
        #if DEBUG
        // Una compilación de desarrollo nunca debe quedar registrada como la app que vigila macOS.
        return false
        #endif
        // Versiones anteriores usaban «abrir al iniciar sesión»: se pasa al agente, que además reabre.
        if SMAppService.mainApp.status == .enabled {
            try? SMAppService.mainApp.unregister()
            Diagnostics.log("migración: de «abrir al iniciar sesión» a «siempre abierto»")
            do { try agent.register() } catch { Diagnostics.log("migración fallida: \(error.localizedDescription)") }
            refresh()
            return agent.status == .enabled
        }
        // Activado pero sin copia vigilada en marcha (p. ej. tras «Salir» y abrirla a mano):
        // se vuelve a registrar para que macOS arranque la suya y la vigile.
        guard agent.status == .enabled else { return false }
        try? agent.unregister()
        do { try agent.register() } catch { Diagnostics.log("reactivar agente falló: \(error.localizedDescription)") }
        Diagnostics.log("copia normal con «siempre abierto» activo: se pide a macOS su copia vigilada")
        refresh()
        return agent.status == .enabled
    }
}

// MARK: Ciclo de vida

/// Una sola copia en marcha, y un cierre con el código que le dice a macOS si debe reabrirla.
final class AppLifecycle {
    static let shared = AppLifecycle()

    private static let handOverNotification = Notification.Name("com.rackslabs.drawer.handover")
    private static let showNotification = Notification.Name("com.rackslabs.drawer.show")
    private static let takeoverArgument = "--takeover"

    /// El usuario ha pulsado «Salir del cajón»: es el único cierre que macOS no debe deshacer.
    var userRequestedQuit = false
    /// Cierre por apagado, cierre de sesión o relevo entre copias.
    private var expectedQuit = false
    private var signalSources: [DispatchSourceSignal] = []
    private var heartbeatTimer: Timer?
    private var shutdownHandler: (() -> Void)?

    var isManaged: Bool { LoginItem.isManagedByLaunchd }

    private var otherInstances: [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated }
    }

    /// Decide si esta copia sigue adelante. Devuelve `false` si debe cerrarse en silencio.
    func startUp(onShow: @escaping () -> Void, onShutdown: @escaping () -> Void) -> Bool {
        shutdownHandler = onShutdown
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        Diagnostics.log("arranque \(version) (\(build)) vigilada=\(isManaged) memoria=\(Diagnostics.memoryMegabytes()) MB")

        installSignalHandlers()
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: Self.showNotification, object: nil, queue: .main) { _ in onShow() }
        center.addObserver(forName: Self.handOverNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, !self.isManaged else { return }
            Diagnostics.log("relevo: la copia vigilada toma el control, esta se cierra")
            self.quitQuietly()
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            self?.expectedQuit = true
            Diagnostics.log("el sistema se apaga o se cierra la sesión")
        }
        workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { _ in
            Diagnostics.log("reposo")
        }
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Diagnostics.log("despierta")
        }

        let others = otherInstances
        if CommandLine.arguments.contains(Self.takeoverArgument) {
            waitUntilGone(others)
        } else if !others.isEmpty {
            if isManaged {
                // La copia vigilada manda: pide a las demás que se cierren y espera.
                center.postNotificationName(Self.handOverNotification, object: nil, userInfo: nil, deliverImmediately: true)
                waitUntilGone(others)
            } else {
                // Ya hay una copia en marcha: que muestre la ventana, y esta se va.
                Diagnostics.log("ya había otra copia en marcha: se le pide mostrar la ventana")
                center.postNotificationName(Self.showNotification, object: nil, userInfo: nil, deliverImmediately: true)
                return false
            }
        } else if !isManaged, LoginItem.shared.adoptIfNeeded() {
            // macOS arrancará la copia vigilada, que pedirá el relevo. Mientras, esta funciona normal.
            Diagnostics.log("esperando a la copia vigilada")
        }

        startHeartbeat()
        return true
    }

    /// Código de salida para macOS: 0 = no reabrir; cualquier otro = reabrir (si «siempre abierto» está activo).
    func exitCodeForTermination() -> Int32 {
        if userRequestedQuit { Diagnostics.log("cierre: el usuario pulsó «Salir del cajón»"); return 0 }
        if expectedQuit { Diagnostics.log("cierre: apagado, cierre de sesión o relevo"); return 0 }
        Diagnostics.log("cierre: lo pidió el sistema u otra app; si «siempre abierto» está activo, macOS la reabrirá")
        return 1
    }

    /// Abre una copia normal de la app que esperará a que esta se cierre, y luego ejecuta `then`.
    func handOverToUnmanagedCopy(then: @escaping () -> Void) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = [Self.takeoverArgument]
        configuration.activates = false
        expectedQuit = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if let error { Diagnostics.log("relevo: no se pudo abrir la copia normal: \(error.localizedDescription)") }
            DispatchQueue.main.async { then() }
        }
    }

    /// Cierra esta copia y abre otra. Si la vigila macOS, basta con salir con código 1: la reabre él.
    /// Si no, se abre antes una copia normal que espera a que esta se cierre.
    func relaunch(reason: String) {
        Diagnostics.log("reinicio: \(reason)")
        if isManaged { exit(1) }
        handOverToUnmanagedCopy { exit(0) }
    }

    // MARK: Interno

    private func quitQuietly() {
        expectedQuit = true
        shutdownHandler?()
        exit(0)
    }

    private func waitUntilGone(_ instances: [NSRunningApplication]) {
        let deadline = Date().addingTimeInterval(6)
        while instances.contains(where: { !$0.isTerminated }), Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
    }

    private func startHeartbeat() {
        Diagnostics.heartbeat()
        let timer = Timer(timeInterval: 60, repeats: true) { _ in Diagnostics.heartbeat() }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        heartbeatTimer = timer
    }

    /// SIGTERM, SIGINT y SIGHUP cierran la app de forma ordenada y con un código que le dice a macOS
    /// si debe reabrirla.
    private func installSignalHandlers() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { exit(1) }
                let name = number == SIGTERM ? "SIGTERM" : number == SIGINT ? "SIGINT" : "SIGHUP"
                Diagnostics.log("señal \(name) recibida")
                self.shutdownHandler?()
                exit(self.expectedQuit ? 0 : 1)
            }
            source.resume()
            signalSources.append(source)
        }
    }
}
