import Foundation
import Testing
@testable import CodexBarCore

struct CodexResetCreditsClientTests {
    @Test
    func 从Codex认证文件读取重置次数请求所需字段() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("codex-reset-auth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let auth = """
        {
          "tokens": {
            "access_token": "test-token",
            "account_id": "account-123"
          }
        }
        """
        try Data(auth.utf8).write(to: root.appendingPathComponent("auth.json"))

        let loadedCredentials = try CodexResetCreditsClient.credentials(
            environment: ["CODEX_HOME": root.path])
        let credentials = try #require(loadedCredentials)

        #expect(credentials.accessToken == "test-token")
        #expect(credentials.accountID == "account-123")
    }

    @Test
    func 重置次数请求保持只读并解析可用数量() async throws {
        let client = CodexResetCreditsClient(
            environment: [:],
            timeout: 4,
            loadCredentials: { _ in
                CodexResetCreditsClient.Credentials(
                    accessToken: "test-token",
                    accountID: "account-123")
            },
            loadResponse: { request in
                #expect(request.url?.absoluteString ==
                    "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")
                #expect(request.httpMethod == "GET")
                #expect(request.timeoutInterval == 4)
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
                #expect(request.value(forHTTPHeaderField: "ChatGPT-Account-ID") == "account-123")
                #expect(request.value(forHTTPHeaderField: "OpenAI-Beta") == "codex-1")
                return CodexResetCreditsClient.HTTPResponse(
                    data: Data(#"{"available_count":3,"credits":[]}"#.utf8),
                    statusCode: 200)
            })

        #expect(try await client.fetchAvailableCount() == 3)
    }

    @Test
    func 无认证文件时不请求重置次数() async throws {
        let client = CodexResetCreditsClient(
            environment: [:],
            timeout: 4,
            loadCredentials: { _ in nil },
            loadResponse: { _ in
                Issue.record("没有认证信息时不应发起网络请求")
                return CodexResetCreditsClient.HTTPResponse(data: Data(), statusCode: 500)
            })

        #expect(try await client.fetchAvailableCount() == nil)
    }

    @Test
    func 拒绝负数重置次数() {
        #expect(throws: CodexResetCreditsError.self) {
            _ = try CodexResetCreditsClient.availableCount(
                from: Data(#"{"available_count":-1}"#.utf8))
        }
    }
}
