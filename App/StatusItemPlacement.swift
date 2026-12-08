import AppKit

/// Averigua si el icono de la barra de menús se ve de verdad.
///
/// En los Mac con notch, cuando los iconos no caben, macOS esconde los que sobran detrás de la
/// cámara sin avisar. El icono sigue «existiendo», pero cae en la franja del notch y no se puede pulsar.
enum StatusItemPlacement {
    static func isHidden(_ button: NSStatusBarButton?) -> Bool {
        guard let window = button?.window else { return true }
        let frame = window.frame
        guard let screen = window.screen ?? NSScreen.screens.first(where: { $0.frame.intersects(frame) }) else {
            return true   // fuera de cualquier pantalla
        }
        guard screen.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return true }

        // Con notch, las únicas zonas visibles de la barra son las que quedan a cada lado de la cámara.
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let x = frame.midX
            let inLeft = x >= left.minX && x <= left.maxX
            let inRight = x >= right.minX && x <= right.maxX
            return !(inLeft || inRight)
        }
        return false
    }

    /// Esquina superior derecha de la ventana cuando el icono no se ve: arriba a la derecha,
    /// bajo la barra de menús, en la pantalla donde está el ratón.
    static func fallbackTopRight() -> CGPoint {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
        // Pegado al borde derecho real (los iconos de estado están ahí aunque el Dock ocupe ese lado)
        // y justo por debajo de la barra de menús.
        return CGPoint(x: screen.frame.maxX - 10, y: screen.visibleFrame.maxY - 6)
    }
}
