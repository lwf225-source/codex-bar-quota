import Foundation
#if canImport(Darwin)
    import Darwin
#endif

public struct CodexAppServerPayload: Sendable {
    public let rateLimits: Data
    public let tokenUsage: Data?

    public init(rateLimits: Data, tokenUsage: Data?) {
        self.rateLimits = rateLimits
        self.tokenUsage = tokenUsage
    }
}

public enum CodexAppServerError: LocalizedError, Equatable, Sendable {
    case codexNotFound
    case launchFailed(String)
    case requestFailed(String)
    case malformedResponse
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .codexNotFound:
            "未找到 Codex CLI。请先打开一次 Codex 或 ChatGPT。"
        case .launchFailed:
            "未能启动 Codex，请重新打开 Codex 后再试。"
        case .requestFailed:
            "无法读取 Codex 数据，请确认已经登录。"
        case .malformedResponse:
            "Codex 返回了无法识别的数据。"
        case .timedOut:
            "Codex 数据读取超时。"
        }
    }
}

public struct CodexAppServerClient: Sendable {
    public typealias ExecutableResolver = @Sendable ([String: String]) -> String?
    /// 与当前 Codex CLI 保持兼容的只读启动参数。
    /// `untrusted` 已从 CLI 的 approval policy 枚举中移除。
    static let appServerArguments = ["-s", "read-only", "-a", "never", "app-server"]

