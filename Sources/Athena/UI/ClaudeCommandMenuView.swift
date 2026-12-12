// ClaudeCommandMenuView.swift
// Athena — the composer's command menu and @-file picker, drawn as the
// extension's menu card: sections with faint headers, hover-highlighted
// rows, descriptions as tooltips, switches, the model and effort controls.
// Swift 6, strict concurrency.

import SwiftUI

// MARK: - ClaudeCommandMenuView

struct ClaudeCommandMenuView: View {
    @Environment(AppState.self) private var appState

    enum Content {
        case menu([ClaudeMenuItem])
        case files([QuickOpenEntry])

        var count: Int {
            switch self {
            case .menu(let items):   return items.count
            case .files(let items):  return items.count
            }
        }
    }

    let content: Content
    let selectedIndex: Int
    /// The "Filter actions…" field, when the menu was opened by its button.
    var filter: Binding<String>? = nil
    let onHover: (Int) -> Void
    let onSelectItem: (ClaudeMenuItem) -> Void
    let onSelectFile: (QuickOpenEntry) -> Void
    /// Keys typed in the filter field: ↑ ↓ ↩ ⇥ ⎋.
    var onFilterKey: (KeyEquivalent) -> KeyPress.Result = { _ in .ignored }

    @FocusState private var filterFocused: Bool

    var body: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(8))
        VStack(spacing: 0) {
            if let filter {
                filterField(filter)
            } else {
                Color.clear.frame(height: appState.sf(4))
            }
            list
        }
        .background(style.menuBackground, in: shape)
        .overlay(shape.strokeBorder(style.inputBorder, lineWidth: 1))
        .clipShape(shape)
    }

    // MARK: Filter

    private func filterField(_ text: Binding<String>) -> some View {
        let style = appState.claudeStyle
        return TextField("", text: text,
                         prompt: Text("Filter actions…").foregroundStyle(style.foreground.opacity(0.5)))
            .textFieldStyle(.plain)
            .font(.system(size: appState.sf(11.7)))
            .foregroundStyle(style.foreground)
            .focused($filterFocused)
            .padding(.horizontal, appState.sf(12))
            .padding(.vertical, appState.sf(8))
            .background(style.inputBackground, in: RoundedRectangle(cornerRadius: appState.sf(4)))
            .padding(appState.sf(4))
            .onAppear { filterFocused = true }
            .onKeyPress(.upArrow) { onFilterKey(.upArrow) }
            .onKeyPress(.downArrow) { onFilterKey(.downArrow) }
            .onKeyPress(.return) { onFilterKey(.return) }
            .onKeyPress(.tab) { onFilterKey(.tab) }
            .onKeyPress(.escape) { onFilterKey(.escape) }
    }

    // MARK: List

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: appState.sf(2)) {
                    switch content {
                    case .menu(let items) where items.isEmpty:
                        emptyState
                    case .menu(let items):
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if index == 0 || items[index - 1].section != item.section {
                                if index > 0 {
                                    Rectangle().fill(appState.claudeStyle.inputBorder).frame(height: 1)
                                        .padding(.vertical, appState.sf(4))
                                }
                                sectionHeader(item.section.title)
                            }
                            ClaudeCommandMenuRow(item: item, isActive: index == selectedIndex,
                                                 onHover: { onHover(index) }, onSelect: { onSelectItem(item) })
                                .id(item.id)
                        }
                    case .files(let entries):
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                            ClaudeFileMenuRow(entry: entry, isActive: index == selectedIndex,
                                              onHover: { onHover(index) }, onSelect: { onSelectFile(entry) })
                                .id(entry.id)
                        }
                    }
                }
                .padding(.bottom, appState.sf(8))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, appState.sf(300)))
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selectedIndex) { _, _ in
                guard let id = selectedId else { return }
                proxy.scrollTo(id)
            }
        }
    }

    @State private var listHeight: CGFloat = 0

    private var selectedId: String? {
        switch content {
        case .menu(let items):  return items.indices.contains(selectedIndex) ? items[selectedIndex].id : nil
        case .files(let items): return items.indices.contains(selectedIndex) ? items[selectedIndex].id : nil
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: appState.sf(11.7)))
            .foregroundStyle(appState.claudeStyle.foreground.opacity(0.5))
            .padding(.horizontal, appState.sf(12))
            .padding(.vertical, appState.sf(4))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private var emptyState: some View {
        Text("No matching commands")
            .font(.system(size: appState.sf(11.7)))
            .foregroundStyle(appState.claudeStyle.foreground.opacity(0.7))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, appState.sf(8))
            .padding(.top, appState.sf(8))
            .padding(.bottom, appState.sf(4))
    }
}

