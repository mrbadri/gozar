import Foundation

public struct CommandResult: Equatable {
    public let code: Int32
    public let stdout: String
    public let stderr: String

    public init(code: Int32, stdout: String, stderr: String) {
        self.code = code
        self.stdout = stdout
        self.stderr = stderr
    }

    public var ok: Bool { code == 0 }

    /// Combined output, the way a terminal would show it.
    public var combined: String {
        [stdout, stderr].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

public protocol CommandRunning {
    func run(_ executable: URL, arguments: [String], environment: [String: String], timeout: TimeInterval) -> CommandResult
}

public struct ProcessRunner: CommandRunning {
    public init() {}

    public func run(
        _ executable: URL, arguments: [String], environment: [String: String], timeout: TimeInterval
    ) -> CommandResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        do {
            try process.run()
        } catch {
            return CommandResult(code: 127, stdout: "", stderr: "\(executable.path): \(error.localizedDescription)")
        }

        var errorData = Data()
        let collected = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            errorData = errors.fileHandleForReading.readDataToEndOfFile()
            collected.signal()
        }

        var watchdog: DispatchWorkItem?
        if timeout > 0 {
            let item = DispatchWorkItem {
                if process.isRunning { process.terminate() }
            }
            watchdog = item
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + timeout, execute: item)
        }

        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog?.cancel()
        _ = collected.wait(timeout: .now() + 5)

        return CommandResult(
            code: process.terminationStatus,
            stdout: String(decoding: outputData, as: UTF8.self),
            stderr: String(decoding: errorData, as: UTF8.self)
        )
    }
}

/// Finds the Gozar binaries and runs them. Everything the MCP server changes goes
/// through the same `gozarctl` and `vpn` code the app and the terminal use.
public struct Bridge {
    public let stateDir: URL
    public let confDir: URL?
    public let gozarctl: URL?
    public let vpn: URL?
    public let environment: [String: String]
    public let runner: CommandRunning

    public init(
        stateDir: URL, confDir: URL?, gozarctl: URL?, vpn: URL?,
        environment: [String: String], runner: CommandRunning = ProcessRunner()
    ) {
        self.stateDir = stateDir
        self.confDir = confDir
        self.gozarctl = gozarctl
        self.vpn = vpn
        self.environment = environment
        self.runner = runner
    }

