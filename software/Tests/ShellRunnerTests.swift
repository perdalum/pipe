import Foundation

@main
struct ShellRunnerTests {
    @MainActor
    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Pipe tests' " + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let config = directory.appendingPathComponent(".piperc")
        let runner = ShellRunner(configurationURL: config)
        // This is a standalone test process. A mistakenly interactive/login shell or one
        // that reads the user's .zshenv will hit one of these synthetic startup files.
        for name in [".zshenv", ".zprofile", ".zshrc", ".zlogin"] {
            try "exit 93".write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        precondition(setenv("ZDOTDIR", directory.path, 1) == 0)
        func output(_ command: String, _ input: String = "", using source: ShellRunner? = nil) async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                (source ?? runner).run(command: command, input: input) { continuation.resume(with: $0) }
            }
        }
        func expect(_ actual: String, _ expected: String) {
            precondition(actual == expected, "Expected \(expected.debugDescription), received \(actual.debugDescription)")
        }

        precondition(FileManager.default.changeCurrentDirectoryPath(directory.path))
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        expect(try await output("pwd -P"), home)
        let folder = directory.appendingPathComponent("folder #1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let document = folder.appendingPathComponent("source %20.md")
        try Data("sibling".utf8).write(to: document)
        // Editors expose the window document as a URL, a URL string, or a literal POSIX path.
        for value: Any in [document as NSURL, document.absoluteString, document.path] {
            let fromWindow = SelectedCommandText.localFileURL(value)
            precondition(fromWindow?.path == document.path)
            let runner = ShellRunner(configurationURL: config, documentURL: fromWindow)
            expect(try await output("cat 'source %20.md'", using: runner), "sibling")
        }
        for value in ["untitled.md", "https://example.invalid/page", "file://unavailable.invalid/etc/hosts"] {
            precondition(SelectedCommandText.localFileURL(value) == nil)
        }
        let fromDocument = ShellRunner(configurationURL: config, documentURL: document)
        expect(try await output("cat 'source %20.md'", using: fromDocument), "sibling")
        for unavailable in [URL(string: "https://example.invalid/page")!,
                            URL(string: "file://unavailable.invalid/etc/hosts")!, folder] {
            expect(try await output("pwd -P", using: ShellRunner(configurationURL: config, documentURL: unavailable)), home)
        }
        try #"builtin cd -- "${0:h}""#.write(to: config, atomically: true, encoding: .utf8)
        expect(try await output("[[ -f .piperc && -f .zlogin ]] && print config-directory"), "config-directory")
        expect(try await output("[[ -f .piperc ]] && print config-override", using: fromDocument), "config-override")
        try FileManager.default.removeItem(at: document)
        try FileManager.default.removeItem(at: config)
        expect(try await output("pwd -P", using: fromDocument), home)

        expect(try await output("grep dalum | wc -l", "dalum\nodense\ndalum igen"), "       2")
        expect(try await output("grep dalum | wc -l", "Dalum"), "       0")
        expect(try await output("cat", "$(echo not-code)\n\nÆø"), "$(echo not-code)\n\nÆø")
        expect(try await output("true"), "")
        for (input, expected) in [("a\nb", "a\nb"), ("a\n\n", "a\n"),
                                  ("a\r\n\r\n", "a\r\n"), ("a \t\n", "a \t"),
                                  ("\n", ""), ("\r\n", ""), ("a\r", "a\r")] {
            expect(try await output("cat", input), expected)
        }
        // A computed, unexported zsh variable takes effect on the next run.
        try "typeset -i PIPE_PRESERVE_TRAILING_NEWLINE=$((2 - 1))".write(to: config, atomically: true, encoding: .utf8)
        for exact in ["", "one", "one\n", "one\r\n", "one\n\n", "one \t\n", "\r\n"] {
            expect(try await output("cat", exact), exact)
        }
        try "PIPE_PRESERVE_TRAILING_NEWLINE=0".write(to: config, atomically: true, encoding: .utf8)
        expect(try await output("cat", "one\n\n"), "one\n")
        try FileManager.default.removeItem(at: config)
        let large = String(repeating: "ø", count: 160_000)
        expect(try await output("head -c 200000 /dev/zero >&2; cat", large), large)
        do {
            _ = try await output("printf partial; printf diagnostic >&2; exit 7")
            fatalError("Partial output incorrectly succeeded")
        } catch {
            precondition(error.localizedDescription.contains("7") && error.localizedDescription.contains("diagnostic"))
        }
        do {
            _ = try await output(#"printf '\377'"#)
            fatalError("Invalid UTF-8 incorrectly succeeded")
        } catch {
            precondition(error.localizedDescription.contains("UTF-8"))
        }

        expect(try await output(#"printf '%s|%s' "$0" "$#""#), "/bin/zsh|0")
        let customTool = directory.appendingPathComponent("pipe-test-tool")
        try "#!/bin/sh\nprintf custom-tool".write(to: customTool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: customTool.path)
        try """
        print 'setup chatter'
        path=("${0:h}" $path)
        read -r ignored || :
        export PIPE_TEST_LABEL="from config"
        function decorate { print -r -- "$PIPE_TEST_LABEL"; /bin/cat; }
        alias format_selection=decorate
        """.write(to: config, atomically: true, encoding: .utf8)
        expect(try await output("pipe-test-tool"), "custom-tool")
        expect(try await output("format_selection", "dalum's $HOME\n"), "from config\ndalum's $HOME")
        expect(try await output(#"printf '%s|%s' "$0" "$#""#), "/bin/zsh|0")
        expect(try await output("cat <<'EOF'\n$HOME 'quoted'\nEOF"), "$HOME 'quoted'")
        try "alias format_selection='print edited'".write(to: config, atomically: true, encoding: .utf8)
        expect(try await output("format_selection"), "edited")
        try "print -ru2 -- broken-config; return 23".write(to: config, atomically: true, encoding: .utf8)
        do {
            _ = try await output("print should-never-run")
            fatalError("Configuration failure was ignored")
        } catch {
            let diagnostic = error.localizedDescription
            precondition(diagnostic.contains("23") && diagnostic.contains("broken-config") && diagnostic.contains(config.path))
        }
        try FileManager.default.removeItem(at: config)

        let marker = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: marker) }
        // A subprocess that survives cancellation would write a second line here.
        let quotedPath = "'" + marker.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let operation = Task {
            try await output("(echo start >> \(quotedPath); sleep 1; echo survived >> \(quotedPath)) | cat")
        }
        for _ in 0..<200 {
            if FileManager.default.fileExists(atPath: marker.path) { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        precondition(FileManager.default.fileExists(atPath: marker.path))
        runner.cancel()
        do {
            _ = try await operation.value
            fatalError("Cancelled command incorrectly succeeded")
        } catch is CancellationError {}
        expect(try await output("printf ready"), "ready")
        try await Task.sleep(nanoseconds: 1_100_000_000)
        expect(try String(contentsOf: marker, encoding: .utf8), "start\n")
        print("ShellRunner tests passed")
    }
}