    private let environment: [String: String]
    private let timeout: Duration
    private let resolveExecutable: ExecutableResolver

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        timeout: Duration = .seconds(12))
    {
        self.init(
            environment: environment,
            timeout: timeout,
            resolveExecutable: Self.defaultExecutableResolver)
    }

    init(
        environment: [String: String],
        timeout: Duration,
        resolveExecutable: @escaping ExecutableResolver)
    {
        self.environment = environment
        self.timeout = timeout
        self.resolveExecutable = resolveExecutable
    }

    public func fetch() async throws -> CodexAppServerPayload {
        guard let executable = self.resolveExecutable(self.environment) else {
            throw CodexAppServerError.codexNotFound
        }
        let output = try await Self.run(
            executable: executable,
            environment: self.processEnvironment(executable: executable),
            timeout: self.timeout)
        return try Self.decodeOutput(output)
    }

    static func decodeOutput(_ data: Data) throws -> CodexAppServerPayload {
        var rateLimits: Data?
        var tokenUsage: Data?
        var rateLimitsError: String?

        for line in data.split(separator: 0x0A) {
            guard let message = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let identifier = Self.integer(message["id"])
            else {
                continue
            }
            if identifier == 2 {
                if let error = message["error"] as? [String: Any] {
                    rateLimitsError = error["message"] as? String ?? "未知错误"
                } else if let result = message["result"],
                          JSONSerialization.isValidJSONObject(result)
                {
                    rateLimits = try JSONSerialization.data(withJSONObject: result)
                }
            } else if identifier == 3,
                      let result = message["result"],
                      JSONSerialization.isValidJSONObject(result)
            {
                tokenUsage = try JSONSerialization.data(withJSONObject: result)
            }
        }

        if let rateLimitsError {
            throw CodexAppServerError.requestFailed(rateLimitsError)
        }
        guard let rateLimits else {
            throw CodexAppServerError.malformedResponse
        }
        return CodexAppServerPayload(rateLimits: rateLimits, tokenUsage: tokenUsage)
    }

    private static func run(
        executable: String,
        environment: [String: String],
        timeout: Duration) async throws -> Data
    {
        let state = RunningProcessState()
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask {
                    try Self.runBlocking(executable: executable, environment: environment, state: state)
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    state.requestTermination()
                    throw CodexAppServerError.timedOut
                }

                defer { group.cancelAll() }
                guard let result = try await group.next() else {
                    throw CodexAppServerError.malformedResponse
                }
                return result
            }
        } onCancel: {
            state.requestTermination()
        }
    }

    private static func runBlocking(
        executable: String,
        environment: [String: String],
        state: RunningProcessState) throws -> Data
    {
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        Self.suppressBrokenPipeSignal(on: input.fileHandleForWriting)
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Self.appServerArguments
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw CodexAppServerError.launchFailed(error.localizedDescription)
        }
        state.install(
            process,
            inputHandle: input.fileHandleForWriting,
            outputHandle: output.fileHandleForReading)
        let reader = JSONLineReader(handle: output.fileHandleForReading)

        do {
            try self.send(
                ["id": 1, "method": "initialize", "params": [
                    "clientInfo": ["name": "codex-quota-widget", "version": "1.0"],
                ]],
                to: input.fileHandleForWriting)
            guard let initialize = try self.readResponses(ids: [1], from: reader)[1] else {
                throw CodexAppServerError.malformedResponse
            }
            try self.throwIfError(initialize)

            try self.send(["method": "initialized", "params": [:]], to: input.fileHandleForWriting)
            try self.send(
                ["id": 2, "method": "account/rateLimits/read", "params": [:]],
                to: input.fileHandleForWriting)
            try self.send(
                ["id": 3, "method": "account/usage/read", "params": [:]],
                to: input.fileHandleForWriting)
            let responses = try self.readResponses(ids: [2, 3], from: reader)
            guard let rateLimits = responses[2],
                  let tokenUsage = responses[3]
            else {
                throw CodexAppServerError.malformedResponse
            }

            try input.fileHandleForWriting.close()
            state.requestTermination(process)
            process.waitUntilExit()
            state.clear(process)
            return rateLimits + Data([0x0A]) + tokenUsage + Data([0x0A])
        } catch {
            try? input.fileHandleForWriting.close()
            state.requestTermination(process)
            process.waitUntilExit()
            state.clear(process)
            if let error = error as? CodexAppServerError {
                throw error
            }
            throw CodexAppServerError.requestFailed(error.localizedDescription)
        }
    }

    private static func send(_ message: [String: Any], to handle: FileHandle) throws {
        let payload = try JSONSerialization.data(withJSONObject: message)
        try handle.write(contentsOf: payload + Data([0x0A]))
    }

    static func readResponses(ids: Set<Int>, from reader: JSONLineReader) throws -> [Int: Data] {
        var responses: [Int: Data] = [:]
        while !ids.isSubset(of: Set(responses.keys)) {
            let line = try reader.nextLine()
            guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let identifier = self.integer(message["id"]),
                  ids.contains(identifier)
            else {
                continue
            }
            responses[identifier] = line
        }
        return responses
    }

    private static func throwIfError(_ line: Data) throws {
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let error = message["error"] as? [String: Any]
        else {
            return
        }
        throw CodexAppServerError.requestFailed(error["message"] as? String ?? "初始化失败")
    }

    private func processEnvironment(executable: String) -> [String: String] {
        var environment = self.environment
        let commonPaths = [
            URL(fileURLWithPath: executable).deletingLastPathComponent().path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        let existing = environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        environment["PATH"] = self.uniqueStrings(commonPaths + existing).joined(separator: ":")
        return environment
    }

    private func uniqueStrings(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func defaultExecutableResolver(environment: [String: String]) -> String? {
        let fileManager = FileManager.default
        let explicit = environment["CODEX_CLI_PATH"].map { ($0 as NSString).expandingTildeInPath }
        let pathCandidates = (environment["PATH"] ?? "")
            .split(separator: ":")
            .map { URL(fileURLWithPath: String($0)).appendingPathComponent("codex").path }
        let knownCandidates = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "\(fileManager.homeDirectoryForCurrentUser.path)/.local/bin/codex",
            "\(fileManager.homeDirectoryForCurrentUser.path)/.codex/plugins/.plugin-appserver/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
        ]
        return ([explicit].compactMap(\.self) + pathCandidates + knownCandidates).first {
            fileManager.isExecutableFile(atPath: $0)
        }
    }

    private static func integer(_ value: Any?) -> Int? {
        if let value = value as? Int {
            return value
        }
        return (value as? NSNumber)?.intValue
    }

    static func suppressBrokenPipeSignal(on handle: FileHandle) {
        #if canImport(Darwin)
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
        #else
            _ = handle
        #endif
    }
}

