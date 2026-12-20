import AppKit
import SwiftUI
import PsiCore

struct MainWindowView: View {
    @Bindable var store: AppStore

    var body: some View {
        ZStack(alignment: .topTrailing) {
            HStack(spacing: 0) {
                SidebarRailView(store: store)

                ZStack {
                    ChatCanvasView(store: store)
                        .animation(.easeInOut(duration: 0.16), value: store.selectedBotID)

                    VStack(spacing: 0) {
                        TopBarView(store: store)
                        Spacer()
                        ComposerBarView(store: store)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            DesktopPiPView()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .background(PsiTheme.canvasBackground)
        .ignoresSafeArea(.container, edges: .top)
        .background(WindowAccessor())
        .preferredColorScheme(.dark)
        .sheet(isPresented: $store.showNewBotSheet) {
            NewBotSheet(store: store)
        }
        .sheet(isPresented: $store.showDirectorySheet) {
            BotDirectorySheet(store: store)
        }
        .sheet(isPresented: $store.showSettingsSheet) {
            SettingsSheet(store: store)
        }
    }
}

private struct WindowAccessor: NSViewRepresentable {
    final class Coordinator {
        var configuredWindowNumber: Int?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            configureOnce(window, coordinator: coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window {
            configureOnce(window, coordinator: context.coordinator)
        }
    }

    @MainActor
    private func configureOnce(_ window: NSWindow, coordinator: Coordinator) {
        guard coordinator.configuredWindowNumber != window.windowNumber else { return }
        coordinator.configuredWindowNumber = window.windowNumber

        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(srgbRed: 0.071, green: 0.071, blue: 0.071, alpha: 1.0)
    }
}
