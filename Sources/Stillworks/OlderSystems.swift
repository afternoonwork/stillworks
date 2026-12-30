import SwiftUI

/// macOS 12 and 13 have no panel at the side and 12 has no grouped forms. STILLWORKS_OLD=1 shows their window on a newer system.
private let old = ProcessInfo.processInfo.environment["STILLWORKS_OLD"] != nil

extension View {
    /// The panel with the settings on the right.
    @ViewBuilder func settings(shown: Binding<Bool>, @ViewBuilder _ panel: () -> some View) -> some View {
        if #available(macOS 14, *), !old {
            inspector(isPresented: shown) { Group(content: panel).inspectorColumnWidth(min: 260, ideal: 270, max: 340) }
        } else {
            HStack(spacing: 0) {
                self
                if shown.wrappedValue {
                    Divider()
                    Group(content: panel).frame(width: 290).background(Color(nsColor: .windowBackgroundColor))
                }
            }
        }
    }
}

extension Scene {
    /// macOS 12 starts with the smallest size and then remembers what the user makes of it.
    func startSize(width: Double, height: Double) -> some Scene {
        if #available(macOS 13, *) { return defaultSize(width: width, height: height) } else { return self }
    }
}

@MainActor extension Form {
    @ViewBuilder func panel() -> some View {
        if #available(macOS 13, *), !old { formStyle(.grouped) } else { ScrollView { padding(16).frame(maxWidth: .infinity, alignment: .leading) } }
    }
}

/// A section with a title, which older systems show like any other text.
struct Part<Content: View>: View {
    let title: LocalizedStringKey, content: Content
    init(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) { (self.title, self.content) = (title, content()) }

    var body: some View {
        if #available(macOS 13, *), !old { Section(title) { content } } else { Section { content } header: { Text(title).font(.headline).padding(.top, 14) } }
    }
}

/// Takes the keys that belong to the film or the picture. SwiftUI passes them on only since macOS 14.
struct Keys: NSViewRepresentable {
    enum Key { case arrow(MoveCommandDirection), space, enter, escape }
    let desk: Desk
    var delete: (() -> Void)?
    let act: (Key, NSEvent.ModifierFlags) -> Bool

    func makeNSView(context: Context) -> Taker { Taker() }
    func updateNSView(_ view: Taker, context: Context) {
        (view.act, view.remove) = (act, delete)
        desk.keys = view
    }

    final class Taker: NSView, NSUserInterfaceValidations {
        var act: ((Key, NSEvent.ModifierFlags) -> Bool)?, remove: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(self) }  // the window is not ready for it yet
        }

        override func keyDown(with event: NSEvent) {
            let key: Key? = switch event.specialKey {
            case .leftArrow: .arrow(.left)
            case .rightArrow: .arrow(.right)
            case .upArrow: .arrow(.up)
            case .downArrow: .arrow(.down)
            case .carriageReturn, .enter: .enter
            case .delete, .backspace, .deleteForward: nil
            default: event.charactersIgnoringModifiers == " " ? .space : event.charactersIgnoringModifiers == "\u{1b}" ? .escape : nil
            }
            if let key, act?(key, event.modifierFlags) == true { return }
            if key == nil, let remove, [.delete, .backspace, .deleteForward].contains(event.specialKey) { return remove() }
            super.keyDown(with: event)
        }

        /// Edit > Delete
        @objc func delete(_ sender: Any?) { remove?() }
        func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool { item.action != #selector(delete(_:)) || remove != nil }
    }
}
