import Foundation

/// Central price table for the cost estimate (USD per 1M tokens).
///
/// The table matches by model-name prefix, longest family first. DeepSeek
/// entries use DeepSeek's official API prices, GPT entries OpenAI's official
/// API prices (cache-hit price applies to cached input; output covers
/// reasoning too, which is a subset of output and never priced separately).
/// Models without a matching prefix are counted but not priced.
struct TokenPricingEntry {
    let prefix: String
    let input: Double
    let cachedInput: Double
    let output: Double
}

enum TokenPricing {
    static let entries: [TokenPricingEntry] = [
        // OpenAI (official API pricing, USD / 1M tokens).
        TokenPricingEntry(prefix: "gpt-5-mini", input: 0.25, cachedInput: 0.025, output: 2.00),
        TokenPricingEntry(prefix: "gpt-5-nano", input: 0.05, cachedInput: 0.005, output: 0.40),
        TokenPricingEntry(prefix: "gpt-5", input: 1.25, cachedInput: 0.125, output: 10.00),
        TokenPricingEntry(prefix: "gpt-4.1-mini", input: 0.40, cachedInput: 0.10, output: 1.60),
        TokenPricingEntry(prefix: "gpt-4.1-nano", input: 0.10, cachedInput: 0.025, output: 0.40),
        TokenPricingEntry(prefix: "gpt-4.1", input: 2.00, cachedInput: 0.50, output: 8.00),
        TokenPricingEntry(prefix: "gpt-4o-mini", input: 0.15, cachedInput: 0.075, output: 0.60),
        TokenPricingEntry(prefix: "gpt-4o", input: 2.50, cachedInput: 1.25, output: 10.00),
        TokenPricingEntry(prefix: "o4-mini", input: 1.10, cachedInput: 0.275, output: 4.40),
        TokenPricingEntry(prefix: "o3-mini", input: 1.10, cachedInput: 0.55, output: 4.40),
        TokenPricingEntry(prefix: "o3", input: 2.00, cachedInput: 0.50, output: 8.00),
        TokenPricingEntry(prefix: "o1-mini", input: 1.10, cachedInput: 0.55, output: 4.40),
        TokenPricingEntry(prefix: "o1", input: 15.00, cachedInput: 7.50, output: 60.00),
        // DeepSeek (official API pricing; chat/reasoner share the V3.2 price).
        TokenPricingEntry(prefix: "deepseek-reasoner", input: 0.28, cachedInput: 0.028, output: 0.42),
        TokenPricingEntry(prefix: "deepseek", input: 0.28, cachedInput: 0.028, output: 0.42)
    ]

    static func entry(for model: String) -> TokenPricingEntry? {
        let lowered = model.lowercased()
        return entries.first { lowered.hasPrefix($0.prefix) }
    }

    /// Estimated cost in USD, nil when the model has no price entry.
    static func estimatedCost(_ counts: TokenUsageCounts, model: String) -> Double? {
        guard let entry = entry(for: model) else { return nil }
        let million = 1_000_000.0
        return Double(counts.input) / million * entry.input
            + Double(counts.cached) / million * entry.cachedInput
            + Double(counts.output) / million * entry.output
    }
}
