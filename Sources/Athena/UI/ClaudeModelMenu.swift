// ClaudeModelMenu.swift
// Athena — the model picker the composer's pill opens, as the extension
// draws it: "Select a model", each model with its description, a check on
// the current one, then Effort.
// Swift 6, strict concurrency.

import SwiftUI

struct ClaudeModelMenu: View {
    @Environment(AppState.self) private var appState
    let close: () -> Void

    /// The highlighted row: the current model to start with, then wherever
    /// the pointer or the arrow keys go.
    @State private var active: String?
    @State private var effortActive = false
    @FocusState private var focused: Bool

    /// The CLI's models, those described as aliases last, as the extension
    /// orders them.
    private var models: [ClaudeModelOption] {
        let isAlias: (ClaudeModelOption) -> Bool = {
            "\($0.name) \($0.detail)".range(of: #"\balias(?:es)?\b"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        return appState.claudeModels.filter { !isAlias($0) } + appState.claudeModels.filter(isAlias)
    }
    @State private var listHeight: CGFloat = 0

    var body: some View {
        let style = appState.claudeStyle
        let shape = RoundedRectangle(cornerRadius: appState.sf(8))
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
            VStack(alignment: .leading, spacing: appState.sf(2)) {
                if models.isEmpty {
                    Text("Loading models…")
                        .font(.system(size: appState.sf(11.7)))
                        .foregroundStyle(style.foreground.opacity(0.7))
                        .frame(maxWidth: .infinity)
                        .padding(.top, appState.sf(8))
                } else {
                    Text("Select a model")
                        .font(.system(size: appState.sf(11.7)))
                        .foregroundStyle(style.foreground.opacity(0.5))
                        .padding(.horizontal, appState.sf(12))
                        .padding(.vertical, appState.sf(4))
                    ForEach(models) { model in row(model).id(model.id) }
                }
            }
            .padding(.bottom, appState.sf(8))
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            // The extension's list stops at 300pt and scrolls.
            .frame(height: min(listHeight, appState.sf(300)))
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: active) { _, id in if let id { proxy.scrollTo(id) } }
            .onAppear { proxy.scrollTo(appState.claudeModel.id) }
            }
            let levels = appState.claudeEffortLevels
            if !levels.isEmpty {
                effortRow(levels)
                    .padding(.bottom, appState.sf(4))
            }
        }
        .background(style.menuBackground, in: shape)
        .overlay(shape.strokeBorder(style.inputBorder, lineWidth: 1))
        .clipShape(shape)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            active = appState.claudeModel.id
            focused = true
        }
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.return) {
            if effortActive { cycleEffort(); return .handled }
            guard let model = models.first(where: { $0.id == active }) else { close(); return .handled }
            pick(model)
            return .handled
        }
        .onKeyPress(.escape) { close(); return .handled }
    }

    private func row(_ model: ClaudeModelOption) -> some View {
        let style = appState.claudeStyle
        let isActive = !effortActive && active == model.id
        let isCurrent = model.id == appState.claudeModel.id
        let ink = isActive ? style.listActiveForeground : style.foreground
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.name)
                    .font(.system(size: appState.sf(13)))
                    .foregroundStyle(ink)
                Text(model.detail)
                    .font(.system(size: appState.sf(11.05)))
                    .foregroundStyle(ink.opacity(0.5))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Color.clear
                .frame(width: appState.sf(24), height: appState.sf(16))
                .overlay(alignment: .leading) {
                    if isCurrent {
                        ClaudeIconView(icon: .check, size: appState.sf(16)).foregroundStyle(ink)
                    }
                }
        }
        .padding(.horizontal, appState.sf(8))
        .padding(.vertical, appState.sf(4))
        .background(isActive ? style.listActiveBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active = phase { active = model.id; effortActive = false }
        }
        .onTapGesture { pick(model) }
        .padding(.horizontal, appState.sf(4))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    private func effortRow(_ levels: [String]) -> some View {
        let style = appState.claudeStyle
        return HStack(spacing: appState.sf(8)) {
            HStack(spacing: appState.sf(4)) {
                Text("Effort").foregroundStyle(effortActive ? style.listActiveForeground : style.foreground)
                Text("(\(ClaudeCommandMenu.effortName(appState.claudeEffortLevel)))")
                    .foregroundStyle(style.secondaryForeground)
            }
            .font(.system(size: appState.sf(13)))
            .frame(maxWidth: .infinity, alignment: .leading)
            ClaudeEffortSlider(level: appState.claudeEffortLevel, levels: levels) { appState.setClaudeEffort($0) }
        }
        .padding(.horizontal, appState.sf(8))
        .padding(.vertical, appState.sf(4))
        .background(effortActive ? style.listActiveBackground : .clear, in: RoundedRectangle(cornerRadius: appState.sf(4)))
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active = phase { effortActive = true }
        }
        .onTapGesture(perform: cycleEffort)
        .help("Set how hard the model tries")
        .padding(.horizontal, appState.sf(4))
    }

    private func pick(_ model: ClaudeModelOption) {
        close()
        appState.setClaudeModel(model)
    }

    private func cycleEffort() {
        appState.cycleClaudeEffort()
    }

    /// ↑ ↓ through the models, then onto Effort, wrapping round.
    private func move(_ delta: Int) -> KeyPress.Result {
        var stops: [String?] = models.map(\.id)
        if !appState.claudeEffortLevels.isEmpty { stops.append(nil) }
        guard !stops.isEmpty else { return .handled }
        let current = effortActive ? stops.count - 1 : (stops.firstIndex { $0 == active } ?? -1)
        let next = (current + delta + stops.count) % stops.count
        if let id = stops[next] {
            active = id
            effortActive = false
        } else {
            effortActive = true
        }
        return .handled
    }
}
