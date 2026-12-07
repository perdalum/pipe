import Foundation

@main
struct ShellRunnerTests {
    @MainActor
    static func main() async throws {
        let runner = ShellRunner()
        func output(_ command: String, _ input: String = "") async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                runner.run(command: command, input: input) { continuation.resume(with: $0) }
            }
        }
        func expect(_ actual: String, _ expected: String) {
            precondition(actual == expected, "Unexpected output")
        }

        expect(try await output("grep dalum | wc -l", "dalum\nodense\ndalum igen"), "       2\n")
        expect(try await output("grep dalum | wc -l", "Dalum"), "       0\n")
        expect(try await output("cat", "$(echo not-code)\n\nÆø"), "$(echo not-code)\n\nÆø")
        expect(try await output("true"), "")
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
