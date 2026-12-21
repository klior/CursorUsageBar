import AppKit
import Foundation
import SwiftUI

enum WarningLevel: Int, Comparable {
    case none = 0
    case level1 = 1
    case level2 = 2

    static func < (lhs: WarningLevel, rhs: WarningLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

enum WarningColorOption: String, CaseIterable, Identifiable {
    case yellow
    case orange
    case red
    case brown
    case purple
    case blue
    case green

    var id: String { rawValue }

    var displayName: String {
        rawValue.capitalized
    }

    var swiftUIColor: Color {
        switch self {
        case .yellow: return .yellow
        case .orange: return .orange
        case .red: return .red
        case .brown: return .brown
        case .purple: return .purple
        case .blue: return .blue
        case .green: return .green
        }
    }

    var nsColor: NSColor {
        switch self {
        case .yellow: return .systemYellow
        case .orange: return .systemOrange
        case .red: return .systemRed
        case .brown: return .systemBrown
        case .purple: return .systemPurple
        case .blue: return .systemBlue
        case .green: return .systemGreen
        }
    }
}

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
    let monthlyLimitUSD: Double?
}

struct UsageSummaryResponse: Decodable {
    let individualUsage: IndividualUsageSummary?

    struct IndividualUsageSummary: Decodable {
        let overall: OverallUsageSummary?
    }

    struct OverallUsageSummary: Decodable {
        let enabled: Bool
        let used: Double?
        let limit: Double?
        let remaining: Double?

        private enum CodingKeys: String, CodingKey {
            case enabled
            case used
            case limit
            case remaining
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.enabled = (try? container.decodeIfPresent(Bool.self, forKey: .enabled)) ?? false
            self.used = container.decodeFlexibleDouble(forKey: .used)
            self.limit = container.decodeFlexibleDouble(forKey: .limit)
            self.remaining = container.decodeFlexibleDouble(forKey: .remaining)
        }
    }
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
