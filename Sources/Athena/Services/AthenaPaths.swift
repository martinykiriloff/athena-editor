// AthenaPaths.swift
// Athena — where Athena keeps its own data. One place, so a test run can
// point all of it at a throwaway folder.
// Swift 6, strict concurrency.

import Foundation

enum AthenaPaths {
    /// `~/Library/Application Support`, unless `ATHENA_APPLICATION_SUPPORT`
    /// names another folder — `make test` sets it to a fresh temp folder so
    /// no test reads or writes the user's settings, sessions, history or
    /// bookmarks. Athena's own files go under `Athena/` inside it.
    static var applicationSupport: URL {
        if let override = ProcessInfo.processInfo.environment["ATHENA_APPLICATION_SUPPORT"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    }
}
