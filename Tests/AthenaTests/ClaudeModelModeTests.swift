// ClaudeModelModeTests.swift
// Athena — the CLI's model list, effort, fast mode and which permission
// modes are offered.
// Swift 6, strict concurrency.

import Testing
import Foundation
@testable import Athena

@Suite("Claude models and modes")
@MainActor
struct ClaudeModelModeTests {

    /// Two of claude 2.1.336's `initialize` → `models` entries.
    private let initialize: JSONValue = try! JSONDecoder().decode(JSONValue.self, from: Data(#"""
    {"models":[
      {"value":"default","resolvedModel":"claude-opus-5-5","displayName":"Default (recommended)","description":"Opus 5.5 · Best for everyday, complex tasks","supportsEffort":true,"supportedEffortLevels":["low","medium","high","xhigh","max"],"supportsFastMode":true,"supportsAutoMode":true},
      {"value":"claude-haiku-4-5-20251001","displayName":"Haiku 4.5","description":"Fast"}
    ]}
    """#.utf8))

    @Test func readsTheCLIsModels() {
        let models = ClaudeModelOption.list(fromInitialize: initialize)
        #expect(models.map(\.id) == ["auto", "claude-haiku-4-5-20251001"])
        #expect(models[0].alias == nil, "the CLI's default stays the CLI's choice")
        #expect(models[0].name == "Default (recommended)")
        #expect(models[0].detail == "Opus 5.5 · Best for everyday, complex tasks")
        #expect(models[0].effortLevels == ["low", "medium", "high", "xhigh", "max"])
        #expect(models[1].effortLevels == nil)
        #expect(models[1].supportsFastMode == false)
    }

    /// The extension's rule for which modes are offered.
    @Test func offeredModes() {
        #expect(ClaudePermissionMode.available(current: .normal, autoAvailable: false, bypassAllowed: false)
                == [.normal, .acceptEdits, .plan])
        #expect(ClaudePermissionMode.available(current: .dontAsk, autoAvailable: true, bypassAllowed: true)
                == [.dontAsk, .normal, .acceptEdits, .plan, .auto, .bypassPermissions])
        #expect(ClaudePermissionMode.available(current: .auto, autoAvailable: nil, bypassAllowed: false).contains(.auto),
                "unknown availability keeps Auto while it's the current mode")
        #expect(ClaudePermissionMode(cliValue: "dontAsk") == .dontAsk)
        #expect(ClaudePermissionMode.dontAsk.detail == "Claude will deny actions that need approval instead of asking")
    }

    private func makeState() -> AppState {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.claudeModels = ClaudeModelOption.list(fromInitialize: initialize)
        state.claudeModel = state.claudeModels[0]
        return state
    }

    /// Effort follows the model: its levels, cycled from the menu.
    @Test func effortCyclesThroughTheModelsLevels() {
        let state = makeState()
        state.claudeEffortLevel = "xhigh"
        state.cycleClaudeEffort()
        #expect(state.claudeEffortLevel == "max")
        state.cycleClaudeEffort()
        #expect(state.claudeEffortLevel == "low")
        let effort = state.claudeCommandMenuItems.first { $0.kind == .action(.effort) }
        #expect(effort?.label == "Effort")
        #expect(effort?.labelSuffix == "(Low)")
    }

    @Test func effortAndFastModeOnlyWhereSupported() {
        let state = makeState()
        #expect(state.claudeCommandMenuItems.contains { $0.kind == .action(.fastMode) })
        state.claudeModel = state.claudeModels[1]
        #expect(!state.claudeCommandMenuItems.contains { $0.kind == .action(.fastMode) })
        #expect(!state.claudeCommandMenuItems.contains { $0.kind == .action(.effort) })
    }

    @Test func effortNames() {
        #expect(["low", "medium", "high", "xhigh", "max", nil].map(ClaudeCommandMenu.effortName)
                == ["Low", "Medium", "High", "Extra high", "Max", "Auto"])
    }

    /// `initialize` fills in the models and output styles.
    @Test func initializeFillsModelsAndStyles() throws {
        let state = AppState()
        state.claudeEventTask = Task {}
        let payload = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"output_style":"Concise","available_output_styles":["default","Concise","Learning"],"models":[{"value":"opus","displayName":"Opus 5.5"}]}"#.utf8))
        state.apply(.controlResponse(requestId: "initialize", payload: payload))
        #expect(state.claudeOutputStyles == ["default", "Concise", "Learning"])
        #expect(state.claudeOutputStyle == "Concise")
        #expect(state.claudeModels.map(\.id) == ["opus"])
        #expect(state.performClaudeMenuAction(.outputStyles))
        #expect(state.claudeOutputStylePickerOpen)
    }
}
