import SwiftUI
import SweepCore

struct CategoryView: View {
    @Environment(AppModel.self) private var model
    let category: SweepCategory
    @State private var search = ""

    private var shown: [SweepItem] {
        let all = model.items[category] ?? []
        guard !search.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.path.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                CategoryBadge(category: category, size: 46)
                VStack(alignment: .leading, spacing: 4) {
                    Text(category.title).font(.system(size: 24, weight: .bold))
                    Text(category.summary).font(.system(size: 13)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                TextField("Search", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
            }
            .padding(.horizontal, 28)
            .padding(.top, 44)
            .padding(.bottom, 18)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    group(.safe, "Safe to clear", Theme.mint)
                    group(.review, "Check first", Theme.amber)
                    group(.guided, "Remove in its own app", Theme.sky)
                    if shown.isEmpty {
                        Text(search.isEmpty ? "Nothing left here." : "No matches for “\(search)”.")
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 60)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
            }
            footer
        }
    }

    @ViewBuilder
    private func group(_ risk: Risk, _ title: String, _ tint: Color) -> some View {
        let list = shown.filter { $0.risk == risk }
        if !list.isEmpty {
            let allOn = list.allSatisfy { model.selected.contains($0.id) }
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(formatBytes(list.reduce(0) { $0 + $1.size }))
                    .font(.system(size: 13)).monospacedDigit().foregroundStyle(Theme.muted)
                Spacer()
                if risk != .guided {
                    Button(allOn ? "Deselect all" : "Select all") { model.setSelected(list, !allOn) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.mint)
                }
            }
            .padding(.top, 14)
            .padding(.bottom, 4)
            ForEach(list) { ItemRow(item: $0) }
        }
    }

    /// Clears this category only. Clearing everything is still here, but secondary.
    private var footer: some View {
        let here = model.selectedTotal(category)
        let elsewhere = model.selectedBytes - here
        let choices = (model.items[category] ?? []).filter { $0.risk != .guided }
        return HStack(spacing: 12) {
            if choices.isEmpty {
                Text("Remove these in their own app.").font(.system(size: 13)).foregroundStyle(Theme.muted)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(here > 0 ? "\(formatBytes(here)) selected here" : "Nothing selected here")
                        .font(.system(size: 14, weight: .semibold)).rolling(here)
                    if elsewhere > 0 {
                        Text("\(formatBytes(elsewhere)) selected in other categories stays as it is")
                            .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                }
                .monospacedDigit()
                .lineLimit(1)
                Spacer()
                if here == 0 {
                    Button("Select All") { model.setSelected(choices, true) }.buttonStyle(QuietButton())
                } else if elsewhere > 0 {
                    Button("Clear Everything Selected…") { model.askToClear() }.buttonStyle(QuietButton())
                }
                Button("Clear \(category.title)…") { model.askToClear(only: category) }
                    .buttonStyle(PrimaryButton())
                    .disabled(here == 0 || model.cleaning)
            }
        }
        .frame(minHeight: 42)
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .background(Color.black.opacity(0.2))
        .animation(Motion.snap, value: here == 0)
    }
}

struct ItemRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: SweepItem
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            if item.risk != .guided {
                Toggle("Select \(item.name)", isOn: Binding(
                    get: { model.selected.contains(item.id) },
                    set: { on in model.setSelected([item], on) }
                ))
                .toggleStyle(.checkbox)
                .labelsHidden()
            }
            Image(nsImage: MacBridge.icon(for: item)).resizable().frame(width: 30, height: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text(item.note)
                    .font(.system(size: 12))
                    .foregroundStyle(item.risk == .review ? Theme.amber : Theme.muted)
                    .lineLimit(1)
                Text(location).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
            }
            .help(shortPath(item.path))
            Spacer(minLength: 12)
            Text(formatBytes(item.size)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            if let app = item.managedBy, MacBridge.canOpen(app) {
                Button("Open App") { MacBridge.openApp(app) }.buttonStyle(QuietButton())
            }
            Button { MacBridge.reveal(item.path) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(QuietButton())
                .help("Show in Finder")
                .accessibilityLabel("Show \(item.name) in Finder")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(hovering ? Theme.color(item.category).opacity(0.14) : Theme.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.color(item.category).opacity(hovering ? 0.4 : 0), lineWidth: 1))
        .contentShape(Rectangle())
        .offset(x: hovering && !reduceMotion ? 3 : 0, y: 0)
        .animation(Motion.snap, value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { model.toggle(item) }
    }

    private var location: String {
        let path = shortPath(item.path)
        guard let date = item.modified else { return path }
        return path + "  ·  changed " + date.formatted(date: .abbreviated, time: .omitted)
    }
}

struct ConfirmSheet: View {
    @Environment(AppModel.self) private var model
    @State private var mode: RemovalMode = .trash

    var body: some View {
        let only = model.clearing
        let chosen = model.selectedItems(only: only).sorted { $0.size > $1.size }
        let bytes: Int64 = chosen.reduce(0) { $0 + $1.size }
        let others: Int64 = model.selectedBytes - bytes
        let running = MacBridge.runningApps(using: chosen)
        let review = chosen.filter { $0.risk == .review }.count
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(only.map { "Clear \(formatBytes(bytes)) from \($0.title)?" } ?? "Clear \(formatBytes(bytes))?")
                    .font(.system(size: 22, weight: .bold))
                if only != nil && others > 0 {
                    Text("Only this category. The \(formatBytes(others)) selected elsewhere won’t be touched.")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                }
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(chosen) { item in
                        HStack(spacing: 10) {
                            Circle().fill(item.risk == .review ? Theme.amber : Theme.mint).frame(width: 7, height: 7)
                                .accessibilityLabel(item.risk == .review ? "Check first" : "Safe to clear")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Text(shortPath(item.path)).font(.system(size: 11)).foregroundStyle(Theme.muted)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(formatBytes(item.size)).font(.system(size: 12)).monospacedDigit()
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(.horizontal, 14)
            }
            .frame(height: 220)
            .panel()

            if review > 0 {
                notice(review == 1 ? "1 item is marked “Check first”. Make sure you don’t need it."
                                   : "\(review) items are marked “Check first”. Make sure you don’t need them.")
            }
            if !running.isEmpty {
                notice("Quit these first, or they may misbehave: \(running.joined(separator: ", ")).")
            }

            Picker("How to clear", selection: $mode) {
                Text("Move to Trash (you can undo it)").tag(RemovalMode.trash)
                Text("Delete permanently (frees space now, can’t be undone)").tag(RemovalMode.permanent)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            HStack {
                Spacer()
                Button("Cancel") { model.confirming = false }
                    .buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button(mode == .trash ? "Move to Trash" : "Delete Permanently") { model.clean(mode) }
                    .buttonStyle(PrimaryButton(tint: mode == .trash ? Theme.accent
                        : LinearGradient(colors: [Theme.coral, Theme.amber], startPoint: .leading, endPoint: .trailing)))
                    .disabled(chosen.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 560)
        .foregroundStyle(Theme.text)
        .background(Theme.background)
    }

    private func notice(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.amber).accessibilityHidden(true)
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}
