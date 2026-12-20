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
    private let eventsEndpoint = URL(string: "https://cursor.com/api/dashboard/get-filtered-usage-events")!
    private let teamsEndpoint = URL(string: "https://cursor.com/api/dashboard/teams")!
    private let pageSize = 100
    private let maxPages = 100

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
        let (todayStart, todayEnd) = Calendar.utc.epochRangeForToday()
        do {
            _ = try await fetchPage(
                startMs: todayStart,
                endMs: todayEnd,
                page: 1,
                teamId: nil,
                token: sessionToken
            )
            return true
        } catch {
            return false
        }
    }

    func fetchUsage(sessionToken: String) async throws -> DashboardUsage {
        let now = Date()
        let utc = Calendar.utc
        let teamId = await fetchTeamId(token: sessionToken)

        let (todayStart, todayEnd) = utc.epochRangeForToday(now: now)
        let (mtdStart, mtdEnd) = utc.epochRangeForMTD(now: now)

        async let todayResult = fetchBucket(startMs: todayStart, endMs: todayEnd, teamId: teamId, token: sessionToken)
        async let mtdResult = fetchBucket(startMs: mtdStart, endMs: mtdEnd, teamId: teamId, token: sessionToken)

        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "MMM"
        let monthLabel = formatter.string(from: now)

        let (today, todayIncomplete) = try await todayResult
        let (mtd, mtdIncomplete) = try await mtdResult

        return DashboardUsage(
            today: today,
            mtd: mtd,
            monthLabel: monthLabel,
            lastUpdated: now,
            isIncomplete: todayIncomplete || mtdIncomplete
        )
    }

    /// Pages until every event in the range is loaded. A short page or a repeated page stops the loop.
    private func fetchBucket(
        startMs: Int64,
        endMs: Int64,
        teamId: Int?,
        token: String
    ) async throws -> (UsageBucket, Bool) {
        var costCents = 0.0
        var tokens = 0
        var seenIds = Set<String>()
        var collected = 0
        var totalCount = 0
        var page = 1

        while page <= maxPages {
            let response = try await fetchPage(
                startMs: startMs,
                endMs: endMs,
                page: page,
                teamId: teamId,
                token: token
            )
            if page == 1 {
                totalCount = response.totalUsageEventsCount ?? 0
            }

            let events = response.usageEventsDisplay ?? []
            if events.isEmpty { break }

            var newEvents = 0
            for event in events {
                if let id = event.usageEventId {
                    if seenIds.contains(id) { continue }
                    seenIds.insert(id)
                }
                newEvents += 1
                costCents += event.chargedCents
                tokens += event.tokenUsage?.total ?? 0
            }

            collected += newEvents
            if newEvents == 0 { break }
            if (totalCount > 0 && collected >= totalCount) || events.count < pageSize { break }
            page += 1
        }

        let incomplete = totalCount > 0 && collected < totalCount
        let bucket = UsageBucket(
            costUSD: costCents / 100.0,
            eventCount: collected,
            totalTokens: tokens
        )
        return (bucket, incomplete)
    }

    private func fetchTeamId(token: String) async -> Int? {
        var request = URLRequest(url: teamsEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.httpBody = Data("{}".utf8)
        applyHeaders(&request, token: token)

        guard let (data, response) = try? await Self.session.data(for: request),
              (try? validateHTTP(data: data, response: response)) != nil,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let teams = json["teams"] as? [[String: Any]] else {
            return nil
        }
        for team in teams {
            if let id = team["id"] as? Int { return id }
            if let id = team["id"] as? Double { return Int(id) }
            if let id = team["id"] as? String, let value = Int(id) { return value }
        }
        return nil
    }

    private func fetchPage(
        startMs: Int64,
        endMs: Int64,
        page: Int,
        teamId: Int?,
        token: String
    ) async throws -> FilteredUsageEventsResponse {
        var request = URLRequest(url: eventsEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        applyHeaders(&request, token: token)

        var payload: [String: Any] = [
            "startDate": String(startMs),
            "endDate": String(endMs),
            "page": page,
            "pageSize": pageSize
        ]
        if let teamId {
            payload["teamId"] = teamId
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await Self.session.data(for: request)
        try validateHTTP(data: data, response: response)

        do {
            return try JSONDecoder().decode(FilteredUsageEventsResponse.self, from: data)
        } catch {
            let preview = String(data: data.prefix(160), encoding: .utf8) ?? "<binary>"
            throw UsageServiceError.decodingError("\(error) | body: \(preview)")
        }
    }

    private func applyHeaders(_ request: inout URLRequest, token: String) {
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://cursor.com", forHTTPHeaderField: "Origin")
        request.setValue("https://cursor.com/dashboard?tab=usage", forHTTPHeaderField: "Referer")
        request.setValue(SignInWindowController.safariUserAgent, forHTTPHeaderField: "User-Agent")
        request.httpShouldHandleCookies = false
        let cookie = SessionCookie.dashboardValue(from: token) ?? token
        request.setValue("WorkosCursorSessionToken=\(cookie)", forHTTPHeaderField: "Cookie")
    }

    private func validateHTTP(data: Data, response: URLResponse) throws {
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
    }
}

// MARK: - UTC Calendar Helpers (matches Cursor web dashboard UTC date range)

extension Calendar {
    static var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return cal
    }

    func epochRangeForToday(now: Date = Date()) -> (Int64, Int64) {
        let start = startOfDay(for: now)
        let end = start.addingTimeInterval(86_400) - 0.001
        return (
            Int64(start.timeIntervalSince1970 * 1000),
            Int64(end.timeIntervalSince1970 * 1000)
        )
    }

    /// Month-to-date: 1st of the month 00:00:00 UTC through the end of today UTC.
    func epochRangeForMTD(now: Date = Date()) -> (Int64, Int64) {
        let comps = dateComponents([.year, .month], from: now)
        let start = date(from: comps) ?? startOfDay(for: now)
        let end = startOfDay(for: now).addingTimeInterval(86_400) - 0.001
        return (
            Int64(start.timeIntervalSince1970 * 1000),
            Int64(end.timeIntervalSince1970 * 1000)
        )
    }
}
