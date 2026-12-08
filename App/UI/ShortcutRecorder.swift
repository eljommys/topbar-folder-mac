import AppKit
import SwiftUI

/// Botón para elegir el atajo: al pulsarlo, la siguiente combinación de teclas pasa a ser el atajo.
/// Esc cancela.
struct ShortcutRecorder: View {
    private let settings = HotKeySettings.shared
    @State private var isRecording = false
    @State private var pressedModifiers = ""
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(label)
                    .font(.callout.monospaced())
                    .frame(minWidth: 70)
            }
            .help(isRecording ? "Pulsa la combinación nueva, o Esc para cancelar" : "Cambiar el atajo")

            if settings.combo != nil, !isRecording {
                Button {
                    settings.set(nil)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Quitar el atajo")
                .accessibilityLabel("Quitar el atajo")
            }
        }
        .controlSize(.small)
        .onDisappear(perform: stopRecording)
    }

    private var label: String {
        if isRecording {
            return pressedModifiers.isEmpty ? String(localized: "Pulsa el atajo…") : pressedModifiers
        }
        return settings.displayString ?? String(localized: "Ninguno")
    }

    private func startRecording() {
        settings.pause()
        isRecording = true
        pressedModifiers = ""
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event)
            return nil   // la pulsación no llega a ninguna otra parte (tampoco cierra el panel con Esc)
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard isRecording else { return }
        isRecording = false
        pressedModifiers = ""
        settings.resume()
    }

    private func handle(_ event: NSEvent) {
        if event.type == .flagsChanged {
            pressedModifiers = Self.symbols(for: event.modifierFlags)
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53, flags.isDisjoint(with: [.control, .option, .command, .shift]) {   // Esc
            stopRecording()
            return
        }
        guard let combo = KeyCombo(event: event) else {
            NSSound.beep()   // sin ⌃, ⌥ o ⌘: se dispararía al escribir
            return
        }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        pressedModifiers = ""
        settings.set(combo)
    }

    private static func symbols(for flags: NSEvent.ModifierFlags) -> String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text
    }
}
