import Foundation

@main
struct CommandHistoryTests {
    static func main() {
        let suite = "PipeHistoryTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var prompt = CommandHistory(defaults: defaults)
        precondition(prompt.older(from: "draft") == nil)
        precondition(prompt.newer(from: "draft") == nil)
        prompt.record(" \t")
        precondition(defaults.object(forKey: "commandHistory") == nil)

        prompt.record("sort")
        prompt.record("wc -l")
        precondition(prompt.older(from: "unfinished draft") == "wc -l")
        precondition(prompt.older(from: "wc -w") == "sort")
        precondition(prompt.older(from: "sort -u") == nil)
        precondition(prompt.newer(from: "sort -u") == "wc -w")
        precondition(prompt.newer(from: "wc -w") == "unfinished draft")
        precondition(prompt.newer(from: "unfinished draft") == nil)
        precondition(defaults.stringArray(forKey: "commandHistory") == ["wc -l", "sort"])

        var next = CommandHistory(defaults: defaults)
        precondition(next.older(from: "") == "wc -l")
        next.record("wc -w")
        precondition(next.older(from: "another draft") == "wc -w")
        precondition(next.newer(from: "wc -w") == "another draft")
        next.record("sort")
        precondition(defaults.stringArray(forKey: "commandHistory") == ["sort", "wc -w", "wc -l"])

        let quoted = "  grep 'ø æ' | wc -l "
        next.record(quoted)
        var reopened = CommandHistory(defaults: UserDefaults(suiteName: suite)!)
        precondition(reopened.older(from: "") == quoted)
        next.record("awk '{print $1}' | wc -l")
        let all = ["awk '{print $1}' | wc -l", quoted, "sort", "wc -w", "wc -l"]
        precondition(next.matching("") == all)
        precondition(next.matching("WC -L") == [all[0], quoted, "wc -l"])
        precondition(next.matching("$1}") == [all[0]])
        precondition(next.matching(".*") == [])
        precondition(next.matching("Ø Æ") == [quoted])

        precondition(next.recall("sort", from: "draft") == "sort")
        precondition(next.newer(from: "sort -u") == quoted)
        precondition(next.matching("sort -u").isEmpty)
        precondition(next.recall("missing", from: "grep edited") == nil)
        precondition(next.recall(all[0], from: "grep edited") == all[0])
        precondition(next.older(from: "awk edited") == "grep edited")
        precondition(next.older(from: "grep edited") == "sort -u")
        precondition(next.recall("sort", from: "sort -r") == "sort")
        precondition(next.newer(from: "sort") == "grep edited")
        precondition(next.newer(from: "grep edited") == "awk edited")
        precondition(next.newer(from: "awk edited") == "draft")
        precondition(defaults.stringArray(forKey: "commandHistory") == all)
        for number in 1...101 { reopened.record("echo \(number)") }
        let retained = defaults.stringArray(forKey: "commandHistory")!
        precondition(retained.count == 100 && retained.first == "echo 101" && retained.last == "echo 2")
        print("CommandHistory tests passed")
    }
}