// MARK: - ClaudeCommandMenuRow

/// One action or command: its label (and Effort's grey level), with what
/// it controls on the right. The description is the row's tooltip.
private struct ClaudeCommandMenuRow: View {
    @Environment(AppState.self) private var appState
    let item: ClaudeMenuItem
    let isActive: Bool
    let onHover: () -> Void
    let onSelect: () -> Void

    var body: some View {
        let style = appState.claudeStyle
        HStack(spacing: appState.sf(8)) {
            HStack(spacing: appState.sf(4)) {
                Text(item.label)
                    .foregroundStyle(isActive ? style.listActiveForeground : style.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if let suffix = item.labelSuffix {
                    Text(suffix).foregroundStyle(style.secondaryForeground)
                }
            }
            .font(.system(size: appState.sf(13)))
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, appState.sf(8))
        .padding(.vertical, appState.sf(4))
        .frame(minHeight: appState.sf(27.5))
        .background(isActive ? style.listActiveBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active = phase, !isActive { onHover() }
        }
        .onTapGesture(perform: onSelect)
        .help(item.detail)
        .padding(.horizontal, appState.sf(4))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(item.detail)
    }

    @ViewBuilder
    private var trailing: some View {
        if let isOn = item.isOn {
            ClaudeSwitch(isOn: isOn)
        } else if case .action(let action) = item.kind {
            switch action {
            case .switchModel:
                Text(appState.claudeModelPillName)
                    .font(.system(size: appState.sf(11.7)))
                    .foregroundStyle(appState.claudeStyle.secondaryForeground)
                    .opacity(0.7)
                    .lineLimit(1)
            case .effort:
                ClaudeEffortSlider(level: appState.claudeEffortLevel, levels: appState.claudeEffortLevels) {
                    appState.setClaudeEffort($0)
                }
            case .openInTerminal:
                ClaudeIconView(icon: .terminal, size: appState.sf(16))
                    .foregroundStyle(appState.claudeStyle.secondaryForeground)
            default:
                EmptyView()
            }
        }
    }
}

// MARK: - ClaudeSwitch

/// The extension's 32×18 switch: the accent colour when on.
struct ClaudeSwitch: View {
    @Environment(AppState.self) private var appState
    let isOn: Bool

    var body: some View {
        let style = appState.claudeStyle
        ZStack(alignment: .leading) {
            Capsule().fill(isOn ? style.buttonBackground : style.inputBorder)
            Circle().fill(style.foreground)
                .frame(width: appState.sf(14), height: appState.sf(14))
                .offset(x: appState.sf(isOn ? 16 : 2))
        }
        .frame(width: appState.sf(32), height: appState.sf(18))
        .animation(.easeOut(duration: 0.15), value: isOn)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

// MARK: - ClaudeFileMenuRow

/// An @-mention candidate: its name, and its folder in grey.
private struct ClaudeFileMenuRow: View {
    @Environment(AppState.self) private var appState
    let entry: QuickOpenEntry
    let isActive: Bool
    let onHover: () -> Void
    let onSelect: () -> Void

    var body: some View {
        let style = appState.claudeStyle
        HStack(spacing: appState.sf(8)) {
            Text(entry.file.isDirectory ? entry.name + "/" : entry.name)
                .font(.system(size: appState.sf(13)))
                .foregroundStyle(isActive ? style.listActiveForeground : style.foreground)
                .lineLimit(1)
            Text(entry.relativePath)
                .font(.system(size: appState.sf(11.05)))
                .foregroundStyle(isActive ? style.listActiveForeground.opacity(0.8) : style.secondaryForeground)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, appState.sf(8))
        .padding(.vertical, appState.sf(4))
        .frame(minHeight: appState.sf(27.5))
        .background(isActive ? style.listActiveBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active = phase, !isActive { onHover() }
        }
        .onTapGesture(perform: onSelect)
        .padding(.horizontal, appState.sf(4))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
