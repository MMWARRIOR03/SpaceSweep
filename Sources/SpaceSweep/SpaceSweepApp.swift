import SwiftUI
import SweepCore

@main
struct SpaceSweepApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        Window("SpaceSweep", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 1020, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1200, height: 780)
        .commands {
            CommandMenu("Scan") {
                Button("Scan Now") { model.startScan() }
                    .keyboardShortcut("r")
                    .disabled(model.phase == .scanning || model.cleaning)
                Button("Back in Disk Map") { model.map.goBack() }
                    .keyboardShortcut("[")
                    .disabled(model.pane != .map || !model.map.canGoBack)
                Button("Forward in Disk Map") { model.map.goForward() }
                    .keyboardShortcut("]")
                    .disabled(model.pane != .map || !model.map.canGoForward)
            }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var model = model
        let page: AnyTransition = reduceMotion ? .opacity : Motion.page
        HStack(spacing: 0) {
            Sidebar()
            Rectangle().fill(Theme.line).frame(width: 1)
            ZStack {
                switch model.pane {
                case .home: HomeView().transition(page)
                case .category(let c): CategoryView(category: c).id(c).transition(page)
                case .map: MapView(map: model.map).transition(page)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(Motion.glide, value: model.pane)
        }
        .foregroundStyle(Theme.text)
        .background { Backdrop(tint: Theme.wash(model.pane)) }
        .ignoresSafeArea()
        .sheet(isPresented: $model.confirming) { ConfirmSheet() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshStatus()
        }
    }
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SpaceSweep")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .padding(.leading, 12)
                .padding(.bottom, 14)

            SidebarRow(title: "Smart Scan", symbol: "sparkles", tint: Theme.mint, detail: nil, busy: model.phase == .scanning || model.cleaning, pane: .home, highlight: highlight)
            SidebarRow(title: "Disk Map", symbol: "square.grid.3x3.square", tint: Theme.sky,
                       detail: model.map.tree.map { formatBytes($0.root.bytes) }, busy: model.map.scanning, pane: .map, highlight: highlight)

            Text("What was found")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.leading, 12)
                .padding(.top, 18)
                .padding(.bottom, 4)

            ForEach(SweepCategory.allCases) { c in
                SidebarRow(title: c.title, symbol: c.symbol, tint: Theme.color(c),
                           detail: model.items[c] == nil ? nil : formatBytes(model.total(c)), pane: .category(c), highlight: highlight)
                    .disabled(model.items[c] == nil)
                    .opacity(model.items[c] == nil ? 0.45 : 1)
                    .animation(.easeOut(duration: 0.3), value: model.items[c] == nil)
            }
            Spacer()
            if !model.fullDiskAccess { AccessCard() }
        }
        .padding(.top, 48)
        .padding([.horizontal, .bottom], 12)
        .frame(width: 250)
        .animation(reduceMotion ? nil : Motion.glide, value: model.pane)
        .background(Color.black.opacity(0.18))
    }
}

struct SidebarRow: View {
    @Environment(AppModel.self) private var model
    let title: String
    let symbol: String
    let tint: Color
    let detail: String?
    var busy = false
    let pane: Pane
    let highlight: Namespace.ID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var bounces = 0

    var body: some View {
        let active = model.pane == pane
        let nudge: CGFloat = hovering && !active && !reduceMotion ? 3 : 0
        Button { model.pane = pane } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(tint).symbolEffect(.bounce, value: bounces).frame(width: 20)
                Text(title).font(.system(size: 13, weight: active ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 4)
                if busy {
                    ProgressView().controlSize(.small)
                } else if let detail {
                    Text(detail).font(.system(size: 11)).monospacedDigit().foregroundStyle(Theme.muted).lineLimit(1).fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                // One highlight that slides between rows.
                if active {
                    RoundedRectangle(cornerRadius: 10).fill(tint.opacity(0.18)).matchedGeometryEffect(id: "row", in: highlight)
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(hovering ? 0.07 : 0))
                }
            }
            .offset(x: nudge, y: 0)
            .animation(Motion.snap, value: hovering)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onChange(of: active) { _, now in if now && !reduceMotion { bounces += 1 } }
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
