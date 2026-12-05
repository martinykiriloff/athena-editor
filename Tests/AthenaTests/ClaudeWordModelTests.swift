// ClaudeWordModelTests.swift
// Athena — the composer's word suggestions: completing a word, predicting
// the next one, and what the model learns from.
// Swift 6, strict concurrency.

import Foundation
import Testing
@testable import Athena

@Suite("Claude word suggestions")
struct ClaudeWordModelTests {

    private func model(_ prompts: [String], replies: [String] = [], names: [String] = []) -> ClaudeWordModel {
        ClaudeWordModel(
            sources: prompts.map { .init(text: $0, weight: 3) } + replies.map { .init(text: $0, weight: 1) },
            names: names)
    }

    // MARK: - Reading the draft

    @Test func draftStates() {
        #expect(ClaudeWordModel.state(of: "") == nil)
        #expect(ClaudeWordModel.state(of: "fix the bu") == .typing(prefix: "bu", context: ["fix", "the"]))
        #expect(ClaudeWordModel.state(of: "fix the ") == .between(context: ["fix", "the"]))
        #expect(ClaudeWordModel.state(of: "fix the  ") == .between(context: ["fix", "the"]))
        // A full stop, comma or new line ends the phrase.
        #expect(ClaudeWordModel.state(of: "done. ") == nil)
        #expect(ClaudeWordModel.state(of: "done.") == nil)
        #expect(ClaudeWordModel.state(of: "a, ") == nil)
        #expect(ClaudeWordModel.state(of: "line\n") == nil)
        #expect(ClaudeWordModel.state(of: "done. ne") == .typing(prefix: "ne", context: []))
    }

