// AppState+ClaudeOnboarding.swift
// Athena — "Learn Claude Code": which milestones are done, and whether the
// checklist shows.
// Swift 6, strict concurrency.

import Foundation

extension AppState {

    /// Shown in an empty conversation until finished, unless turned off.
    var claudeOnboardingVisible: Bool { !claudeHideOnboarding && !claudeOnboardingDismissed }

    func completeClaudeMilestones(_ ids: [String]) {
        guard claudeOnboardingVisible else { return }
        let new = Set(ids).subtracting(claudeOnboardingCompleted)
        guard !new.isEmpty else { return }
        claudeOnboardingCompleted.formUnion(new)
        persistSetting(claudeOnboardingCompleted.sorted(), for: "claudeOnboardingCompleted")
    }

    /// The checkbox: done by hand, or undone.
    func toggleClaudeMilestone(_ id: String) {
        if claudeOnboardingCompleted.contains(id) {
            claudeOnboardingCompleted.remove(id)
        } else {
            claudeOnboardingCompleted.insert(id)
        }
        persistSetting(claudeOnboardingCompleted.sorted(), for: "claudeOnboardingCompleted")
    }

    /// "Finish onboarding": gone for good.
    func finishClaudeOnboarding() {
        claudeOnboardingDismissed = true
        persistSetting(true, for: "claudeOnboardingDismissed")
    }
}
