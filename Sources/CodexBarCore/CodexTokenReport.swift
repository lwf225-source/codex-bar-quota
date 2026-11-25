import Foundation

/// The local scanner only needs daily token totals. Cost, pricing, project and model
/// breakdowns deliberately stay out of the widget's data model.
struct CodexTokenDailyReport {
    struct Entry: Equatable {
        let date: String
        let inputTokens: Int
        let cachedInputTokens: Int
        let outputTokens: Int

        var totalTokens: Int {
            self.inputTokens + self.outputTokens
        }
    }

    let data: [Entry]
}
