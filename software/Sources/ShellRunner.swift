import Darwin
import Foundation

@MainActor
final class ShellRunner {
    let configurationURL: URL
    private let documentURL: URL?
    private var active: ShellInvocation?

    init(configurationURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".piperc"),
         documentURL: URL? = nil) {
        self.documentURL = documentURL
        self.configurationURL = configurationURL
    }

    func run(command: String, input: String, completion: @escaping (Result<String, Error>) -> Void) {
        guard active == nil else {
            completion(.failure(ShellFailure("A command is already running.")))
            return
        }
        let invocation = ShellInvocation(configurationURL: configurationURL)
        let documentURL = self.documentURL
        active = invocation
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try invocation.execute(command: command, input: input, documentURL: documentURL) }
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

    func execute(command: String, input: String, documentURL: URL?) throws -> String {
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
        shell.currentDirectoryURL = workingDirectory(for: documentURL)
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
        let data = try stdout.readToEnd() ?? Data()
        guard let text = String(data: data, encoding: .utf8) else { throw ShellFailure.invalidUTF8 }
        // Swift treats CRLF as a single Character.
        if !preserve, let last = text.last, last == "\n" || last == "\r\n" { return String(text.dropLast()) }
        return text
    }

    // Validate on the worker for each run: a file or volume can disappear while the prompt is open.
    private func workingDirectory(for document: URL?) -> URL {
        let files = FileManager.default
        guard let document, document.isFileURL,
              (document.host ?? "").isEmpty || document.host?.lowercased() == "localhost",
              document.path.hasPrefix("/"), !document.path.utf8.contains(0) else { return files.homeDirectoryForCurrentUser }
        var isDirectory: ObjCBool = false
        let parent = document.deletingLastPathComponent()
        guard files.fileExists(atPath: document.path, isDirectory: &isDirectory),
              !isDirectory.boolValue, files.isExecutableFile(atPath: parent.path) else { return files.homeDirectoryForCurrentUser }
        return parent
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
