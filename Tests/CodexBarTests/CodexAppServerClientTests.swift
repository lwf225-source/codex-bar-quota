import Foundation
import Testing
@testable import CodexBarCore
#if canImport(Darwin)
    import Darwin
#endif

struct CodexAppServerClientTests {
    @Test
    func `启动 CLI 时使用当前支持的只读授权策略`() {
        #expect(CodexAppServerClient.appServerArguments == ["-s", "read-only", "-a", "never", "app-server"])
    }

    @Test
    func `RPC 输出保留额度并把不支持的 Token 接口视为可选`() throws {
        let output = """
        {"id":1,"result":{}}
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":4}}}}
        {"id":3,"error":{"code":-32601,"message":"Method not found"}}
        """

        let payload = try CodexAppServerClient.decodeOutput(Data(output.utf8))

        #expect(payload.tokenUsage == nil)
        let object = try #require(
            JSONSerialization.jsonObject(with: payload.rateLimits) as? [String: Any])
        #expect(object["rateLimits"] != nil)
    }

    @Test
    func `RPC 额度错误不会被静默吞掉`() {
        let output = """
        {"id":2,"error":{"message":"not signed in"}}
        """

        #expect(throws: CodexAppServerError.self) {
            _ = try CodexAppServerClient.decodeOutput(Data(output.utf8))
        }
    }

    @Test
    func `RPC 响应乱序时不会丢失提前返回的 Token 数据`() throws {
        let pipe = Pipe()
        let output = """
        {"method":"account/updated","params":{}}
        {"id":3,"result":{"summary":{"lifetimeTokens":123}}}
        {"id":2,"result":{"rateLimits":{"primary":{"usedPercent":90}}}}
        """
        try pipe.fileHandleForWriting.write(contentsOf: Data(output.utf8))
        try pipe.fileHandleForWriting.close()

        let responses = try CodexAppServerClient.readResponses(
            ids: [2, 3],
            from: JSONLineReader(handle: pipe.fileHandleForReading))

        #expect(responses[2] != nil)
        let tokenUsageData = try #require(responses[3])
        let tokenUsage = try #require(String(data: tokenUsageData, encoding: .utf8))
        #expect(tokenUsage.contains("lifetimeTokens"))
    }

    @Test
    func `RPC 管道保持打开时也会立即读取完整行`() throws {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", #"printf '{"id":1,"result":{}}\n'; sleep 1"#]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()

        let startedAt = Date()
        let line = try JSONLineReader(handle: output.fileHandleForReading).nextLine()
        let elapsed = Date().timeIntervalSince(startedAt)

        if process.isRunning {
            process.terminate()
        }
        process.waitUntilExit()
        #expect(elapsed < 0.5)
        #expect(String(data: line, encoding: .utf8) == #"{"id":1,"result":{}}"#)
    }

    @Test
    func `Codex 子进程断开输入管道时不会终止主应用`() throws {
        let pipe = Pipe()
        CodexAppServerClient.suppressBrokenPipeSignal(on: pipe.fileHandleForWriting)
        try pipe.fileHandleForReading.close()

        var didThrow = false
        do {
            try pipe.fileHandleForWriting.write(contentsOf: Data([0x0A]))
        } catch {
            didThrow = true
        }

        #expect(didThrow)
    }

    @Test
    func `忽略终止信号的 CLI 仍在超时预算内结束`() async throws {
        let executable = try Self.makeBlockingExecutable()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let client = CodexAppServerClient(
            environment: [:],
            timeout: .milliseconds(300),
            resolveExecutable: { _ in executable.path })
        let startedAt = ContinuousClock.now

        do {
            _ = try await client.fetch()
            Issue.record("阻塞 CLI 不应成功返回")
        } catch let error as CodexAppServerError {
            guard case .timedOut = error else {
                Issue.record("预期超时，实际为 \(error)")
                return
            }
        }

        #expect(startedAt.duration(to: .now) < .seconds(1))
    }

    @Test
    func `取消读取会终止阻塞的 CLI`() async throws {
        let executable = try Self.makeBlockingExecutable()
        defer { try? FileManager.default.removeItem(at: executable.deletingLastPathComponent()) }
        let client = CodexAppServerClient(
            environment: [:],
            timeout: .seconds(30),
            resolveExecutable: { _ in executable.path })
        let task = Task { try await client.fetch() }
        try await Task.sleep(for: .milliseconds(300))
        let cancelledAt = ContinuousClock.now
        task.cancel()

        do {
            _ = try await task.value
            Issue.record("取消后的读取不应成功返回")
        } catch is CancellationError {
            // Expected.
        } catch {
            Issue.record("预期取消错误，实际为 \(error)")
        }

        #expect(cancelledAt.duration(to: .now) < .seconds(1))
    }

    @Test
    func 超时会回收继承管道的后代进程() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-descendant-cli-\(UUID().uuidString)", isDirectory: true)
        let executable = directory.appendingPathComponent("codex")
        let childPIDURL = directory.appendingPathComponent("child.pid")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("""
        #!/bin/sh
        trap '' TERM
        /bin/sh -c 'trap "" TERM; while :; do :; done' &
        echo $! > "$CHILD_PID_FILE"
        while :; do :; done
        """.utf8)
            .write(to: executable, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let client = CodexAppServerClient(
            environment: ["CHILD_PID_FILE": childPIDURL.path],
            timeout: .seconds(1),
            resolveExecutable: { _ in executable.path })

        await #expect(throws: CodexAppServerError.timedOut) {
            _ = try await client.fetch()
        }

        let childPIDText = try String(contentsOf: childPIDURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let childPID = try #require(Int32(childPIDText))
        #if canImport(Darwin)
            defer { _ = Darwin.kill(childPID, SIGKILL) }
            #expect(Darwin.kill(childPID, 0) == -1)
            #expect(errno == ESRCH)
        #endif
    }

    private static func makeBlockingExecutable() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-blocking-cli-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent("codex")
        try Data("#!/bin/sh\ntrap '' TERM\nwhile :; do :; done\n".utf8)
            .write(to: executable, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        return executable
    }
}
