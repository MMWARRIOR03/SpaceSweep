import SwiftUI
import SweepCore

struct ExplorerView: View {
    let explorer: ExplorerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Folder Explorer").font(.system(size: 24, weight: .bold))
                        Text("See what each folder really uses. Click a folder to look inside. Nothing can be deleted here.")
                            .font(.system(size: 13)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button("Refresh") { explorer.open(explorer.folder, fresh: true) }.buttonStyle(QuietButton())
                }
                trail
            }
            .padding(.horizontal, 28)
            .padding(.top, 44)
            .padding(.bottom, 14)

            if explorer.loading {
                message("Measuring… \(formatBytes(explorer.liveBytes)) so far", spinner: true)
            } else if explorer.blocked {
                message("macOS won’t let SpaceSweep open this folder. Full Disk Access may help.", spinner: false)
            } else if let entries = explorer.entries {
                list(entries)
            } else {
                Spacer()
            }
        }
        .onAppear { if explorer.entries == nil { explorer.open(explorer.folder) } }
        .onDisappear { explorer.stop() }
    }

    private var trail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(explorer.trail, id: \.path) { step in
                    if step.path != explorer.trail.first?.path {
                        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                    Button(step.name) { explorer.open(step.path) }
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: step.path == explorer.folder ? .semibold : .regular))
                        .foregroundStyle(step.path == explorer.folder ? Theme.text : Theme.mint)
                }
                if !explorer.loading {
                    Text("·  \(formatBytes(explorer.total))").font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.muted)
                }
            }
        }
    }

    private func list(_ entries: [FolderEntry]) -> some View {
        let biggest = max(1, entries.first?.bytes ?? 1)
        return ScrollView {
            LazyVStack(spacing: 5) {
                if explorer.deniedCount > 0 {
                    Text("Sizes may be low: macOS blocked \(explorer.deniedCount) folder\(explorer.deniedCount == 1 ? "" : "s") inside here.")
                        .font(.system(size: 12)).foregroundStyle(Theme.amber)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 4)
                }
                ForEach(entries) { e in
                    HStack(spacing: 8) {
                        Button { if e.isFolder { explorer.open(e.path) } } label: { row(e, share: Double(e.bytes) / Double(biggest)) }
                            .buttonStyle(.plain)
                        Button { MacBridge.reveal(e.path) } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(QuietButton())
                            .help("Show in Finder")
                            .accessibilityLabel("Show \(e.name) in Finder")
                    }
                }
                if entries.isEmpty { Text("This folder is empty.").foregroundStyle(Theme.muted).padding(.top, 60) }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 24)
        }
    }

    private func row(_ e: FolderEntry, share: Double) -> some View {
        HStack(spacing: 12) {
            Image(nsImage: MacBridge.icon(forPath: e.path)).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
            Text(e.name).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 12)
            Text(formatBytes(e.bytes)).font(.system(size: 13, weight: .medium)).monospacedDigit()
            Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Theme.muted).opacity(e.isFolder ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(alignment: .leading) {
            GeometryReader { g in
                RoundedRectangle(cornerRadius: 9).fill(Theme.panel)
                RoundedRectangle(cornerRadius: 9).fill(Theme.sky.opacity(0.22)).frame(width: max(4, g.size.width * share))
            }
        }
        .contentShape(Rectangle())
    }

    private func message(_ text: String, spinner: Bool) -> some View {
        VStack(spacing: 14) {
            if spinner { ProgressView().controlSize(.regular) }
            Text(text).font(.system(size: 14)).monospacedDigit().foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
