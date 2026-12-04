// ProcessCapture.swift
// Athena — runs a subprocess to completion, capturing output; cancellable via a handle.
// Swift 6, strict concurrency.

import Foundation

// MARK: - ProcessHandle

/// Lets an actor terminate a process that `ProcessCapture.run` owns.
final class ProcessHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    fileprivate func attach(_ p: Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if cancelled { return false }
        process = p
        return true
    }

    func terminate() {
        lock.lock()
        cancelled = true
        let p = process
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }
}

// MARK: - ProcessCapture

struct ProcessResult: Sendable {
    var stdout: String
    var stderr: String
    var status: Int32
}

enum ProcessCapture {

    /// Runs `executable` and waits. Both pipes are drained on GCD threads
    /// (never `FileHandle.bytes`, which stalls on a full pipe) and the exit
    /// status comes from a termination handler installed before `run()` —
    /// `waitUntilExit()` on a GCD thread was seen never returning after the
    /// child had exited. `GIT_CONFIG_*` is stripped, as the Makefile does,
    /// because the shell hook injects them. With `mergeStderr` the two
    /// streams share one pipe, in arrival order.
    static func run(
        executable: URL,
        arguments: [String],
        cwd: URL,
        environment: [String: String] = [:],
        mergeStderr: Bool = false,
        handle: ProcessHandle? = nil
    ) async throws -> ProcessResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        for key in env.keys where key.hasPrefix("GIT_CONFIG_") { env[key] = nil }
        for (k, v) in environment { env[k] = v }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = mergeStderr ? outPipe : Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        if let handle, !handle.attach(process) { throw CancellationError() }
        // Before run(): a handler set after a fast exit never fires.
        let termination = AsyncStream<Int32> { continuation in
            process.terminationHandler = { finished in
                continuation.yield(finished.terminationStatus)
                continuation.finish()
            }
        }
        try process.run()

        async let outData = drain(outPipe)
        async let errData = mergeStderr ? Data() : drain(errPipe)
        let status = await exitStatus(termination)
        return ProcessResult(
            stdout: String(decoding: await outData, as: UTF8.self),
            stderr: String(decoding: await errData, as: UTF8.self),
            status: status)
    }

    /// The exit status, even for a cancelled caller: iterating the stream
    /// directly would stop at cancellation and report -1 for a child that
    /// is still running or succeeded.
    static func exitStatus(_ termination: AsyncStream<Int32>) async -> Int32 {
        await Task {
            var status: Int32 = -1
            for await code in termination { status = code }
            return status
        }.value
    }

    /// Everything the pipe carries until the writer closes it, read on a
    /// GCD thread so no cooperative thread blocks.
    private static func drain(_ pipe: Pipe) async -> Data {
        let handle = pipe.fileHandleForReading
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: handle.readDataToEndOfFile())
            }
        }
    }

    /// Runs `command` through the user's login shell, so `npm`/`node` from
    /// nvm/Homebrew resolve as they do in the terminal.
    static func runLoginShell(
        _ command: String, cwd: URL, handle: ProcessHandle? = nil
    ) async throws -> ProcessResult {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        return try await run(executable: URL(fileURLWithPath: shell), arguments: ["-l", "-c", command],
                             cwd: cwd, handle: handle)
    }
}
