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