    /// The app bundle, the repository, or a `vpn` already on PATH — whichever is there.
    public static func discover(
        executable: URL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments.first ?? "gozar-mcp"),
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> Bridge {
        let manager = fileManager
        let here = executable.resolvingSymlinksInPath().deletingLastPathComponent()
        let state = environment["LAPTOP_VPN_STATE"].flatMap { $0.isEmpty ? nil : $0 }
            ?? manager.homeDirectoryForCurrentUser.appendingPathComponent(".config/laptop-vpn").path
        let stateDir = URL(fileURLWithPath: state, isDirectory: true)

        // A directory is "executable" in POSIX terms, so check that it is a real file.
        func isExecutable(_ path: String) -> URL? {
            var isDirectory: ObjCBool = false
            guard manager.fileExists(atPath: path, isDirectory: &isDirectory), !isDirectory.boolValue,
                  manager.isExecutableFile(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }

        func search(_ names: [String], near start: URL) -> URL? {
            var directory = start
            while true {
                for name in names {
                    if let found = isExecutable(directory.appendingPathComponent(name).path) { return found }
                }
                if directory.path == "/" { return nil }
                directory = directory.deletingLastPathComponent()
            }
        }

        func searchPath(_ names: [String]) -> URL? {
            for directory in (environment["PATH"] ?? "").split(separator: ":") {
                for name in names {
                    let candidate = URL(fileURLWithPath: String(directory)).appendingPathComponent(name)
                    if let found = isExecutable(candidate.path) { return found }
                }
            }
            return nil
        }

        let gozarctl = environment["GOZAR_MCP_GOZARCTL"].flatMap { isExecutable($0) }
            ?? search(["gozarctl"], near: here)
            ?? searchPath(["gozarctl"])

        let vpn = environment["GOZAR_MCP_VPN"].flatMap { isExecutable($0) }
            ?? search(["Resources/cli/laptop-vpn.sh", "cli/laptop-vpn.sh", "laptop-vpn.sh", "vpn"], near: here)
            ?? searchPath(["vpn", "laptop-vpn.sh"])

        let confDir = environment["GOZAR_MCP_CONF_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? candidateConfDirs(near: here, vpn: vpn, manager: manager).first {
                manager.fileExists(atPath: $0.appendingPathComponent("connection.default.json").path)
            }

        return Bridge(
            stateDir: stateDir, confDir: confDir, gozarctl: gozarctl, vpn: vpn, environment: environment
        )
    }

    private static func candidateConfDirs(near here: URL, vpn: URL?, manager: FileManager) -> [URL] {
        var candidates: [URL] = [
            here.deletingLastPathComponent().appendingPathComponent("Resources/cli/laptop-vpn.d"),
            here.appendingPathComponent("laptop-vpn.d"),
        ]
        if let vpn {
            candidates.append(vpn.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("laptop-vpn.d"))
        }
        var directory = here
        while true {
            candidates.append(directory.appendingPathComponent("cli/laptop-vpn.d"))
            if directory.path == "/" { break }
            directory = directory.deletingLastPathComponent()
        }
        return candidates
    }

    private var childEnvironment: [String: String] {
        var environment = self.environment
        environment["LAPTOP_VPN_STATE"] = stateDir.path
        if let confDir { environment["LAPTOP_VPN_CONF_DIR"] = confDir.path }
        if let path = environment["PATH"], !path.isEmpty {
            environment["PATH"] = path
        } else {
            environment["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        }
        return environment
    }

    public func gozarctl(_ arguments: [String], timeout: TimeInterval = 60) throws -> CommandResult {
        guard let gozarctl else {
            throw Fault("gozarctl was not found — build the app or set GOZAR_MCP_GOZARCTL")
        }
        return runner.run(gozarctl, arguments: arguments, environment: childEnvironment, timeout: timeout)
    }

    public func vpn(_ arguments: [String], timeout: TimeInterval = 180) throws -> CommandResult {
        guard let vpn else {
            throw Fault("the vpn command was not found — install the app or set GOZAR_MCP_VPN")
        }
        return runner.run(vpn, arguments: arguments, environment: childEnvironment, timeout: timeout)
    }

    public var routesFile: URL { stateDir.appendingPathComponent("routes.json") }
    public var connectionFile: URL { stateDir.appendingPathComponent("connection.json") }
    public var exitsFile: URL { stateDir.appendingPathComponent("exits.json") }
    public var protectionFile: URL { stateDir.appendingPathComponent("protection.json") }
    public var routerInfo: URL { stateDir.appendingPathComponent("router.json") }
    public var routerToken: URL { stateDir.appendingPathComponent("router.token") }

    public func readJSON(_ url: URL) throws -> JSON {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw Fault("\(url.path) does not exist yet")
        }
        return try JSON(parsing: text)
    }

    public func writeJSON(_ value: JSON, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: stateDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try Data((value.rendered() + "\n").utf8).write(to: url, options: .atomic)
    }

    public func defaultJSON(_ name: String) throws -> JSON {
        guard let confDir else { throw Fault("laptop-vpn.d was not found — set GOZAR_MCP_CONF_DIR") }
        return try readJSON(confDir.appendingPathComponent(name))
    }
}

public struct Fault: Swift.Error, Equatable {
    public let message: String
    public let hint: String?

    public init(_ message: String, hint: String? = nil) {
        self.message = message
        self.hint = hint
    }

    public var description: String { hint.map { "\(message)\n\($0)" } ?? message }
}