    @Test func phrasesKeepFileNamesAndContractionsWhole() {
        #expect(ClaudeWordModel.phrases(in: "open ClaudePanel.swift and don't stop. Then go")
            == [["open", "ClaudePanel.swift", "and", "don't", "stop"], ["Then", "go"]])
        #expect(ClaudeWordModel.phrases(in: "see src/app/page.tsx, then")
            == [["see", "src/app/page.tsx"], ["then"]])
    }

    // MARK: - Next word

    @Test func predictsTheNextWordFromTheUsersPrompts() {
        let m = model(["please run the tests", "run the tests again", "run the build"])
        #expect(m.suggestions(for: "now run the ").map(\.word) == ["tests", "build"])
        #expect(m.suggestions(for: "run the ").first?.applied(to: "run the ") == "run the tests ")
    }

    @Test func theWordsBeforeThatOutrankThePairAlone() {
        // "the" alone points at "build" more often, but "run the" at "tests".
        let m = model(["run the tests", "check the build", "fix the build", "see the build"])
        #expect(m.suggestions(for: "run the ").first?.word == "tests")
        #expect(m.suggestions(for: "check the ").first?.word == "build")
    }

    @Test func onePairInClaudesRepliesIsNotEnough() {
        let m = model([], replies: ["update the changelog"])
        #expect(m.suggestions(for: "update the ").isEmpty)
        let twice = model([], replies: ["update the changelog", "update the changelog"])
        #expect(twice.suggestions(for: "update the ").map(\.word) == ["changelog"])
    }

    @Test func nothingIsGuessedForAnUnknownWord() {
        let m = model(["run the tests"])
        #expect(m.suggestions(for: "zebra ").isEmpty)
        #expect(m.suggestions(for: "tests. ").isEmpty)
    }

    @Test func noPairSpansAFullStop() {
        let m = model(["it works. tests pass", "it works. tests pass"])
        #expect(m.suggestions(for: "works ").isEmpty)
    }

    // MARK: - Finishing a word

    @Test func finishesTheWordBeingTyped() {
        let m = model(["refactor the reducer", "refactor it", "the reducer is slow"])
        let found = m.suggestions(for: "please ref")
        #expect(found.first?.word == "refactor")
        #expect(found.first?.applied(to: "please ref") == "please refactor ")
    }

    @Test func oneLetterIsTooLittleToComplete() {
        let m = model(["refactor the reducer"])
        #expect(m.suggestions(for: "r").isEmpty)
        #expect(!m.suggestions(for: "re").isEmpty)
    }

    @Test func theWordBeforeDecidesBetweenCompletions() {
        // "reducer" is commoner overall; after "run the", "release" wins.
        let m = model(["the reducer", "the reducer", "the reducer", "run the release"])
        #expect(m.suggestions(for: "check the re").first?.word == "reducer")
        #expect(m.suggestions(for: "run the re").first?.word == "release")
    }

    @Test func keepsWhatWasTypedAsTyped() {
        let m = model(["update the reducer"])
        let found = m.suggestions(for: "Upd")
        #expect(found.first?.word == "Update")
        #expect(found.first?.applied(to: "Upd") == "Update ")
        // A name is written as it is spelt, whatever was typed.
        let names = model([], names: ["ClaudePanel.swift", "useState"])
        #expect(names.suggestions(for: "open claudep").first?.applied(to: "open claudep") == "open ClaudePanel.swift ")
        #expect(names.suggestions(for: "call Uses").first?.word == "useState")
    }

    @Test func aWordIsNotSuggestedForItself() {
        let m = model(["the test", "the tests"])
        #expect(m.suggestions(for: "the test").map(\.word) == ["tests"])
    }

    @Test func atMostTheLimit() {
        let m = model(["alpha alpine alps alright already"])
        #expect(m.suggestions(for: "al", limit: 3).count == 3)
        #expect(m.suggestions(for: "al", limit: 0).isEmpty)
    }

    @Test func completingKeepsOnlyRealExtensions() {
        #expect(ClaudeWordModel.completing("te", with: "tests") == ClaudeWordSuggestion(word: "tests", typedLength: 2))
        #expect(ClaudeWordModel.completing("Te", with: "tests")?.word == "Tests")
        #expect(ClaudeWordModel.completing("te", with: "te") == nil)
        #expect(ClaudeWordModel.completing("te", with: "abc") == nil)
    }

    @Test func theSameModelWhateverTheOrder() {
        let a = model(["Run the tests", "run the tests", "RUN it"])
        let b = model(["RUN it", "run the tests", "Run the tests"])
        #expect(a == b)
    }

    // MARK: - Saved prompts

    @Test func promptHistoryIsCappedAndSaved() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("athena-prompts-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("prompts.json")

        let service = ClaudePromptHistoryService(file: file)
        for index in 0..<(ClaudePromptHistoryService.maximumPrompts + 5) {
            await service.record("prompt \(index)")
        }
        let long = String(repeating: "x", count: ClaudePromptHistoryService.maximumPromptLength + 10)
        let saved = await service.record(long)
        #expect(saved.count == ClaudePromptHistoryService.maximumPrompts)
        #expect(saved.first == "prompt 6")
        #expect(saved.last?.count == ClaudePromptHistoryService.maximumPromptLength)

        // A fresh service reads what was saved.
        let reread = await ClaudePromptHistoryService(file: file).all()
        #expect(reread == saved)

        await service.clear()
        #expect(await service.all().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: - In the app

    @MainActor @Test func appSuggestsFromTheConversationAndCanBeTurnedOff() async throws {
        let state = AppState()
        state.claudeEventTask = Task {}
        state.claudePromptHistory = []
        state.claudeTimeline = [
            .init(id: "u1", kind: .user(text: "deploy the staging server", attachments: [], contexts: [])),
            .init(id: "u2", kind: .user(text: "now deploy the staging branch", attachments: [], contexts: [])),
        ]
        state.refreshClaudeWordModel()
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(5)
        while state.claudeWordModel.isEmpty, clock.now < deadline {
            try await clock.sleep(until: clock.now + .milliseconds(20))
        }
        #expect(state.claudeWordSuggestions(for: "deploy the ").map(\.word) == ["staging"])
        #expect(state.claudeWordSuggestions(for: "deploy the staging ").map(\.word).sorted() == ["branch", "server"])

        state.claudeWordSuggestionsEnabled = false
        #expect(state.claudeWordSuggestions(for: "deploy the ").isEmpty)
        state.claudeEventTask?.cancel()
    }
}
