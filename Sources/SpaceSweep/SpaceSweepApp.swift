import SwiftUI
import SweepCore

@main
struct SpaceSweepApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        Window("SpaceSweep", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 960, minHeight: 660)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 740)
        .commands {
            CommandMenu("Scan") {
                Button("Scan Now") { model.startScan() }
                    .keyboardShortcut("r")
                    .disabled(model.phase == .scanning || model.cleaning)
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var explorer = ExplorerModel()

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 0) {
            Sidebar()
            Rectangle().fill(Theme.line).frame(width: 1)
            Group {
                switch model.pane {
                case .home: HomeView()
                case .category(let c): CategoryView(category: c).id(c)
                case .explorer: ExplorerView(explorer: explorer)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(Theme.text)
        .background(Theme.background)
        .ignoresSafeArea()
        .sheet(isPresented: $model.confirming) { ConfirmSheet() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshStatus()
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SpaceSweep")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .padding(.leading, 12)
                .padding(.bottom, 14)

            SidebarRow(title: "Smart Scan", symbol: "sparkles", tint: Theme.mint, detail: nil, pane: .home)
            SidebarRow(title: "Folder Explorer", symbol: "chart.bar.xaxis", tint: Theme.sky, detail: nil, pane: .explorer)

            Text("What was found")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.leading, 12)
                .padding(.top, 18)
                .padding(.bottom, 4)

            ForEach(SweepCategory.allCases) { c in
                SidebarRow(title: c.title, symbol: c.symbol, tint: Theme.color(c),
                           detail: model.items[c] == nil ? nil : formatBytes(model.total(c)), pane: .category(c))
                    .disabled(model.items[c] == nil)
                    .opacity(model.items[c] == nil ? 0.45 : 1)
            }
            Spacer()
            if !model.fullDiskAccess { AccessCard() }
        }
        .padding(.top, 48)
        .padding([.horizontal, .bottom], 12)
        .frame(width: 236)
        .background(Color.black.opacity(0.18))
    }
}

struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let title: String
    let symbol: String
    let tint: Color
    let detail: String?
    let pane: Pane

    var body: some View {
        let active = model.pane == pane
        Button { model.pane = pane } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(tint).frame(width: 20)
                Text(title).font(.system(size: 13, weight: active ? .semibold : .regular))
                Spacer()
                if let detail {
                    Text(detail).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(active ? Color.white.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct AccessCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Some folders are hidden").font(.system(size: 12, weight: .semibold))
            Text("Turn on Full Disk Access for SpaceSweep, then reopen it, to see everything.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Settings") { MacBridge.openFullDiskAccessSettings() }.buttonStyle(QuietButton())
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .panel()
    }
}
