import AppKit
import Carbon.HIToolbox
import Observation

/// Una combinación de teclas: código físico de la tecla y modificadores en formato Carbon.
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32

    /// ⌃⌥⌘B («barra»): tres modificadores, para no pisar los atajos de las apps.
    static let `default` = KeyCombo(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(controlKey | optionKey | cmdKey))

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Construye la combinación a partir de una pulsación. `nil` si no sirve como atajo global.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        let keyCode = UInt32(event.keyCode)

        // Sin ⌃, ⌥ o ⌘ el atajo se dispararía al escribir; solo las teclas de función valen solas.
        let strong = UInt32(controlKey | optionKey | cmdKey)
        guard carbon & strong != 0 || Self.functionKeys.contains(keyCode) else { return nil }
        self.init(keyCode: keyCode, modifiers: carbon)
    }

    /// Texto tal y como se muestra al usuario, con los símbolos en el orden de macOS: ⌃⌥⇧⌘.
    var displayString: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.keyName(keyCode)
    }

    private static let functionKeys: Set<UInt32> = Set([
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ].map(UInt32.init))

    private static let specialKeys: [Int: String] = [
        kVK_Space: "␣", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    /// Nombre de la tecla según la distribución de teclado activa (en un teclado español, «Ñ» es «Ñ»).
    private static func keyName(_ keyCode: UInt32) -> String {
        if let special = specialKeys[Int(keyCode)] { return special }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return "#\(keyCode)"
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var characters = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(
                layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, characters.count, &length, &characters
            )
        }
        guard status == noErr, length > 0 else { return "#\(keyCode)" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }
}

/// Atajo de teclado global. Usa la API de Carbon, que funciona dentro del sandbox
/// sin pedir permisos de Accesibilidad ni de Monitorización de entrada.
final class HotKey {
    struct RegistrationError: Error {
        let status: OSStatus
        /// Otra app ya usa esta combinación.
        var isTaken: Bool { status == OSStatus(eventHotKeyExistsErr) }
    }

    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(_ combo: KeyCombo, action: @escaping () -> Void) throws {
        self.action = action

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { hotKey.action() }
            return noErr
        }, 1, &eventType, context, &handler)
        guard installed == noErr else { throw RegistrationError(status: installed) }

        let identifier = EventHotKeyID(signature: OSType(0x4344_5257), id: 1)   // 'CDRW'
        // Las pulsaciones globales llegan al «event dispatcher», no al objetivo de la aplicación.
        let registered = RegisterEventHotKey(
            combo.keyCode, combo.modifiers, identifier, GetEventDispatcherTarget(), 0, &reference
        )
        guard registered == noErr else {
            if let handler { RemoveEventHandler(handler) }
            handler = nil
            throw RegistrationError(status: registered)
        }
    }

    deinit {
        if let reference { UnregisterEventHotKey(reference) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// El atajo que abre el cajón: el que ha elegido el usuario, guardado entre sesiones.
@Observable
final class HotKeySettings {
    static let shared = HotKeySettings()

    /// `nil` si el usuario lo ha desactivado.
    private(set) var combo: KeyCombo?
    /// Por qué no se pudo usar la última combinación elegida.
    private(set) var problem: String?

    @ObservationIgnored private var hotKey: HotKey?
    @ObservationIgnored private var action: () -> Void = {}
    @ObservationIgnored private let storageKey = "hotKey"
    @ObservationIgnored private let disabledKey = "hotKeyDisabled"

    /// Texto para la interfaz, o `nil` si no hay atajo.
    var displayString: String? { combo?.displayString }

    private init() {
        if UserDefaults.standard.bool(forKey: disabledKey) {
            combo = nil
        } else if let data = UserDefaults.standard.data(forKey: storageKey),
                  let saved = try? JSONDecoder().decode(KeyCombo.self, from: data) {
            combo = saved
        } else {
            combo = .default
        }
    }

    /// Registra el atajo guardado. Se llama una vez al arrancar.
    func activate(action: @escaping () -> Void) {
        self.action = action
        guard let combo else {
            Diagnostics.log("atajo: ninguno")
            return
        }
        do {
            hotKey = try HotKey(combo, action: action)
            Diagnostics.log("atajo: \(combo.displayString) listo")
        } catch let error as HotKey.RegistrationError {
            problem = Self.message(for: error, combo: combo)
            Diagnostics.log("atajo: \(combo.displayString) no se pudo registrar (error \(error.status))")
        } catch {}
    }

    /// Cambia el atajo. Si la combinación nueva no se puede usar, se queda el anterior.
    func set(_ newCombo: KeyCombo?) {
        problem = nil
        guard let newCombo else {
            hotKey = nil
            combo = nil
            save()
            return
        }
        let previous = combo
        hotKey = nil   // libera la combinación actual por si se vuelve a elegir la misma
        do {
            hotKey = try HotKey(newCombo, action: action)
            combo = newCombo
            save()
        } catch let error as HotKey.RegistrationError {
            problem = Self.message(for: error, combo: newCombo)
            if let previous { hotKey = try? HotKey(previous, action: action) }
        } catch {}
    }

    /// Mientras se graba un atajo nuevo, el actual no debe dispararse.
    func pause() { hotKey = nil }

    func resume() {
        guard hotKey == nil, let combo else { return }
        hotKey = try? HotKey(combo, action: action)
    }

    private func save() {
        UserDefaults.standard.set(combo == nil, forKey: disabledKey)
        if let combo, let data = try? JSONEncoder().encode(combo) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private static func message(for error: HotKey.RegistrationError, combo: KeyCombo) -> String {
        if error.isTaken {
            return String(localized: "\(combo.displayString) ya lo usa otra app. Elige otra combinación.")
        }
        return String(localized: "No se pudo usar \(combo.displayString) (error \(Int(error.status))).")
    }
}
