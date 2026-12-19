import AppKit
import SwiftUI

// Ethan wants each gear to present its own dialog. Size the window from
// the whole editor, with one vertical scroll area when it exceeds the display.
struct SettingsDialogBounds: Equatable {
    let width: CGFloat
    let height: CGFloat
    init(screen: CGSize, idealWidth: CGFloat, contentHeight: CGFloat) {
        width = max(1, min(idealWidth, screen.width - 48))
        height = max(1, min(ceil(contentHeight), screen.height - 100))
    }
}

// The modal sheet used to take over the window's drag region and size itself
// to the monitor. Keep editors *inside* their own palette, below its native
// drag area. A nested spelling editor leaves the parent's draft alive. — GPT-6.3 Astra
@MainActor final class SettingsDeck: ObservableObject {
    struct Editor: Identifiable {
        let id: UUID
        let view: AnyView
        let close: () -> Void
    }
    @Published private(set) var editors: [Editor] = []
    func open(_ editor: Editor) {
        if let index = editors.firstIndex(where: { $0.id == editor.id }) {
            editors[index] = editor
        } else { editors.append(editor) }
    }
    func close(_ id: UUID) {
        guard let index = editors.firstIndex(where: { $0.id == id }) else { return }
        let removed = Array(editors[index...])
        editors.removeSubrange(index...)
        for entry in removed.reversed() { entry.close() }
    }
}

private extension EnvironmentValues {
    @Entry var settingsDeck: SettingsDeck?
    @Entry var paletteSize: CGSize?
    @Entry var currentEditorID: UUID?
}

// Standalone editor previews can still be presented in a native sheet.
@propertyWrapper struct DismissSettings: DynamicProperty {
    @Environment(\.currentEditorID) private var editorID
    @Environment(\.settingsDeck) private var deck
    @Environment(\.dismiss) private var dismiss
    @MainActor var wrappedValue: () -> Void { { if let editorID, let deck { deck.close(editorID) } else { dismiss() } } }
}

private struct SettingsPresenter<ID: Hashable, Editor: View>: ViewModifier {
    @Environment(\.settingsDeck) private var deck
    @State private var id = UUID()
    @Binding var selection: ID?
    let close: () -> Void
    @ViewBuilder let editor: () -> Editor
    func body(content: Content) -> some View {
        content.onChange(of: selection, initial: true) { _, value in
            guard let deck else { return }
            if let value {
                deck.open(.init(id: id, view: AnyView(editor().id(value)), close: close))
            } else { deck.close(id) }
        }
    }
}

struct SettingsPalette: ViewModifier {
    @StateObject private var deck = SettingsDeck()
    func body(content: Content) -> some View {
        let showing = !deck.editors.isEmpty
        content
            .disabled(showing).accessibilityHidden(showing)
            .overlay {
                if showing {
                    GeometryReader { geo in
                        ZStack {
                            Color.black.opacity(0.2).contentShape(Rectangle())
                                .gesture(WindowDragGesture()).accessibilityHidden(true)
                            ForEach(deck.editors) { editor in
                                let top = deck.editors.last?.id == editor.id
                                editor.view
                                    .environment(\.paletteSize, geo.size)
                                    .environment(\.currentEditorID, editor.id)
                                    .background(.background, in: RoundedRectangle(cornerRadius: 15))
                                    .clipShape(RoundedRectangle(cornerRadius: 15))
                                    .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.12)))
                                    .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
                                    .opacity(top ? 1 : 0).allowsHitTesting(top)
                                    .accessibilityHidden(!top).disabled(!top)
                            }
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    }
                }
            }
            .environment(\.settingsDeck, deck)
            .onDisappear { if let first = deck.editors.first { deck.close(first.id) } }
    }
}

private struct SettingsDialog: ViewModifier {
    let width: CGFloat
    @State private var measuredHeight: CGFloat?
    @Environment(\.paletteSize) private var palette
    func body(content: Content) -> some View {
        let size = palette ?? NSScreen.main?.visibleFrame.size ?? CGSize(width: 900, height: 700)
        let bounds = SettingsDialogBounds(screen: size, idealWidth: width, contentHeight: measuredHeight ?? 320)
        ScrollView([.vertical, .horizontal]) {
            content
                .environment(\.inSettingsDialog, true)
                .frame(minWidth: bounds.width, idealWidth: bounds.width, maxWidth: bounds.width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { value in
                    if value > 0 { measuredHeight = value }
                }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: bounds.width, height: bounds.height)
        .accessibilityIdentifier("settingsDialog")
        .hchatSheet()
    }
}

extension View {
    func settingsDialog(width: CGFloat) -> some View { modifier(SettingsDialog(width: width)) }
    func settingsSheet<Editor: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> Editor) -> some View {
        modifier(SettingsPresenter(selection: Binding<Bool?>(get: { isPresented.wrappedValue ? true : nil },
                                                               set: { isPresented.wrappedValue = $0 == true }), close: {
            isPresented.wrappedValue = false
        }, editor: content))
    }
    func settingsSheet<Item: Identifiable, Editor: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                        @ViewBuilder content: @escaping (Item) -> Editor) -> some View {
        modifier(SettingsPresenter(selection: Binding<Item.ID?>(get: { item.wrappedValue?.id },
                                                               set: { if $0 == nil { item.wrappedValue = nil } }), close: {
            item.wrappedValue = nil
            onDismiss?()
        }) {
            if let selected = item.wrappedValue { content(selected) }
        })
    }
}

struct AppOptionsDialog<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: () -> Content
    @DismissSettings private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HChatSectionTitle(title: title, symbol: symbol)
                Spacer()
                Button("Done", systemImage: "checkmark") { dismiss() }.keyboardShortcut(.cancelAction)
                    .help("Close these settings.")
            }
            content()
        }
        .padding(20).settingsDialog(width: 480)
    }
}
