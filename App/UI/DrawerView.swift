import AppKit
import SwiftUI

/// Lo que el cajón necesita del resto de la app.
struct DrawerActions {
    var open: (MenuBarItem) -> Void = { _ in }
    var arrange: () -> Void = {}
    var close: () -> Void = {}
}

/// El cajón: los iconos guardados, en filas como en la barra de menús. Pulsar uno abre su menú.
/// La rueda pasa a los ajustes.
struct DrawerView: View {
    let bar: Bar
    let state: SystemState
    let actions: DrawerActions
    @State private var showsSettings = false
    @State private var hovered: MenuBarItem?
    @AppStorage(Preferences.hasSeenWelcome) private var hasSeenWelcome = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsSettings {
                SettingsView(state: state, arrange: actions.arrange) { showsSettings = false }
            } else {
                content
            }
        }
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        // Estética en blanco y negro: los controles no toman el color de acento del sistema.
        .tint(.primary)
    }

    @ViewBuilder
    private var content: some View {
        if !hasSeenWelcome {
            WelcomeCard { hasSeenWelcome = true }
                .padding([.horizontal, .top], 12)
        }
        if bar.isMisordered {
            Notice(
                systemImage: "exclamationmark.triangle",
                title: "La raya está a la derecha del cajón",
                detail: "Así no se puede guardar nada. Mantén pulsada ⌘ y arrastra la raya │ a la izquierda del icono del cajón."
            )
            .padding([.horizontal, .top], 12)
        } else if !state.canControl {
            Notice(
                systemImage: "hand.tap",
                title: "Abrir los iconos desde aquí",
                detail: "Con el permiso de Accesibilidad, al elegir un icono el cajón lo pulsa por ti. Sin él, saca los iconos a la barra y lo pulsas tú.",
                actionTitle: "Dar permiso",
                action: Permissions.requestAccessibility
            )
            .padding([.horizontal, .top], 12)
        }

        if bar.hiddenItems.isEmpty {
            EmptyDrawer()
                .padding(16)
        } else {
            FlowLayout(spacing: 4) {
                ForEach(bar.hiddenItems) { item in
                    ItemChip(item: item, revision: bar.revision, isHovered: hovered == item) {
                        actions.open(item)
                    }
                    .onHover { inside in
                        if inside { hovered = item } else if hovered == item { hovered = nil }
                    }
                    .contextMenu {
                        Button("Abrir") { actions.open(item) }
                        Button("Ordenar la barra…", action: actions.arrange)
                    }
                }
            }
            .padding(10)
        }

        Divider()
        HStack(spacing: 8) {
            if let hovered {
                Text(hovered.displayName)
                    .font(.callout)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Button(action: actions.arrange) {
                    Label("Ordenar la barra", systemImage: "arrow.left.and.right")
                }
                .buttonStyle(.borderless)
                .font(.callout)
                .help("Saca todos los iconos para moverlos con ⌘ + arrastrar")
            }
            Spacer()
            if !state.canSeeIcons, !bar.hiddenItems.isEmpty {
                Button("Ver los iconos tal cual", action: Permissions.requestScreenRecording)
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Con el permiso de Grabación de pantalla, el cajón enseña cada icono como se ve en la barra")
            }
            Button {
                showsSettings = true
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Ajustes")
            .accessibilityLabel("Ajustes")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

// MARK: Iconos

/// Un icono guardado: su imagen de la barra, o el icono de su app si no hay captura.
private struct ItemChip: View {
    let item: MenuBarItem
    /// Solo para que SwiftUI lo redibuje cuando llegan imágenes nuevas.
    let revision: Int
    let isHovered: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            artwork
                .frame(minWidth: 22, minHeight: 22)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.12) : Color.clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(item.displayName)
        .accessibilityLabel(item.displayName)
    }

    @ViewBuilder
    private var artwork: some View {
        if let glyph = ItemImages.shared.glyph(for: item.windowID) {
            let size = Self.fit(glyph.image.size)
            if glyph.isTemplate {
                Image(nsImage: glyph.image)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .foregroundStyle(.primary)
            } else {
                Image(nsImage: glyph.image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
            }
        } else if let system = item.systemItem {
            Image(systemName: system.symbol)
                .font(.system(size: 14))
                .foregroundStyle(.primary)
        } else if let icon = Self.appIcon(for: item) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 20, height: 20)
        } else {
            Image(systemName: "questionmark.square.dashed")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        }
    }

    /// Las capturas tienen el alto de la barra; se dejan en 18 puntos de alto como mucho.
    private static func fit(_ size: NSSize) -> CGSize {
        let maxHeight: CGFloat = 18
        guard size.height > maxHeight, size.height > 0 else { return size }
        return CGSize(width: size.width * maxHeight / size.height, height: maxHeight)
    }

    private static func appIcon(for item: MenuBarItem) -> NSImage? {
        guard let pid = item.owner?.pid else { return nil }
        return NSRunningApplication(processIdentifier: pid)?.icon
    }
}

/// Coloca las vistas en filas, de izquierda a derecha, y salta de fila cuando no caben.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.reduce(0) { $0 + $1.height } + CGFloat(max(rows.count - 1, 0)) * spacing
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width, !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

// MARK: Avisos

private struct EmptyDrawer: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("El cajón está vacío")
                .font(.callout.weight(.medium))
            Text("Para guardar un icono aquí, mantén pulsada ⌘ y arrástralo en la barra de menús a la izquierda de la raya │.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct Notice: View {
    let systemImage: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    var actionTitle: LocalizedStringKey?
    var action: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct WelcomeCard: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tus iconos, guardados en un cajón")
                .font(.headline)
            Text("Todo lo que esté a la izquierda de la raya │ se guarda aquí y deja de ocupar la barra (y de quedarse tras la cámara). Para dejar uno a la vista, pulsa «Ordenar la barra», mantén ⌘ y arrástralo a la derecha del cajón.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                // Una app de barra de menús solo sirve si está en marcha: se ofrece, pero lo decide el usuario.
                if !LoginItem.shared.isEnabled {
                    Button("Mantener siempre abierto") {
                        LoginItem.shared.set(true)
                        dismiss()
                    }
                    .keyboardShortcut(.defaultAction)
                }
                Button(LoginItem.shared.isEnabled ? "Entendido" : "Ahora no", action: dismiss)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}
