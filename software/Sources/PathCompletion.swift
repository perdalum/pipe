import Foundation

/// A literal path prefix ending at the insertion point. Parsing never invokes zsh.
struct PathCompletion: Sendable {
    private enum Quoting: Sendable { case bare, single, double }
    private let quoting: Quoting
    private let path: String

    init?(beforeCaret text: Substring) {
        var quote = Quoting.bare
        var word = ""
        var start = text.startIndex
        var literal = true
        var i = start
        while i != text.endIndex {
            let c = text[i]
            i = text.index(after: i)
            if quote == .bare && (c.isWhitespace || "|&;()<>".contains(c)) {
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
        guard literal, word.hasPrefix("/") || text[start...].hasPrefix("~/") else { return nil }
        quoting = quote
        path = word
    }

    struct Result: Sendable {
        let insertion: String
        let matches: [String]
    }

    func lookup(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Result? {
        guard let slash = path.lastIndex(of: "/") else { return nil }
        let directory = String(path[...slash])
        let folder = directory.hasPrefix("~/")
            ? home.appendingPathComponent(String(directory.dropFirst(2))).path
            : directory
        let prefix = String(path[path.index(after: slash)...])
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
