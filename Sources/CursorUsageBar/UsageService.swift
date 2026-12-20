import Foundation

enum UsageServiceError: LocalizedError {
    case missingToken
    case unauthorized(String)
    case httpError(Int, String)
    case decodingError(String)

    var errorDescription: String? {
        switch self {
        case .missingToken:
            return "No session token configured. Open Account to sign in."
        case .unauthorized(let reason):
            return "Session expired or invalid (\(reason)). Please sign in again."
        case .httpError(let code, let body):
            let snippet = body.prefix(120)
            return "HTTP \(code): \(snippet)"
        case .decodingError(let details):
            return "Failed to parse Cursor usage response: \(details)"
        }
    }
}

struct UsageService {
    private let endpoint = URL(string: "https://cursor.com/api/dashboard/get-filtered-usage-events")!
    private let pageSize = 100
    private let maxPages = 25

    /// Dedicated session with no cookie storage, so server responses can't inject cookies
    /// that override the manual `WorkosCursorSessionToken` header.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config)
    }()

    func validateToken(_ sessionToken: String) async -> Bool {
        let (todayStart, todayEnd) = Calendar.current.epochRangeForToday()
        do {
            _ = try await fetchPage(
                startMs: todayStart,
                endMs: todayEnd,
                page: 1,
                pageSizeOverride: 1,
                token: sessionToken
            )
            return true
        } catch {
            return false
        }
    }

    func fetchUsage(sessionToken: String) async throws -> DashboardUsage {
        let calendar = Calendar.current
        let now = Date()

        let (todayStart, todayEnd) = calendar.epochRangeForToday(now: now)
        let (mtdStart, mtdEnd) = calendar.epochRangeForMTD(now: now)

        async let todayBucket = fetchBucket(startMs: todayStart, endMs: todayEnd, token: sessionToken)
        async let mtdBucket = fetchBucket(startMs: mtdStart, endMs: mtdEnd, token: sessionToken)

        let formatter = DateFormatter()
        formatter.dateFormat = "MMM"
        let monthLabel = formatter.string(from: now)

        return try await DashboardUsage(
            today: todayBucket,
            mtd: mtdBucket,
            monthLabel: monthLabel,
            lastUpdated: now
        )
    }

    private func fetchBucket(startMs: Int64, endMs: Int64, token: String) async throws -> UsageBucket {
        var totalCost = 0.0
        var totalTokens = 0
        var totalCount = 0
        var page = 1

        while page <= maxPages {
            let response = try await fetchPage(
                startMs: startMs,
                endMs: endMs,
                page: page,
                token: token
            )

            let events = response.usageEventsDisplay ?? []
            if page == 1 {
                totalCount = response.totalUsageEventsCount ?? events.count
            }

            for event in events {
                totalCost += event.resolvedCostUSD
                totalTokens += event.resolvedTotalTokens
            }

            if events.count < pageSize || (page * pageSize) >= totalCount {
                break
            }
            page += 1
        }

        return UsageBucket(
            costUSD: totalCost,
            eventCount: totalCount,
            totalTokens: totalTokens
        )
    }

    private func fetchPage(
        startMs: Int64,
        endMs: Int64,
        page: Int,
        pageSizeOverride: Int? = nil,
        token: String
    ) async throws -> FilteredUsageEventsResponse {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://cursor.com", forHTTPHeaderField: "Origin")
        request.setValue("https://cursor.com/dashboard?tab=usage", forHTTPHeaderField: "Referer")
        request.setValue(SignInWindowController.safariUserAgent, forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        let cookie = SessionCookie.dashboardValue(from: token) ?? token
        request.setValue("WorkosCursorSessionToken=\(cookie)", forHTTPHeaderField: "Cookie")

        let payload: [String: Any] = [
            "teamId": 0,
            "startDate": startMs,
            "endDate": endMs,
            "page": page,
            "pageSize": pageSizeOverride ?? pageSize
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await Self.session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UsageServiceError.httpError(-1, "Invalid server response")
        }

        if http.statusCode == 401 || http.statusCode == 403 {
            throw UsageServiceError.unauthorized("HTTP \(http.statusCode)")
        }

        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw UsageServiceError.httpError(http.statusCode, body)
        }

        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        let trimmedPrefix = String(data: data.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if contentType.contains("text/html") || trimmedPrefix.hasPrefix("<") {
            throw UsageServiceError.unauthorized("HTTP \(http.statusCode), HTML response")
        }

        do {
            return try JSONDecoder().decode(FilteredUsageEventsResponse.self, from: data)
        } catch {
            let preview = String(data: data.prefix(160), encoding: .utf8) ?? "<binary>"
            throw UsageServiceError.decodingError("\(error) | body: \(preview)")
        }
    }
}

// MARK: - Calendar Helpers

extension Calendar {
    func epochRangeForToday(now: Date = Date()) -> (Int64, Int64) {
        let start = startOfDay(for: now)
        return (
            Int64(start.timeIntervalSince1970 * 1000),
            Int64(now.timeIntervalSince1970 * 1000)
        )
    }

    /// Month-to-date: 1st day of the current month at 00:00:00 local time through `now` (inclusive of today).
    func epochRangeForMTD(now: Date = Date()) -> (Int64, Int64) {
        let comps = dateComponents([.year, .month], from: now)
        let start = date(from: comps) ?? startOfDay(for: now)
        return (
            Int64(start.timeIntervalSince1970 * 1000),
            Int64(now.timeIntervalSince1970 * 1000)
        )
    }
}
