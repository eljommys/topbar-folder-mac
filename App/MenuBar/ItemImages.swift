import AppKit
import CoreGraphics

/// La imagen de cada icono tal y como se ve en la barra de menús, para enseñarlo en el cajón.
///
/// Hace falta el permiso de Grabación de pantalla. Sin él, el cajón enseña el icono de la app.
/// Los iconos escondidos están fuera de la pantalla y macOS puede no dibujarlos: por eso se guarda
/// la última imagen buena de cada uno (se captura también cuando se ven, al ordenar o al abrir uno).
final class ItemImages {
    static let shared = ItemImages()

    struct Glyph {
        let image: NSImage
        /// Monocromo (casi todos): se dibuja con el color del texto, para que se vea en claro y en oscuro.
        let isTemplate: Bool
    }

    private var cache: [CGWindowID: Glyph] = [:]

    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    func glyph(for windowID: CGWindowID) -> Glyph? { cache[windowID] }

    /// Captura los iconos que se pueda. Las capturas vacías (iconos sin dibujar) no borran la anterior.
    func capture(_ items: [MenuBarItem]) {
        guard Self.hasPermission, let create = Self.createImageFromArray else { return }
        let alive = Set(items.map(\.windowID))
        cache = cache.filter { alive.contains($0.key) }
        for item in items {
            var values: [UnsafeRawPointer?] = [UnsafeRawPointer(bitPattern: UInt(item.windowID))]
            guard let array = CFArrayCreate(nil, &values, 1, nil),
                  let image = create(.null, array, CGWindowImageOption([.boundsIgnoreFraming, .bestResolution]).rawValue)?
                    .takeRetainedValue(),
                  let glyph = Self.glyph(from: image) else { continue }
            cache[item.windowID] = glyph
        }
    }

    /// Recorta los márgenes transparentes y decide si es monocromo. `nil` si la imagen está vacía.
    static func glyph(from image: CGImage) -> Glyph? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width, minY = height, maxX = -1, maxY = -1
        var opaque = 0, colorful = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let alpha = pixels[offset + 3]
                guard alpha > 12 else { continue }
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
                // Color sin premultiplicar, para medir la saturación.
                let a = Double(alpha) / 255
                let r = Double(pixels[offset]) / 255 / a
                let g = Double(pixels[offset + 1]) / 255 / a
                let b = Double(pixels[offset + 2]) / 255 / a
                opaque += 1
                if (max(r, g, b) - min(r, g, b)) > 0.25 { colorful += 1 }
            }
        }
        guard maxX >= minX, maxY >= minY, opaque > 4 else { return nil }
        // Un poco de aire alrededor del dibujo.
        let pad = 2
        let crop = CGRect(
            x: max(0, minX - pad), y: max(0, minY - pad),
            width: min(width, maxX + pad + 1) - max(0, minX - pad),
            height: min(height, maxY + pad + 1) - max(0, minY - pad)
        )
        guard let cropped = image.cropping(to: crop) else { return nil }
        // Las capturas salen a la resolución de la pantalla (2 px por punto en Retina).
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let result = NSImage(cgImage: cropped, size: NSSize(width: crop.width / scale, height: crop.height / scale))
        let isTemplate = Double(colorful) / Double(opaque) < 0.08
        result.isTemplate = isTemplate
        return Glyph(image: result, isTemplate: isTemplate)
    }

    // `CGWindowListCreateImageFromArray` sigue en macOS, pero Swift ya no deja llamarla directamente
    // (pide ScreenCaptureKit, que es asíncrono y mucho más lento para una veintena de ventanas pequeñas).
    private typealias CreateImageFromArray = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
    private static let createImageFromArray: CreateImageFromArray? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let symbol = dlsym(handle, "CGWindowListCreateImageFromArray") else { return nil }
        return unsafeBitCast(symbol, to: CreateImageFromArray.self)
    }()
}
