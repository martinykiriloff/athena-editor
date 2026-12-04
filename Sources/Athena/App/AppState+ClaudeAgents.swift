// AppState+ClaudeAgents.swift
// Athena — side questions, running a call in the background, and the agent
// map's stop and output, as the extension does them.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    // MARK: Side questions

    /// Asks without interrupting the conversation (`side_question`); the
    /// side thread so far goes with it.
    func askClaudeSideQuestion(_ question: String) {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let history = claudeSideThread.compactMap { exchange in exchange.answer.map { (exchange.question, $0) } }
        let exchange = ClaudeSideExchange(question: text)
        claudeSideThread.append(exchange)
        claudeSideQuestionOpen = true
        let conversation = claudeTarget
        if claudeEventTask == nil { startClaudeSession(resuming: claudeResumableSessionId) }
        let service = claudeAgentService
        Task {
            var answer: String?
            var failure: String?
            do {
                answer = try await service.sideQuestion(text, history: history.map { (question: $0.0, response: $0.1) })
                if answer?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                    answer = nil
                    failure = "No answer came back."
                }
            } catch {
                failure = Self.claudeRequestFailureText(error)
            }
            guard let index = conversation.claudeSideThread.firstIndex(where: { $0.id == exchange.id }) else { return }
            conversation.claudeSideThread[index].answer = answer
            conversation.claudeSideThread[index].error = failure
        }
    }

    // MARK: Background

    /// "Run in background" for a running Bash call or agent.
    func runClaudeCallInBackground(_ toolUseId: String) {
        let service = claudeAgentService
        let conversation = claudeTarget
        Task { [weak self] in
            do {
                if try await !service.runInBackground(toolUseId: toolUseId) {
                    self?.appendClaudeNotice(
                        "Could not move this to the background. It may have just finished or already be running in the background.",
                        level: .info, in: conversation)
                }
            } catch {
                let disabled = "\(error)".contains("disabled") || "\(error)".contains("turned off")
                self?.appendClaudeNotice(
                    disabled ? "Moving to the background is turned off for this session."
                             : "Could not move this to the background. Try again.",
                    level: .info, in: conversation)
            }
        }
    }

    // MARK: Agent map

    func stopClaudeTask(_ taskId: String) {
        let service = claudeAgentService
        let conversation = claudeTarget
        Task { [weak self] in
            do { try await service.stopTask(taskId) } catch {
                self?.appendClaudeNotice("The agent could not be stopped. It may have finished already.",
                                         level: .info, in: conversation)
            }
        }
    }

    func claudeTaskOutput(_ taskId: String) async -> String {
        do {
            let result = try await claudeAgentService.taskOutput(taskId)
            if result.output.isEmpty { return "No output." }
            return result.truncated ? "Showing the end of the output.\n\n" + result.output : result.output
        } catch {
            return "Output is not available."
        }
    }
}
