import AppKit
import CoreText

enum AppResources {
    static let development = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let resources = Bundle.main.bundleURL.pathExtension == "app"
        ? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources")
        : development.appendingPathComponent("Resources")
    static let isPackaged = Bundle.main.bundleURL.pathExtension == "app"
    static let bundledCLI = resources.appendingPathComponent("cli/laptop-vpn.sh")
    static let defaultVPN = isPackaged ? bundledCLI.path : development
        .appendingPathComponent("cli/laptop-vpn.sh").path

    static let icon: NSImage? = NSImage(contentsOf: resources.appendingPathComponent(isPackaged ? "AppIcon.icns" : "icon-1024.png"))

    /// The MCP server ships next to the app binary, so agents can be pointed at it.
    static let mcpServerPath: String = {
        let executable = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
        return executable.deletingLastPathComponent().appendingPathComponent("gozar-mcp").path
    }()

    static var mcpCommand: String { "claude mcp add gozar -- \"\(mcpServerPath)\"" }

    static var mcpAvailable: Bool { FileManager.default.isExecutableFile(atPath: mcpServerPath) }

    static func registerFonts() {
        for weight in ["Regular", "Medium", "SemiBold", "Bold"] {
            let url = resources.appendingPathComponent("fonts/Vazirmatn-\(weight).ttf")
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}
