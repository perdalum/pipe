import Darwin
import Foundation

@MainActor
final class ShellRunner {
    private var active: ShellInvocation?

    func run(command: String, input: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard active == nil else {
            completion(.failure(ShellFailure("A command is already running.")))
            return
        }
        let invocation = ShellInvocation()
        active = invocation
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try invocation.execute(command: command, input: input) }
            }.value
            active = nil
            completion(invocation.isCancelled ? .failure(CancellationError()) : result)
        }
    }

    func cancel() {
        active?.cancel()
    }
}

private struct ShellFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// The worker owns the files and waits for exit. The UI can cancel during setup or execution.
private final class ShellInvocation: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() {
        lock.withLock {
            cancelled = true
            guard let process, process.isRunning else { return }
            let pid = process.processIdentifier
            // Foundation gives the child its own process group on macOS. Stop the filter
            // stages as well as zsh, including commands that ignore SIGTERM.
            if getpgid(pid) == pid {
                killpg(pid, SIGKILL)
            } else {
                kill(pid, SIGKILL)
            }
        }
    }

    func execute(command: String, input: String) throws -> String {
        if isCancelled { throw CancellationError() }
        let stdin = try temporaryFile()
        let stdout = try temporaryFile()
        let stderr = try temporaryFile()
        try stdin.write(contentsOf: Data(input.utf8))
        try stdin.seek(toOffset: 0)

        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-f", "-c", command]
        shell.standardInput = stdin
        shell.standardOutput = stdout
        shell.standardError = stderr
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try shell.run()
            process = shell
        }
        shell.waitUntilExit()
        lock.withLock { process = nil }
        if isCancelled { throw CancellationError() }

        guard shell.terminationReason == .exit, shell.terminationStatus == 0 else {
            try stderr.seek(toOffset: 0)
            let data = try stderr.read(upToCount: 4096) ?? Data()
            let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let status = shell.terminationReason == .exit ? "Exit status" : "Signal"
            throw ShellFailure("\(status) \(shell.terminationStatus)" + (detail.isEmpty ? "" : "\n\(detail)"))
        }
        try stdout.seek(toOffset: 0)
        let data = try stdout.readToEnd() ?? Data()
        guard let text = String(data: data, encoding: .utf8) else {
            throw ShellFailure("The command produced output that could not be read as UTF-8 text.")
        }
        return text
    }

    // Private, unlinked files avoid full-pipe deadlocks even if the command writes
    // both output streams before reading any input. The OS reclaims them on close.
    private func temporaryFile() throws -> FileHandle {
        var path = Array(FileManager.default.temporaryDirectory.appendingPathComponent("Pipe.XXXXXX").path.utf8CString)
        let fd = mkstemp(&path)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard unlink(path) == 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            close(fd)
            throw error
        }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }
}
