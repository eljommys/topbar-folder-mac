// Dibuja el icono de la app (blanco y negro) y lo guarda como PNG de 1024 px.
// Uso: swift scripts/make-icon.swift salida.png [--flat]
//   --flat  sin margen ni sombra: el cuadrado completo, para usos fuera de macOS (web, redes).
import AppKit

let arguments = CommandLine.arguments
let output = arguments.count > 1 ? arguments[1] : "icon.png"
let flat = arguments.contains("--flat")
let size: CGFloat = 1024

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let context = NSGraphicsContext.current!.cgContext

func gray(_ white: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedWhite: white, alpha: alpha)
}

// Forma: el «squircle» de los iconos de macOS (824 px dentro de 1024, con sombra).
let inset: CGFloat = flat ? 0 : 100
let body = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let radius = flat ? 0 : body.width * 0.225
let shape = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)

if !flat {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: gray(0, 0.35).cgColor)
    gray(0).setFill()
    shape.fill()
    context.restoreGState()
}

// Fondo negro con un degradado muy sutil y un filo de luz arriba.
context.saveGState()
shape.addClip()
NSGradient(colors: [gray(0.17), gray(0.04)])!.draw(in: body, angle: 270)
NSGradient(colors: [gray(1, 0.10), gray(1, 0)])!
    .draw(in: CGRect(x: body.minX, y: body.maxY - body.height * 0.45, width: body.width, height: body.height * 0.45), angle: 270)
context.restoreGState()
if !flat {
    gray(1, 0.14).setStroke()
    let rim = NSBezierPath(roundedRect: body.insetBy(dx: 1.5, dy: 1.5), xRadius: radius - 1.5, yRadius: radius - 1.5)
    rim.lineWidth = 3
    rim.stroke()
}

// Un cajón abierto: el frente blanco con su tirador y, entrando por arriba, tres iconos de la barra
// de menús (lo que se guarda en él).
let scale = body.width / 824
let frontWidth = 560 * scale
let frontHeight = 250 * scale
let front = CGRect(x: body.midX - frontWidth / 2, y: body.minY + 150 * scale, width: frontWidth, height: frontHeight)

// El hueco del cajón, en gris, asomando por encima del frente.
let inside = CGRect(x: front.minX + 30 * scale, y: front.maxY - 20 * scale, width: front.width - 60 * scale, height: 120 * scale)
gray(1, 0.18).setFill()
NSBezierPath(roundedRect: inside, xRadius: 26 * scale, yRadius: 26 * scale).fill()

// Tres iconos de la barra de menús cayendo dentro: un círculo, un cuadrado redondeado y un rombo.
let glyph = 92 * scale
let baseY = inside.maxY - 40 * scale
gray(0.96).setFill()
NSBezierPath(ovalIn: CGRect(x: body.midX - glyph * 1.9, y: baseY + 40 * scale, width: glyph, height: glyph)).fill()
NSBezierPath(roundedRect: CGRect(x: body.midX - glyph / 2, y: baseY + 130 * scale, width: glyph, height: glyph),
             xRadius: 24 * scale, yRadius: 24 * scale).fill()
let diamond = NSBezierPath()
let center = CGPoint(x: body.midX + glyph * 1.4, y: baseY + 60 * scale + glyph / 2)
diamond.move(to: CGPoint(x: center.x, y: center.y + glyph * 0.62))
diamond.line(to: CGPoint(x: center.x + glyph * 0.62, y: center.y))
diamond.line(to: CGPoint(x: center.x, y: center.y - glyph * 0.62))
diamond.line(to: CGPoint(x: center.x - glyph * 0.62, y: center.y))
diamond.close()
diamond.fill()

// El frente, con sombra, y el tirador negro.
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 30 * scale, color: gray(0, 0.6).cgColor)
gray(0.96).setFill()
NSBezierPath(roundedRect: front, xRadius: 56 * scale, yRadius: 56 * scale).fill()
context.restoreGState()
let handleWidth = 200 * scale
let handleHeight = 44 * scale
let handle = CGRect(x: front.midX - handleWidth / 2, y: front.midY - handleHeight / 2, width: handleWidth, height: handleHeight)
gray(0.08).setFill()
NSBezierPath(roundedRect: handle, xRadius: handleHeight / 2, yRadius: handleHeight / 2).fill()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: output))
