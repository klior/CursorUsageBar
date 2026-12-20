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
    let isIncomplete: Bool
}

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
    let usageEventId: String?
    let chargedCents: Double
    let tokenUsage: EventTokenUsage?

    private enum CodingKeys: String, CodingKey {
        case usageEventId
        case chargedCents
        case tokenUsage
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.usageEventId = container.decodeFlexibleString(forKey: .usageEventId)
        self.chargedCents = container.decodeFlexibleDouble(forKey: .chargedCents) ?? 0
        self.tokenUsage = try? container.decodeIfPresent(EventTokenUsage.self, forKey: .tokenUsage)
    }
}

struct EventTokenUsage: Decodable {
    let inputTokens: Int
    let outputTokens: Int
    let cacheWriteTokens: Int
    let cacheReadTokens: Int

    private enum CodingKeys: String, CodingKey {
        case inputTokens
        case outputTokens
        case cacheWriteTokens
        case cacheReadTokens
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.inputTokens = container.decodeFlexibleInt(forKey: .inputTokens) ?? 0
        self.outputTokens = container.decodeFlexibleInt(forKey: .outputTokens) ?? 0
        self.cacheWriteTokens = container.decodeFlexibleInt(forKey: .cacheWriteTokens) ?? 0
        self.cacheReadTokens = container.decodeFlexibleInt(forKey: .cacheReadTokens) ?? 0
    }

    var total: Int {
        inputTokens + outputTokens + cacheWriteTokens + cacheReadTokens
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
