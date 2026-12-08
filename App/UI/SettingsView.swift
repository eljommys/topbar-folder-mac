import AppKit
import SwiftUI

/// Los ajustes, dentro del propio cajón: permisos, atajo y «siempre abierto».
struct SettingsView: View {
    let state: SystemState
    let arrange: () -> Void
    let back: () -> Void
    private let loginItem = LoginItem.shared
    private let hotKeys = HotKeySettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: back) {
                    Label("Cajón", systemImage: "chevron.left")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut(.cancelAction)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)

            SectionHeader("Barra de menús")
            VStack(alignment: .leading, spacing: 8) {
                Text("Lo que esté a la izquierda de la raya │ se guarda en el cajón; lo que esté a su derecha se queda a la vista. Para cambiar un icono de lado, mantén pulsada ⌘ y arrástralo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: arrange) {
                    Label("Ordenar la barra", systemImage: "arrow.left.and.right")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
            }
            .padding(.horizontal, 16)

            SectionHeader("Permisos")
            VStack(alignment: .leading, spacing: 10) {
                CheckRow(
                    isDone: state.canControl,
                    title: "Abrir los iconos desde el cajón",
                    detail: state.canControl
                        ? "Al elegir un icono, el cajón lo pulsa por ti y se abre su menú."
                        : "Permiso de Accesibilidad. Sin él, elegir un icono solo saca los iconos a la barra y lo pulsas tú.",
                    actionTitle: state.canControl ? nil : "Dar permiso",
                    action: Permissions.requestAccessibility
                )
                CheckRow(
                    isDone: state.canSeeIcons,
                    title: "Ver los iconos tal cual",
                    detail: state.canSeeIcons
                        ? "El cajón enseña cada icono como se ve en la barra de menús."
                        : "Permiso de Grabación de pantalla, solo para copiar el dibujo de cada icono; no se graba ni se guarda nada. Sin él, el cajón enseña el icono de la app.",
                    actionTitle: state.canSeeIcons ? nil : "Dar permiso",
                    action: Permissions.requestScreenRecording
                )
            }
            .padding(.horizontal, 16)

            Divider().padding(.top, 12)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Atajo para abrir el cajón")
                        .font(.callout)
                    Spacer()
                    ShortcutRecorder()
                }
                if let problem = hotKeys.problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Toggle("Mantener siempre abierto", isOn: Binding(
                        get: { loginItem.isEnabled },
                        set: { loginItem.set($0) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.callout)
                    .onAppear { loginItem.refresh() }

                    Spacer()

                    Menu {
                        Button("Ajustes de Accesibilidad…", action: Permissions.openAccessibilitySettings)
                        Button("Ajustes de Grabación de pantalla…", action: Permissions.openScreenRecordingSettings)
                        Divider()
                        // Sin ⌘Q: el panel recibe el teclado aunque estés en otra app, y un ⌘Q pensado para
                        // esa app cerraría el cajón. Salir solo con un clic explícito.
                        Button("Salir del cajón") {
                            AppLifecycle.shared.userRequestedQuit = true
                            NSApp.terminate(nil)
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Más opciones")
                }
                Text("Al salir, los iconos guardados vuelven a la barra de menús.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}

private struct SectionHeader: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)
    }
}

/// Una comprobación con su marca, su explicación y, si falta, el botón para arreglarla.
private struct CheckRow: View {
    let isDone: Bool
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let actionTitle: LocalizedStringKey?
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(isDone ? Color.secondary : Color.orange)
                .font(.body)
                .accessibilityLabel(isDone ? Text("Listo") : Text("Falta"))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
    }
}

/// El aviso que se ve mientras se ordena la barra, bajo el cajón. No se cierra al hacer clic fuera:
/// se está arrastrando en la barra de menús.
struct ArrangeHint: View {
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Ordenando la barra", systemImage: "arrow.left.and.right")
                .font(.headline)
            Text("Mantén pulsada ⌘ y arrastra los iconos. A la izquierda de la raya │ se guardan en el cajón; a su derecha se quedan a la vista.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Listo", action: done)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.regular)
            }
        }
        .padding(14)
        .frame(width: 300)
        .fixedSize(horizontal: false, vertical: true)
        .tint(.primary)
    }
}
