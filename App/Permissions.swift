import AppKit
import ApplicationServices

/// Los dos permisos que usa el cajón. Ninguno es obligatorio:
///
/// - **Accesibilidad**: para saber de qué app es cada icono y pulsarlo por ti al elegirlo en el cajón.
///   Sin él, elegir un icono solo saca los iconos guardados a la barra para que lo pulses tú.
/// - **Grabación de pantalla**: para enseñar en el cajón cada icono tal y como se ve en la barra.
///   Sin él, el cajón enseña el icono de la app. La app no graba ni guarda nada de la pantalla.
enum Permissions {
    /// `AXIsProcessTrusted` se entera al momento de que se ha dado.
    static var canControl: Bool { AXIsProcessTrusted() }

    static var canSeeIcons: Bool { CGPreflightScreenCaptureAccess() }

    /// Pide el permiso de Accesibilidad: macOS añade la app a la lista y muestra su aviso.
    static func requestAccessibility() {
        Diagnostics.log("se pide el permiso de Accesibilidad")
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            _ = CGRequestPostEventAccess()
        }
    }

    /// Pide el permiso de Grabación de pantalla. macOS lo muestra una sola vez; después hay que darlo
    /// en Ajustes del Sistema, y pide reabrir la app.
    static func requestScreenRecording() {
        Diagnostics.log("se pide el permiso de Grabación de pantalla")
        if !CGRequestScreenCaptureAccess() {
            openScreenRecordingSettings()
        }
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    /// Un clic en un punto de la pantalla (coordenadas de CoreGraphics), y el ratón vuelve a donde estaba.
    static func click(at point: CGPoint) {
        let source = CGEventSource(stateID: .hidSystemState)
        let original = CGEvent(source: nil)?.location
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
                .post(tap: .cghidEventTap)
        }
        if let original {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                CGWarpMouseCursorPosition(original)
            }
        }
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
