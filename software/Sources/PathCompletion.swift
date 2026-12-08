import Foundation

/// A literal path prefix ending at the insertion point. Parsing never invokes zsh.
struct PathCompletion: Sendable {
    private enum Quoting: Sendable { case bare, single, double }
    private let quoting: Quoting
    private let path: String

    var listsDirectory: Bool { !path.hasPrefix("/") && !path.hasPrefix("~/") && path.hasSuffix("/") }

    init?(beforeCaret text: Substring) {
        var quote = Quoting.bare
        var word = ""
        var start = text.startIndex
        var literal = true
        var isArgument = false
        var i = start
        while i != text.endIndex {
            let c = text[i]
            i = text.index(after: i)
            if quote == .bare && (c.isWhitespace || "|&;()<>".contains(c)) {
                if c.isNewline || "|&;()".contains(c) { isArgument = false }
                else if !word.isEmpty || "<>".contains(c) { isArgument = true }
                word = ""
                start = i
                literal = true
            } else if c == "'" && quote != .double {
                quote = quote == .single ? .bare : .single
            } else if c == "\"" && quote != .single {
                quote = quote == .double ? .bare : .double
            } else if c == "\\" && quote != .single {
                guard i != text.endIndex else { return nil }
                let next = text[i]
                if quote == .bare || "\\\"`$\n".contains(next) {
                    if next != "\n" { word.append(next) }
                    i = text.index(after: i)
                } else {
                    word.append(c)
                }
            } else {
                if quote != .single && "$`".contains(c) { literal = false }
                if quote == .bare && "*?[]{}".contains(c) { literal = false }
                word.append(c)
            }
        }
        guard literal, let first = word.first else { return nil }
        if first == "~" {
            guard text[start...].hasPrefix("~/") else { return nil }
        } else if first != "/" && !word.hasPrefix("./") && !word.hasPrefix("../") {
            // Bare arguments may be files. Leave command names and shell options to the editor.
            guard (isArgument || word.contains("/")), !"-#=!".contains(first),
                  !word.contains("="), !word.contains("://") else { return nil }
        }
        quoting = quote
        path = word
    }

    struct Result: Sendable {
        let insertion: String
        let matches: [String]
    }

    func lookup(workingDirectory: @autoclosure () -> URL,
                home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Result? {
        let start = path.lastIndex(of: "/").map { path.index(after: $0) } ?? path.startIndex
        let directory = path[..<start]
        let folder: String
        if directory.hasPrefix("~/") {
            folder = home.appendingPathComponent(String(directory.dropFirst(2))).path
        } else if directory.hasPrefix("/") {
            folder = String(directory)
        } else {
            folder = workingDirectory().appendingPathComponent(String(directory)).path
        }
        let prefix = String(path[start...])
        let files = FileManager.default
        guard let entries = try? files.contentsOfDirectory(atPath: folder) else { return nil }
        var matches: [String] = []
        for name in entries where name.hasPrefix(prefix) && (prefix.hasPrefix(".") || !name.hasPrefix(".")) {
            var isDirectory: ObjCBool = false
            let fullPath = (folder as NSString).appendingPathComponent(name)
            _ = files.fileExists(atPath: fullPath, isDirectory: &isDirectory)
            matches.append(isDirectory.boolValue ? name + "/" : name)
        }
        guard var common = matches.first else { return nil }
        for match in matches.dropFirst() {
            while !match.hasPrefix(common) { common.removeLast() }
        }
        let addition = common.dropFirst(prefix.count)
        return Result(insertion: escaped(addition), matches: matches.sorted())
    }

    private func escaped(_ addition: Substring) -> String {
        var result = ""
        for c in addition {
            switch quoting {
            case .single:
                result += c == "'" ? "'\\''" : String(c)
            case .double:
                if "\\\"`$".contains(c) { result.append("\\") }
                result.append(c)
            case .bare:
                if c.isNewline { result += "'" + String(c) + "'"; continue }
                if !c.isLetter && !c.isNumber && !"/._-+@,".contains(c) { result.append("\\") }
                result.append(c)
            }
        }
        return result
    }
}