final class JSONLineReader {
    private static let maximumBufferedBytes = 8 * 1024 * 1024

    private let handle: FileHandle
    private var buffer = Data()

    init(handle: FileHandle) {
        self.handle = handle
    }

    func nextLine() throws -> Data {
        while true {
            if let newline = self.buffer.firstIndex(of: 0x0A) {
                let line = Data(self.buffer[..<newline])
                self.buffer.removeSubrange(...newline)
                return line
            }

            let chunk = self.handle.availableData
            guard !chunk.isEmpty else {
                if self.buffer.isEmpty {
                    throw CodexAppServerError.malformedResponse
                }
                defer { self.buffer.removeAll(keepingCapacity: false) }
                return self.buffer
            }
            self.buffer.append(chunk)
            guard self.buffer.count <= Self.maximumBufferedBytes else {
                throw CodexAppServerError.malformedResponse
            }
        }
    }
}

final class RunningProcessState: @unchecked Sendable {
    private static let forceKillDelay: TimeInterval = 0.25

    private let lock = NSLock()
    private var process: Process?
    private var inputHandle: FileHandle?
    private var outputHandle: FileHandle?
    private var terminationRequested = false
    private var forceKillScheduled = false

    func install(_ process: Process, inputHandle: FileHandle?, outputHandle: FileHandle) {
        self.lock.lock()
        self.process = process
        self.inputHandle = inputHandle
        self.outputHandle = outputHandle
        let shouldTerminate = self.terminationRequested
        self.lock.unlock()
        if shouldTerminate {
            self.requestTermination(process)
        }
    }

    func clear(_ process: Process) {
        self.lock.lock()
        if self.process === process {
            self.process = nil
            self.inputHandle = nil
            self.outputHandle = nil
            self.forceKillScheduled = false
        }
        self.lock.unlock()
    }

    func requestTermination(_ expectedProcess: Process? = nil) {
        let process: Process?
        let inputHandle: FileHandle?
        let outputHandle: FileHandle?
        let shouldScheduleForceKill: Bool
        self.lock.lock()
        self.terminationRequested = true
        if let expectedProcess, self.process !== expectedProcess {
            process = nil
            inputHandle = nil
            outputHandle = nil
            shouldScheduleForceKill = false
        } else {
            process = self.process
            inputHandle = self.inputHandle
            outputHandle = self.outputHandle
            shouldScheduleForceKill = process != nil && !self.forceKillScheduled
            if shouldScheduleForceKill {
                self.forceKillScheduled = true
            }
        }
        self.lock.unlock()

        try? inputHandle?.close()
        try? outputHandle?.close()
        if process?.isRunning == true {
            process?.terminate()
        }
        if shouldScheduleForceKill {
            let processGroupIdentifier = process?.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.forceKillDelay) {
                self.forceKill(processGroupIdentifier: processGroupIdentifier)
            }
        }
    }

    private func forceKill(processGroupIdentifier: Int32?) {
        guard let processGroupIdentifier, processGroupIdentifier > 0 else { return }
        #if canImport(Darwin)
            // Foundation launches Process in its own process group. Killing the group also
            // closes descendants that inherited the RPC pipes after the direct child exits.
            _ = Darwin.kill(-processGroupIdentifier, SIGKILL)
            _ = Darwin.kill(processGroupIdentifier, SIGKILL)
        #else
            self.lock.lock()
            let process = self.process
            self.lock.unlock()
            if process?.processIdentifier == processGroupIdentifier, process?.isRunning == true {
                process?.terminate()
            }
        #endif
    }
}
