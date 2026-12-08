import Darwin
import Foundation

private struct CommandOutput {
    let file: FileHandle
    let preserveTrailingNewline: Bool

    func formatted(_ text: String) -> String {
        // Swift treats CRLF as a single Character.
        guard !preserveTrailingNewline, let last = text.last, last == "\n" || last == "\r\n" else { return text }
        return String(text.dropLast())
    }
}

struct OutputPreview: Sendable {
    let text: String
    let truncated: Bool

    // A command may produce one very long line. Bound both the read and the UI text.
    static let byteLimit = 16 * 1024

    fileprivate static func read(from output: CommandOutput) throws -> OutputPreview {
        let file = output.file
        let size = try file.seekToEnd()
        try file.seek(toOffset: 0)
        let limit = Int(min(size, UInt64(byteLimit)))
        var bytes = Data()
        var lines = 0
        while bytes.count < limit && lines < 10 {
            let count = min(1024, limit - bytes.count)
            guard let chunk = try file.read(upToCount: count), !chunk.isEmpty else { break }
            var end = chunk.endIndex
            // LF ends both LF and CRLF lines. Keep their original terminators.
            for index in chunk.indices where chunk[index] == 0x0a {
                lines += 1
                if lines == 10 {
                    end = chunk.index(after: index)
                    break
                }
            }
            bytes.append(contentsOf: chunk[..<end])
        }
        let truncated = UInt64(bytes.count) < size
        if let text = String(data: bytes, encoding: .utf8) {
            return OutputPreview(text: output.formatted(text), truncated: truncated)
        }

        // If the byte cap bisects a UTF-8 scalar, finish validating just that scalar
        // and omit it. Malformed bytes within the preview still produce an error.
        if truncated && bytes.count == byteLimit {
            for _ in 0..<3 {
                guard let next = try file.read(upToCount: 1), !next.isEmpty else { break }
                bytes.append(next)
                if let complete = String(data: bytes, encoding: .utf8) {
                    return OutputPreview(text: output.formatted(String(complete.unicodeScalars.dropLast())), truncated: true)
                }
            }
        }
        throw ShellFailure.invalidUTF8
    }
}

@MainActor
final class ShellRunner {
    let configurationURL: URL
    private var active: ShellInvocation?

    init(configurationURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".piperc")) {
        self.configurationURL = configurationURL
    }

    func run(command: String, input: String, completion: @escaping (Result<String, Error>) -> Void) {
        execute(command: command, input: input, read: { output in
            let data = try output.file.readToEnd() ?? Data()
            guard let text = String(data: data, encoding: .utf8) else { throw ShellFailure.invalidUTF8 }
            return output.formatted(text)
        }, completion: completion)
    }

    func preview(command: String, input: String, completion: @escaping (Result<OutputPreview, Error>) -> Void) {
        execute(command: command, input: input, read: { try OutputPreview.read(from: $0) }, completion: completion)
    }

    private func execute<Output: Sendable>(
        command: String, input: String,
        read: @escaping @Sendable (CommandOutput) throws -> Output,
        completion: @escaping (Result<Output, Error>) -> Void
    ) {
        guard active == nil else {
            completion(.failure(ShellFailure("A command is already running.")))
            return
        }
        let invocation = ShellInvocation(configurationURL: configurationURL)
        active = invocation
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try read(invocation.execute(command: command, input: input)) }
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
    static let invalidUTF8 = ShellFailure("The command produced output that could not be read as UTF-8 text.")
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

// The worker owns the files and waits for exit. The UI can cancel during setup or execution.
private final class ShellInvocation: @unchecked Sendable {
    private let configurationURL: URL
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    var isCancelled: Bool { lock.withLock { cancelled } }

    init(configurationURL: URL) {
        self.configurationURL = configurationURL
    }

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

    func execute(command: String, input: String) throws -> CommandOutput {
        if isCancelled { throw CancellationError() }
        let stdin = try temporaryFile()
        let stdout = try temporaryFile()
        let stderr = try temporaryFile()
        // The same zsh that sources .piperc reports its setting separately from
        // stdin, stdout and stderr. The submitted command runs only once.
        let setting = try namedTemporaryFile()
        defer { unlink(setting.path) }
        try stdin.write(contentsOf: Data(input.utf8))
        try stdin.seek(toOffset: 0)

        let shell = Process()
        shell.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // A second parse after sourcing makes aliases available on the very first
        // command. Keep the selection on stdin and leave zsh's $0 and $@ alone.
        let rc = shellLiteral(configurationURL.path)
        let script = """
        PIPE_PRESERVE_TRAILING_NEWLINE=0
        if [[ -e \(rc) || -L \(rc) ]]; then
            if [[ ! -f \(rc) ]]; then
                builtin print -ru2 -- 'Expected a regular Pipe configuration file:' \(rc)
                exit 1
            fi
            builtin source \(rc) </dev/null >/dev/null || {
                pipe_config_status=$?
                builtin print -ru2 -- 'Could not load Pipe configuration:' \(rc)
                exit "$pipe_config_status"
            }
        fi
        if [[ ${PIPE_PRESERVE_TRAILING_NEWLINE:-0} == 1 ]]; then
            builtin print -rn -- 1 >| \(shellLiteral(setting.path)) || exit 1
        fi
        builtin eval \(shellLiteral(command))
        """
        shell.arguments = ["-f", "-c", script]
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
        let preserve = try setting.file.seekToEnd() == 1
        return CommandOutput(file: stdout, preserveTrailingNewline: preserve)
    }

    // POSIX single quotes keep the value literal until zsh is ready to evaluate it.
    private func shellLiteral(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // Private, unlinked files avoid full-pipe deadlocks even if the command writes
    // both output streams before reading any input. The OS reclaims them on close.
    private func temporaryFile() throws -> FileHandle {
        let temporary = try namedTemporaryFile()
        guard unlink(temporary.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return temporary.file
    }

    private func namedTemporaryFile() throws -> (file: FileHandle, path: String) {
        var path = Array(FileManager.default.temporaryDirectory.appendingPathComponent("Pipe.XXXXXX").path.utf8CString)
        let fd = mkstemp(&path)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let filename = FileManager.default.string(withFileSystemRepresentation: path, length: path.count - 1)
        return (FileHandle(fileDescriptor: fd, closeOnDealloc: true), filename)
    }
}
