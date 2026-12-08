#if DEBUG
import AppKit
import SwiftUI

/// Pruebas desde la terminal, solo en Debug. Uso: Drawer --selftest <prueba> [argumentos]
///   estado              permisos e iconos de la barra (sin tocarla)
///   barra [carpeta]     pone el cajón y la raya, comprueba que esconde y saca los iconos, y guarda
///                       en la carpeta la imagen de cada icono; al acabar, todo vuelve a su sitio
///   imagen <archivo>    dibuja el cajón en un PNG (claro y oscuro)
///   ajustes <archivo>   dibuja los ajustes en un PNG (claro y oscuro)
enum SelfTest {
    static func run(arguments: [String], delegate: AppDelegate) {
        func done(_ code: Int32 = 0) -> Never { fflush(stdout); exit(code) }
        switch arguments.first {
        case "estado":
            print("Accesibilidad:", Permissions.canControl, "· Grabación de pantalla:", Permissions.canSeeIcons)
            let items = MenuBarItems.list()
            ItemOwners.shared.refresh(items) {
                for item in ItemOwners.shared.annotate(items) { print(describe(item)) }
                done()
            }
        case "ax":
            // Para lanzarla con `open` (con sus propios permisos) y leer el informe en un archivo.
            guard arguments.count > 1 else { print("falta el archivo"); done(2) }
            var report = "Accesibilidad: \(Permissions.canControl) · Grabación de pantalla: \(Permissions.canSeeIcons)\n"
            for app in NSWorkspace.shared.runningApplications {
                let element = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(element, 0.3)
                var value: CFTypeRef?
                let error = AXUIElementCopyAttributeValue(element, "AXExtrasMenuBar" as CFString, &value)
                guard error == .success, let value else {
                    if error != .attributeUnsupported, error != .noValue {
                        report += "\(app.localizedName ?? "?") [\(app.processIdentifier)]: error \(error.rawValue)\n"
                    }
                    continue
                }
                let extras = value as! AXUIElement
                let children: [AXUIElement] = extras.attribute(kAXChildrenAttribute) ?? []
                report += "\(app.localizedName ?? "?") [\(app.processIdentifier)] \(app.bundleIdentifier ?? ""): \(children.count)\n"
                for child in children {
                    let position = child.pointAttribute(kAXPositionAttribute)
                    let size = child.sizeAttribute(kAXSizeAttribute)
                    let description: String = child.attribute(kAXDescriptionAttribute) ?? ""
                    let title: String = child.attribute(kAXTitleAttribute) ?? ""
                    let identifier: String = child.attribute("AXIdentifier") ?? ""
                    report += "    pos=\(position.map { "\(Int($0.x)),\(Int($0.y))" } ?? "-") size=\(size.map { "\(Int($0.width))x\(Int($0.height))" } ?? "-") desc=«\(description)» title=«\(title)» id=«\(identifier)»\n"
                }
            }
            report += "\nventanas de la barra:\n"
            let items = MenuBarItems.list()
            ItemOwners.shared.refresh(items) {
                for item in ItemOwners.shared.annotate(items) {
                    report += describe(item) + " · \(item.systemItem?.symbol ?? item.owner?.bundleID ?? "?")\n"
                }
                try? report.write(toFile: arguments[1], atomically: true, encoding: .utf8)
                done()
            }
        case "barra":
            let folder = arguments.count > 1 ? URL(fileURLWithPath: arguments[1]) : nil
            runBar(delegate: delegate, folder: folder) { done($0 ? 0 : 1) }
        case "imagen", "ajustes":
            guard arguments.count > 1 else { print("falta el archivo"); done(2) }
            let bar = Bar()
            let state = SystemState()
            state.refresh()
            UserDefaults.standard.set(true, forKey: Preferences.hasSeenWelcome)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                bar.refresh(capture: true) {
                    if arguments[0] == "imagen" {
                        render(DrawerView(bar: bar, state: state, actions: DrawerActions()), to: arguments[1])
                    } else {
                        render(SettingsView(state: state, arrange: {}, back: {}).frame(width: 360), to: arguments[1])
                    }
                    done()
                }
            }
        default:
            print("pruebas: estado | barra [carpeta] | imagen <archivo> | ajustes <archivo>")
            done(2)
        }
    }

    private static func describe(_ item: MenuBarItem) -> String {
        let frame = item.frame
        return "  #\(item.windowID) x=\(Int(frame.minX)) ancho=\(Int(frame.width)) «\(item.windowTitle ?? "")» → \(item.displayName)"
    }

    /// Pone la raya y el cajón, saca y esconde los iconos y comprueba que se mueven.
    private static func runBar(delegate: AppDelegate, folder: URL?, completion: @escaping (Bool) -> Void) {
        let bar = Bar()
        var ok = true
        func step(_ delay: Double, _ body: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: body)
        }
        step(1.2) {
            bar.refresh(capture: true) {
                let separator = bar.separatorItem.button?.window?.frame ?? .zero
                let drawer = bar.drawerItem.button?.window?.frame ?? .zero
                print("raya x=\(Int(separator.minX))…\(Int(separator.maxX)), cajón x=\(Int(drawer.minX))…\(Int(drawer.maxX)), en orden: \(!bar.isMisordered)")
                print("a la vista (\(bar.visibleItems.count)):"); bar.visibleItems.forEach { print(describe($0)) }
                print("a la izquierda de la raya (\(bar.hiddenItems.count)):"); bar.hiddenItems.forEach { print(describe($0)) }
                let hidden = bar.hiddenItems
                if let folder { save(hidden + bar.visibleItems, to: folder, suffix: "visible") }
                bar.setMode(.hiding)
                step(1.0) {
                    let screen = NSScreen.screens.first?.frame ?? .zero
                    var offscreen = 0
                    for item in hidden {
                        guard let frame = MenuBarItems.frame(of: item.windowID) else { print("  ✗ sin posición:", describe(item)); continue }
                        if frame.maxX <= screen.minX { offscreen += 1 } else { print("  ✗ sigue en pantalla:", describe(item)) }
                    }
                    print("escondidos fuera de la pantalla: \(offscreen) de \(hidden.count)")
                    if offscreen != hidden.count { ok = false }
                    // ¿Se pueden capturar estando fuera de la pantalla?
                    let before = hidden.filter { ItemImages.shared.glyph(for: $0.windowID) != nil }.count
                    ItemImages.shared.capture(hidden)
                    print("imágenes: \(before) capturadas a la vista")
                    if let folder { save(hidden, to: folder, suffix: "escondido", fresh: true) }
                    bar.setMode(.revealed)
                    step(1.0) {
                        var back = 0
                        for item in hidden {
                            guard let frame = MenuBarItems.frame(of: item.windowID) else { continue }
                            if frame.minX >= screen.minX { back += 1 }
                        }
                        print("de vuelta en pantalla al sacarlos: \(back) de \(hidden.count)")
                        if back != hidden.count { ok = false }
                        completion(ok)
                    }
                }
            }
        }
    }

    private static func save(_ items: [MenuBarItem], to folder: URL, suffix: String, fresh: Bool = false) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for item in items {
            let glyph: NSImage?
            if fresh {
                let images = ItemImages()
                images.capture([item])
                glyph = images.glyph(for: item.windowID)?.image
            } else {
                glyph = ItemImages.shared.glyph(for: item.windowID)?.image
            }
            guard let glyph, let tiff = glyph.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                print("  sin imagen (\(suffix)):", item.displayName)
                continue
            }
            try? png.write(to: folder.appendingPathComponent("\(item.windowID)-\(suffix).png"))
        }
    }

    private static func render<V: View>(_ root: V, to path: String) {
        for (suffix, name) in [("claro", NSAppearance.Name.aqua), ("oscuro", NSAppearance.Name.darkAqua)] {
            let view = NSHostingView(rootView: root
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous)))
            view.appearance = NSAppearance(named: name)
            view.frame.size = view.fittingSize
            let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = view
            window.appearance = NSAppearance(named: name)
            window.backgroundColor = name == .aqua ? NSColor(white: 0.85, alpha: 1) : NSColor(white: 0.2, alpha: 1)
            view.layoutSubtreeIfNeeded()
            view.display()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = URL(fileURLWithPath: path).deletingPathExtension().appendingPathExtension("\(suffix).png")
            try? rep.representation(using: .png, properties: [:])?.write(to: url)
            print(url.path)
        }
    }
}
#endif
