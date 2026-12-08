import AppKit
import UniformTypeIdentifiers

@MainActor
enum ConfigurationEditor {
    static func open(_ url: URL) async throws {
        // An empty .piperc is valid. Exclusive creation also preserves existing links.
        let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        if fd >= 0 {
            Darwin.close(fd)
        } else if errno != EEXIST {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let file = url.resolvingSymlinksInPath()
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSLocalizedDescriptionKey: "Expected a regular file at " + url.path])
        }
        // Choose by plain-text type so macOS treats shell configuration as a document.
        let workspace = NSWorkspace.shared
        guard let editor = workspace.urlForApplication(toOpen: UTType.plainText)
                ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "macOS could not find a text editor."])
        }
        _ = try await workspace.open([url], withApplicationAt: editor, configuration: .init())
    }
}
