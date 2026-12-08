import Foundation

@main enum PathCompletionTests {
    static func main() throws {
        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let downloads = home.appendingPathComponent("Downloads")
        try files.createDirectory(at: downloads, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: home) }
        for name in ["report.pdf", "report.txt", "Meeting notes.txt", ".private", "Jo's $5.txt"] {
            try Data().write(to: downloads.appendingPathComponent(name))
        }
        try files.createSymbolicLink(at: home.appendingPathComponent("Link"), withDestinationURL: downloads)

        func result(_ draft: String) -> PathCompletion.Result? {
            PathCompletion(beforeCaret: draft[...])?.lookup(home: home)
        }
        precondition(result("cp ~/Dow")?.insertion == "nloads/")
        precondition(result("cp ~/Li")?.insertion == "nk/")
        precondition(result("ls | cat <~/Downloads/rep")?.insertion == "ort.")
        precondition(result("ls ~/Downloads/report.")?.matches == ["report.pdf", "report.txt"])
        precondition(result("ls ~/Downloads/.")?.matches == [".private"])
        precondition(result("ls ~/Downloads/")?.matches.contains(".private") == false)
        precondition(result("cp ~/Downloads/Meeting")?.insertion == #"\ notes.txt"#)
        precondition(result(#"cp ~/Downloads/Meeting\ n"#)?.insertion == "otes.txt")
        precondition(result("cp \"\(downloads.path)/Meeting")?.insertion == " notes.txt")
        precondition(result("cp '\(downloads.path)/Jo")?.insertion == #"'\''s $5.txt"#)
        precondition(result("cp \"\(downloads.path)/Jo")?.insertion == #"'s \$5.txt"#)
        for unsupported in ["cp Dow", "cp '~/'Dow", #"cp \~/Dow"#, "cp ~/Downloads/$var", "cp ~/missing"] {
            precondition(result(unsupported) == nil)
        }
        print("Path completion tests passed")
    }
}
