import Foundation

struct UsageBucket: Equatable {
    let costUSD: Double
    let eventCount: Int
    let totalTokens: Int
}

struct DashboardUsage: Equatable {
    let today: UsageBucket
    let mtd: UsageBucket
    let monthLabel: String
    let lastUpdated: Date
}

// MARK: - API Response Models

struct FilteredUsageEventsResponse: Decodable {
    let totalUsageEventsCount: Int?
    let usageEventsDisplay: [UsageEventDisplay]?

    private enum CodingKeys: String, CodingKey {
        case totalUsageEventsCount
        case usageEventsDisplay
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.totalUsageEventsCount = container.decodeFlexibleInt(forKey: .totalUsageEventsCount)
        self.usageEventsDisplay = container.decodeLossyArray(UsageEventDisplay.self, forKey: .usageEventsDisplay)
    }
}

struct UsageEventDisplay: Decodable {
    let timestamp: String?
    let model: String?
    let kind: String?
    let requestsCosts: Double?
    let usageBasedCosts: String?
    let chargedCents: Double?
    let tokenUsage: TokenUsage?

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case model
        case kind
        case requestsCosts
        case usageBasedCosts
        case chargedCents
        case tokenUsage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.timestamp = container.decodeFlexibleString(forKey: .timestamp)
        self.model = container.decodeFlexibleString(forKey: .model)
        self.kind = container.decodeFlexibleString(forKey: .kind)
        self.requestsCosts = container.decodeFlexibleDouble(forKey: .requestsCosts)
        self.usageBasedCosts = container.decodeFlexibleString(forKey: .usageBasedCosts)
        self.chargedCents = container.decodeFlexibleDouble(forKey: .chargedCents)
        self.tokenUsage = try? container.decodeIfPresent(TokenUsage.self, forKey: .tokenUsage)
    }

    var resolvedCostUSD: Double {
        if let cents = tokenUsage?.totalCents, cents > 0 {
            return cents / 100.0
        }
        if let cents = chargedCents, cents > 0 {
            return cents / 100.0
        }
        if let usageBased = usageBasedCosts {
            let cleaned = usageBased
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let value = Double(cleaned), value > 0 {
                return value
            }
        }
        if let reqCost = requestsCosts, reqCost > 0 {
            return reqCost
        }
        return 0
    }

    var resolvedTotalTokens: Int {
        guard let t = tokenUsage else { return 0 }
        return (t.inputTokens ?? 0)
            + (t.outputTokens ?? 0)
            + (t.cacheWriteTokens ?? 0)
            + (t.cacheReadTokens ?? 0)
    }
}

struct TokenUsage: Decodable {
    let inputTokens: Int?
    let outputTokens: Int?
    let cacheWriteTokens: Int?
    let cacheReadTokens: Int?
    let totalCents: Double?

    private enum CodingKeys: String, CodingKey {
        case inputTokens
        case outputTokens
        case cacheWriteTokens
        case cacheReadTokens
        case totalCents
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.inputTokens = container.decodeFlexibleInt(forKey: .inputTokens)
        self.outputTokens = container.decodeFlexibleInt(forKey: .outputTokens)
        self.cacheWriteTokens = container.decodeFlexibleInt(forKey: .cacheWriteTokens)
        self.cacheReadTokens = container.decodeFlexibleInt(forKey: .cacheReadTokens)
        self.totalCents = container.decodeFlexibleDouble(forKey: .totalCents)
    }
}

// MARK: - Flexible Decoding Helpers

private struct AnyDecodableValue: Decodable {}

private extension KeyedDecodingContainer {
    func decodeFlexibleString(forKey key: Key) -> String? {
        if let str = try? decodeIfPresent(String.self, forKey: key) {
            return str
        }
        if let intVal = try? decodeIfPresent(Int64.self, forKey: key) {
            return String(intVal)
        }
        if let doubleVal = try? decodeIfPresent(Double.self, forKey: key) {
            return String(doubleVal)
        }
        return nil
    }

    func decodeFlexibleDouble(forKey key: Key) -> Double? {
        if let doubleVal = try? decodeIfPresent(Double.self, forKey: key) {
            return doubleVal
        }
        if let intVal = try? decodeIfPresent(Int64.self, forKey: key) {
            return Double(intVal)
        }
        if let str = try? decodeIfPresent(String.self, forKey: key) {
            let cleaned = str
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return Double(cleaned)
        }
        return nil
    }

    func decodeFlexibleInt(forKey key: Key) -> Int? {
        if let intVal = try? decodeIfPresent(Int.self, forKey: key) {
            return intVal
        }
        if let doubleVal = try? decodeIfPresent(Double.self, forKey: key) {
            return Int(doubleVal)
        }
        if let str = try? decodeIfPresent(String.self, forKey: key) {
            let cleaned = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if let intVal = Int(cleaned) {
                return intVal
            }
            if let doubleVal = Double(cleaned) {
                return Int(doubleVal)
            }
        }
        return nil
    }

    func decodeLossyArray<T: Decodable>(_ type: T.Type, forKey key: Key) -> [T]? {
        guard var unkeyed = try? nestedUnkeyedContainer(forKey: key) else {
            return nil
        }
        var items: [T] = []
        while !unkeyed.isAtEnd {
            if let item = try? unkeyed.decode(T.self) {
                items.append(item)
            } else {
                _ = try? unkeyed.decode(AnyDecodableValue.self)
            }
        }
        return items
    }
}
