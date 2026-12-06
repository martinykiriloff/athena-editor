// UpdateInstallerTests.swift
// Athena — "Install and Restart": the installer waits for Athena to quit
// before replacing it, swaps safely, and open sheets are closed so the
// quit isn't refused. Runs the real script against throwaway folders.
// Swift 6, strict concurrency.

@preconcurrency import AppKit
import Testing
@testable import Athena

@MainActor
@Suite("Update installer")
struct UpdateInstallerTests {

    // MARK: - Helpers

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("athena-installer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A stand-in app bundle with a marker file and a symlink, as real
    /// bundles' frameworks have.
    private func makeApp(at url: URL, marker: String) throws {
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try marker.write(to: contents.appendingPathComponent("marker"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: contents.appendingPathComponent("link").path,
                                                   withDestinationPath: "marker")
    }

    private func marker(_ app: URL) -> String? {
        try? String(contentsOf: app.appendingPathComponent("Contents/marker"), encoding: .utf8)
    }

    /// A process standing in for the running Athena.
    private func standIn() throws -> Process {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sleep")
        proc.arguments = ["30"]
        try proc.run()
        return proc
    }

    private func waitForExit(_ proc: Process, upTo seconds: Int = 15) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(seconds))
        while proc.isRunning, clock.now < deadline {
            try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(50)))
        }
    }

    private func pause(_ ms: Int) async {
        let clock = ContinuousClock()
        try? await clock.sleep(until: clock.now.advanced(by: .milliseconds(ms)))
    }

    // MARK: - Tests

    @Test func waitsForAthenaToQuitThenSwapsTheApp() async throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Athena.app")
        let downloaded = dir.appendingPathComponent("download/Athena.app")
        try makeApp(at: installed, marker: "old")
        try makeApp(at: downloaded, marker: "new")
        let athena = try standIn()

        let installer = try UpdateService.launchInstaller(newApp: downloaded, installedApp: installed,
                                                          waitingFor: athena.processIdentifier, relaunch: false)
        // While Athena still runs, the installed app is left alone.
        await pause(600)
        #expect(installer.isRunning)
        #expect(marker(installed) == "old")

        athena.terminate()
        athena.waitUntilExit()
        await waitForExit(installer)

        #expect(!installer.isRunning)
        #expect(installer.terminationStatus == 0)
        #expect(marker(installed) == "new")
        let link = try FileManager.default.destinationOfSymbolicLink(
            atPath: installed.appendingPathComponent("Contents/link").path)
        #expect(link == "marker")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        #expect(leftovers == ["Athena.app", "download"])
    }

    @Test func aFailedCopyLeavesTheInstalledApp() async throws {
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Athena.app")
        try makeApp(at: installed, marker: "old")
        let athena = try standIn()
        athena.terminate()
        athena.waitUntilExit()

        let installer = try UpdateService.launchInstaller(
            newApp: dir.appendingPathComponent("missing/Athena.app"), installedApp: installed,
            waitingFor: athena.processIdentifier, relaunch: false)
        await waitForExit(installer)

        #expect(installer.terminationStatus == 1)
        #expect(marker(installed) == "old")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["Athena.app"])
    }

    @Test func stoppingTheInstallerChangesNothing() async throws {
        // What happens when quitting is refused: the installer is stopped
        // while it still waits.
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let installed = dir.appendingPathComponent("Athena.app")
        let downloaded = dir.appendingPathComponent("download/Athena.app")
        try makeApp(at: installed, marker: "old")
        try makeApp(at: downloaded, marker: "new")
        let athena = try standIn()
        defer { athena.terminate() }

        let installer = try UpdateService.launchInstaller(newApp: downloaded, installedApp: installed,
                                                          waitingFor: athena.processIdentifier, relaunch: false)
        await pause(300)
        installer.terminate()
        await waitForExit(installer)
        athena.terminate()
        athena.waitUntilExit()
        await pause(400)

        #expect(marker(installed) == "old")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["Athena.app", "download"])
    }

    @Test func onlyAnAppBundleIsReplaced() async throws {
        #expect(UpdateService.canReplace(URL(fileURLWithPath: "/Applications/Athena.app")))
        #expect(!UpdateService.canReplace(URL(fileURLWithPath: "/Applications")))
        #expect(!UpdateService.canReplace(URL(fileURLWithPath: "/Users/someone/.build/debug/Athena")))

        // The script checks too.
        let dir = try scratch()
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("Folder")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let installer = try UpdateService.launchInstaller(newApp: dir, installedApp: target,
                                                          waitingFor: 999_999, relaunch: false)
        await waitForExit(installer)
        #expect(installer.terminationStatus == 2)
        #expect(FileManager.default.fileExists(atPath: target.path))
    }

    /// AppKit won't quit with a sheet open, and the update prompt is one.
    @Test func openSheetsAreClosedBeforeQuitting() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        defer { window.close() }
        window.beginSheet(sheet, completionHandler: nil)
        #expect(window.attachedSheet === sheet)

        await UpdateService.closeSheetsForQuit(in: { [window] }, waitingUpTo: .milliseconds(100))
        #expect(window.attachedSheet == nil)
    }
}
