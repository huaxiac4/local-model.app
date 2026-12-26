import SwiftUI
import AppKit

@main
struct LocalModelManagerApp: App {
    @StateObject private var store = ModelManagerStore()

    var body: some Scene {
        Window("LocalModel", id: "dashboard") {
            DashboardView(store: store)
                .frame(minWidth: 960, minHeight: 640)
                .preferredColorScheme(preferredColorScheme)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 820)

        MenuBarExtra {
            MenuBarView(store: store)
                .preferredColorScheme(preferredColorScheme)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        if store.runningCount > 0 {
            HStack(spacing: 4) {
                Image(systemName: "cpu.fill")
                    .symbolRenderingMode(.hierarchical)
                Text("\(store.runningCount)")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
        } else {
            Image(systemName: "cpu")
                .symbolRenderingMode(.hierarchical)
        }
    }

    private var preferredColorScheme: ColorScheme? {
        switch store.themeMode {
        case .auto:
            return nil
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}
