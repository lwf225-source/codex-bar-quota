import Foundation

enum AntigravityQuotaClient {
    typealias Usage = CodexSnapshot.AntigravityUsage

    private enum ReportError: Error {
        case invalidReport
        case commandFailed
        case timedOut
    }

    static func fetch() async -> Usage {
        let fileManager = FileManager.default
        let candidates = [
            fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/agy").path,
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
        ]
        guard let executable = candidates.first(where: { fileManager.isExecutableFile(atPath: $0) }) else {
            return Usage(groups: [], updatedAt: nil, issue: "未安装 Antigravity CLI")
        }

        let workingDirectory = fileManager.temporaryDirectory.appendingPathComponent(
            "CodexBar-usage-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(
                at: workingDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? fileManager.removeItem(at: workingDirectory) }
            let version = try await self.run(executable, ["--version"], in: workingDirectory, timeout: .seconds(4))
            guard self.supportsUsageReport(version) else {
                return Usage(groups: [], updatedAt: nil, issue: "请更新 Antigravity CLI")
            }

            let data = try await self.run(
                executable, ["-p", "/usage", "--output-format", "json", "--print-timeout", "20s"],
                in: workingDirectory, timeout: .seconds(25))
            return try Usage(groups: self.decodeGroups(data), updatedAt: Date(), issue: nil)
        } catch ReportError.timedOut {
            return Usage(groups: [], updatedAt: nil, issue: "额度刷新超时")
        } catch {
            return Usage(groups: [], updatedAt: nil, issue: "额度暂不可用")
        }
    }

    static func supportsUsageReport(_ data: Data) -> Bool {
        guard let version = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return false }
        let numbers = version.split(separator: ".", omittingEmptySubsequences: false)
        guard numbers.count == 3, let major = Int(numbers[0]), let minor = Int(numbers[1]),
              let patch = Int(numbers[2]), [major, minor, patch].allSatisfy({ $0 >= 0 })
        else { return false }
        // Older releases can interpret /usage as a model prompt instead of a local command.
        return [major, minor, patch] == [1, 1, 11] || [1, 1, 11].lexicographicallyPrecedes([major, minor, patch])
    }

    static func processEnvironment(base: [String: String], helperDirectory: URL) -> [String: String] {
        var environment = base
        // SSH markers make agy select file-based credentials instead of the desktop login.
        environment.removeValue(forKey: "SSH_CONNECTION")
        environment.removeValue(forKey: "SSH_CLIENT")
        environment.removeValue(forKey: "SSH_TTY")
        environment["PATH"] = helperDirectory.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        environment["BROWSER"] = helperDirectory.appendingPathComponent("open").path
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        return environment
    }

    private static func run(
        _ executable: String, _ arguments: [String], in directory: URL, timeout: Duration) async throws -> Data
    {
        for name in ["open", "xdg-open"] {
            let file = directory.appendingPathComponent(name)
            try Data("#!/bin/sh\nexit 1\n".utf8).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }
        let childEnvironment = self.processEnvironment(
            base: ProcessInfo.processInfo.environment, helperDirectory: directory)

        let state = RunningProcessState()
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Data.self) { group in
                group.addTask {
                    try self.readProcess(
                        executable,
                        arguments,
                        in: directory,
                        environment: childEnvironment,
                        state: state)
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    state.requestTermination()
                    throw ReportError.timedOut
                }
                defer { group.cancelAll() }
                guard let data = try await group.next() else { throw ReportError.commandFailed }
                return data
            }
        } onCancel: {
            state.requestTermination()
        }
    }

    private static func readProcess(
        _ executable: String, _ arguments: [String], in directory: URL,
        environment: [String: String], state: RunningProcessState) throws -> Data
    {
        try Task.checkCancellation()
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.currentDirectoryURL = directory
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let handle = output.fileHandleForReading
        state.install(process, inputHandle: nil, outputHandle: handle)

        defer {
            try? handle.close()
            if process.isRunning {
                state.requestTermination(process)
                process.waitUntilExit()
            }
            state.clear(process)
        }

        var data = Data()
        while let chunk = try handle.read(upToCount: 16 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            guard data.count + chunk.count <= 1024 * 1024 else { throw ReportError.invalidReport }
            data.append(chunk)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ReportError.commandFailed }
        return data
    }
}

extension AntigravityQuotaClient {
    private struct Report: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                let groups: [Group]
            }

            let name: String
            let data: Payload
        }

        struct Group: Decodable {
            let name: String
            let buckets: [Bucket]
        }

        struct Bucket: Decodable {
            let window: String
            let disabled: Bool?
            let remainingFraction: Double?
            let resetTime: String?

            var quota: CodexSnapshot.QuotaWindow? {
                guard self.disabled != true, let fraction = self.remainingFraction, (0 ... 1).contains(fraction)
                else { return nil }
                let minutes: Int
                switch self.window {
                case "weekly": minutes = 10080
                case "5h": minutes = 300
                default: return nil
                }
                return CodexSnapshot.QuotaWindow(
                    usedPercent: (1 - fraction) * 100, windowMinutes: minutes,
                    resetsAt: AntigravityQuotaClient.resetDate(self.resetTime))
            }
        }

        let status: String
        let command: Command
    }

    static func decodeGroups(_ data: Data) throws -> [Usage.Group] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let report = try decoder.decode(Report.self, from: data)
        guard report.status == "SUCCESS", report.command.name == "usage" else { throw ReportError.invalidReport }
        let groups: [Usage.Group] = report.command.data.groups.compactMap { group in
            let name = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let quotas = group.buckets.compactMap(\.quota)
            let weekly = quotas.filter { $0.windowMinutes == 10080 }.max { $0.usedPercent < $1.usedPercent }
            let session = quotas.filter { $0.windowMinutes == 300 }.max { $0.usedPercent < $1.usedPercent }
            guard !name.isEmpty, weekly != nil || session != nil else { return nil }
            let label = switch name.lowercased() {
            case "gemini models": "Gemini"
            case "claude and gpt models": "Claude / GPT"
            default: name
            }
            return Usage.Group(name: label, weekly: weekly, session: session)
        }
        guard !groups.isEmpty else { throw ReportError.invalidReport }
        return groups
    }

    private static func resetDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }
}
