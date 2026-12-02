import Foundation
import Testing
@testable import CodexBarCore

struct AntigravityQuotaClientTests {
    static let summary = Data("""
    {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
      {"name":"Gemini Models","buckets":[
        {"id":"gemini-5h","window":"5h","remaining_fraction":0.35,"reset_time":"2026-11-22T02:00:00Z"},
        {"window":"weekly","remaining_fraction":0},
        {"window":"weekly","disabled":true,"remaining_fraction":0.95}
      ]},
      {"name":"Claude and GPT models","buckets":[
        {"id":"3p-weekly","window":"weekly","remaining_fraction":0.79,"reset_time":"2026-11-28T01:00:00.250Z"},
        {"window":"5h"}
      ]},
      {"name":"Gemini 4 Argon","buckets":[
        {"window":"weekly","remaining_fraction":1}
      ]}
    ]}}}
    """.utf8)

    @Test
    func 子进程环境移除SSH标记并保留隔离设置() {
        let helperDirectory = URL(fileURLWithPath: "/tmp/agy-helpers", isDirectory: true)
        let environment = AntigravityQuotaClient.processEnvironment(base: [
            "SSH_CONNECTION": "connection",
            "SSH_CLIENT": "client",
            "SSH_TTY": "/dev/ttys001",
            "PATH": "/custom/bin",
            "BROWSER": "/custom/browser",
            "AGY_CLI_DISABLE_AUTO_UPDATE": "false",
            "LANG": "zh_CN.UTF-8",
        ], helperDirectory: helperDirectory)

        #expect(environment["SSH_CONNECTION"] == nil)
        #expect(environment["SSH_CLIENT"] == nil)
        #expect(environment["SSH_TTY"] == nil)
        #expect(environment["PATH"] == helperDirectory.path + ":/usr/bin:/bin:/usr/sbin:/sbin")
        #expect(environment["BROWSER"] == helperDirectory.appendingPathComponent("open").path)
        #expect(environment["AGY_CLI_DISABLE_AUTO_UPDATE"] == "true")
        #expect(environment["LANG"] == "zh_CN.UTF-8")
    }

    @Test
    func 区分真实零额度和未返回的额度() throws {
        let groups = try AntigravityQuotaClient.decodeGroups(Self.summary)
        #expect(groups.count == 3)
        #expect(groups.first?.session?.remainingPercent == 35)
        #expect(groups.first?.weekly?.remainingPercent == 0)
        #expect(groups[1].session == nil)
        #expect(groups[1].weekly?.resetsAt != nil)
        #expect(groups.last?.weekly?.remainingPercent == 100)
    }

    @Test
    func 只接受官方额度命令报告() {
        let unrelated = Data("""
        {"status":"SUCCESS","command":{"name":"other","data":{"groups":[]}}}
        """.utf8)
        #expect(throws: (any Error).self) { try AntigravityQuotaClient.decodeGroups(unrelated) }
        #expect(!AntigravityQuotaClient.supportsUsageReport(Data("1.1.10".utf8)))
        #expect(AntigravityQuotaClient.supportsUsageReport(Data("1.1.11\n".utf8)))
    }
}
