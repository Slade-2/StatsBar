import Foundation

/// Central price table for the cost estimate (USD per 1M tokens).
///
/// The table matches by model-name prefix, first match wins (list specific
/// families before generic ones). DeepSeek entries use DeepSeek's official
/// API prices (the current lineup is peak/valley priced), ChatGPT entries
/// OpenAI's official API prices (cache-hit price applies to cached input;
/// output covers reasoning too, which is a subset of output and never
/// priced separately). Models without a matching prefix are counted but
/// not priced.
struct TokenPricingEntry {
    let prefix: String
    /// USD per 1M tokens; for `peakValley` models these are the PEAK
    /// prices (off-peak usage bills at exactly half).
    let input: Double
    let cachedInput: Double
    let output: Double
    /// True for models on DeepSeek's current peak/valley schedule.
    var peakValley: Bool = false
}

enum TokenPricing {
    static let entries: [TokenPricingEntry] = [
        // OpenAI (USD / 1M tokens, supplied pricing checked 2026-11-18).
        // Short-context standard tier only: >272K input premiums and
        // cache-write billing are not modeled (same estimate convention).
        // GPT-6.2 rates from the official OpenAI API pricing page (checked 2026-11-18).
        TokenPricingEntry(prefix: "gpt-6.2-sol", input: 2.00, cachedInput: 0.10, output: 10.00),
        TokenPricingEntry(prefix: "gpt-6.2-astra", input: 8.00, cachedInput: 0.40, output: 40.00),
        TokenPricingEntry(prefix: "gpt-6.1-sol", input: 2.00, cachedInput: 0.10, output: 10.00),
        TokenPricingEntry(prefix: "gpt-6-astra", input: 10.00, cachedInput: 1.00, output: 50.00),
        TokenPricingEntry(prefix: "gpt-6-sol", input: 2.00, cachedInput: 0.20, output: 10.00),
        TokenPricingEntry(prefix: "gpt-6-luna", input: 0.10, cachedInput: 0.01, output: 0.50),
        TokenPricingEntry(prefix: "gpt-6", input: 2.00, cachedInput: 0.20, output: 10.00),
        // Checked OpenAI's official pricing on 2026-12-01: GPT-5.6 promotion
        // wording was removed, with no new expiration date listed.
        // Standard input/cached/output: Sol 5.00/0.50/30.00, Terra 2.00/0.20/12.00,
        // Luna 0.20/0.02/1.20. The bare gpt-5.6 alias uses Sol pricing.
        // Do not use the previous 2x estimates; the official page disproved them.
        // The official page disproved those estimates.
        // Use short-context rates for all estimates, omitting >272K input
        // premiums and cache-write billing.
        TokenPricingEntry(prefix: "gpt-5.6-sol", input: 5.00, cachedInput: 0.50, output: 30.00),
        TokenPricingEntry(prefix: "gpt-5.6-terra", input: 2.00, cachedInput: 0.20, output: 12.00),
        TokenPricingEntry(prefix: "gpt-5.6-luna", input: 0.20, cachedInput: 0.02, output: 1.20),
        TokenPricingEntry(prefix: "gpt-5.6", input: 5.00, cachedInput: 0.50, output: 30.00),
        TokenPricingEntry(prefix: "gpt-5.5", input: 5.00, cachedInput: 0.50, output: 30.00),
        TokenPricingEntry(prefix: "gpt-5.4-mini", input: 0.75, cachedInput: 0.075, output: 4.50),
        TokenPricingEntry(prefix: "gpt-5.4-nano", input: 0.20, cachedInput: 0.02, output: 1.25),
        TokenPricingEntry(prefix: "gpt-5.4", input: 2.50, cachedInput: 0.25, output: 15.00),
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
        // DeepSeek (official API pricing, verified 2026-10-10). The current
        // lineup is peak/valley priced since 2026-08-17: entries hold the
        // PEAK prices, off-peak bills at half (see isPeakTime).
        TokenPricingEntry(prefix: "deepseek-v4-pro", input: 1.32, cachedInput: 0.044, output: 3.96, peakValley: true),
        TokenPricingEntry(prefix: "deepseek-flash", input: 0.30, cachedInput: 0.006, output: 1.20, peakValley: true),
        // Legacy name: requests route to V4.1-Flash at Flash prices.
        TokenPricingEntry(prefix: "deepseek-v4-flash", input: 0.30, cachedInput: 0.006, output: 1.20, peakValley: true),
        // Retired names keep their last (V3.2, flat all-day) prices so
        // historical sessions still estimate at what they actually cost.
        TokenPricingEntry(prefix: "deepseek-chat", input: 0.28, cachedInput: 0.028, output: 0.42),
        TokenPricingEntry(prefix: "deepseek-reasoner", input: 0.28, cachedInput: 0.028, output: 0.42),
        TokenPricingEntry(prefix: "deepseek", input: 0.30, cachedInput: 0.006, output: 1.20, peakValley: true)
    ]

    static func entry(for model: String) -> TokenPricingEntry? {
        let lowered = model.lowercased()
        return entries.first { lowered.hasPrefix($0.prefix) }
    }

    /// Estimated cost in USD, nil when the model has no price entry.
    /// `date` is when the usage happened: peak/valley models are priced by
    /// the window the timestamp falls into.
    static func estimatedCost(_ counts: TokenUsageCounts, model: String, at date: Date) -> Double? {
        guard let entry = entry(for: model) else { return nil }
        let factor = entry.peakValley && !isPeakTime(date) ? 0.5 : 1.0
        let million = 1_000_000.0
        return (Double(counts.input) / million * entry.input
            + Double(counts.cached) / million * entry.cachedInput
            + Double(counts.output) / million * entry.output) * factor
    }

    /// DeepSeek peak windows: Monday-Friday 01:00-04:00 and 06:00-10:00 UTC.
    /// The official rule also excludes Chinese public holidays (usage then
    /// bills off-peak); holidays are not modeled, so holiday usage is
    /// estimated at peak prices.
    static func isPeakTime(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        guard (2...6).contains(calendar.component(.weekday, from: date)) else {
            return false
        }
        let hour = calendar.component(.hour, from: date)
        return (1..<4).contains(hour) || (6..<10).contains(hour)
    }
}
