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
    private let summaryEndpoint = URL(string: "https://cursor.com/api/usage-summary")!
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

        async let todayResult = fetchBucket(label: "today", startMs: todayStart, endMs: todayEnd, teamId: teamId, token: sessionToken)
        async let mtdResult = fetchBucket(label: "mtd", startMs: mtdStart, endMs: mtdEnd, teamId: teamId, token: sessionToken)
        async let monthlyLimitUSD = fetchMonthlyLimitUSD(teamId: teamId, token: sessionToken)

        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "MMM"
        let monthLabel = formatter.string(from: now)

        let (today, todayIncomplete) = try await todayResult
        let (mtd, mtdIncomplete) = try await mtdResult
        let limitUSD = await monthlyLimitUSD

        return DashboardUsage(
            today: today,
            mtd: mtd,
            monthLabel: monthLabel,
            lastUpdated: now,
            isIncomplete: todayIncomplete || mtdIncomplete,
            monthlyLimitUSD: limitUSD
        )
    }

    /// Pages until every event in the range is loaded. An empty or repeated page stops the loop.
    private func fetchBucket(
        label: String,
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
        var duplicatesSkipped = 0
        var pagesLoaded = 0
        var lastPageCount = 0
        var stopReason = "maxPages"
        var page = 1

        while page <= maxPages {
            let response = try await fetchPage(
                startMs: startMs,
                endMs: endMs,
                page: page,
                teamId: teamId,
                token: token
            )
            pagesLoaded += 1
            if page == 1 {
                totalCount = response.totalUsageEventsCount ?? 0
            }

            let events = response.usageEventsDisplay ?? []
            lastPageCount = events.count
            if events.isEmpty {
                stopReason = "emptyPage"
                break
            }

            var newEvents = 0
            for event in events {
                if let id = event.usageEventId {
                    if seenIds.contains(id) {
                        duplicatesSkipped += 1
                        continue
                    }
                    seenIds.insert(id)
                }
                newEvents += 1
                costCents += event.chargedCents
                tokens += event.tokenUsage?.total ?? 0
            }

            collected += newEvents
            if newEvents == 0 {
                stopReason = "allDuplicates"
                break
            }
            if totalCount > 0 && collected >= totalCount {
                stopReason = "reachedTotal"
                break
            }
            if totalCount == 0 && events.count < pageSize {
                stopReason = "shortPage"
                break
            }
            page += 1
        }

        let incomplete = totalCount > 0 && collected < totalCount
        if incomplete {
            AppLogger.error(
                "UsageService.fetchBucket",
                "Incomplete \(label) usage: collected=\(collected), totalCount=\(totalCount), pagesLoaded=\(pagesLoaded), lastPageCount=\(lastPageCount), duplicatesSkipped=\(duplicatesSkipped), stopReason=\(stopReason)"
            )
        }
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

        do {
            let (data, response) = try await Self.session.data(for: request)
            try validateHTTP(data: data, response: response, context: "teams")
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let teams = json["teams"] as? [[String: Any]] else {
                return nil
            }
            for team in teams {
                if let id = team["id"] as? Int { return id }
                if let id = team["id"] as? Double { return Int(id) }
                if let id = team["id"] as? String, let value = Int(id) { return value }
            }
            return nil
        } catch {
            AppLogger.error("UsageService.fetchTeamId", "Failed to fetch teamId: \(error.localizedDescription)")
            return nil
        }
    }

    private func fetchMonthlyLimitUSD(teamId: Int?, token: String) async -> Double? {
        var components = URLComponents(url: summaryEndpoint, resolvingAgainstBaseURL: false)
        if let teamId {
            components?.queryItems = [URLQueryItem(name: "teamId", value: String(teamId))]
        }
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        applyHeaders(&request, token: token)

        do {
            let (data, response) = try await Self.session.data(for: request)
            try validateHTTP(data: data, response: response, context: "usage-summary")
            let decoded = try JSONDecoder().decode(UsageSummaryResponse.self, from: data)
            guard let overall = decoded.individualUsage?.overall,
                  overall.enabled,
                  let limitCents = overall.limit,
                  limitCents > 0 else {
                return nil
            }
            return limitCents / 100.0
        } catch {
            AppLogger.error("UsageService.fetchMonthlyLimitUSD", "Failed to fetch monthly limit: \(error.localizedDescription)")
            return nil
        }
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

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Self.session.data(for: request)
        } catch {
            AppLogger.error(
                "UsageService.fetchPage",
                "Network error (page=\(page), teamId=\(teamId.map(String.init) ?? "nil")): \(error.localizedDescription)"
            )
            throw error
        }

        try validateHTTP(data: data, response: response, context: "events page=\(page) teamId=\(teamId.map(String.init) ?? "nil")")

        do {
            return try JSONDecoder().decode(FilteredUsageEventsResponse.self, from: data)
        } catch {
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? -1
            let contentType = http?.value(forHTTPHeaderField: "Content-Type") ?? "<none>"
            let preview = String(data: data.prefix(400), encoding: .utf8) ?? "<binary \(data.count) bytes>"
            AppLogger.error(
                "UsageService.fetchPage",
                "Decoding error (page=\(page), teamId=\(teamId.map(String.init) ?? "nil"), status=\(status), contentType=\(contentType), bytes=\(data.count)): \(error) | body: \(preview)"
            )
            let shortPreview = String(data: data.prefix(160), encoding: .utf8) ?? "<binary>"
            throw UsageServiceError.decodingError("\(error) | body: \(shortPreview)")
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

    private func validateHTTP(data: Data, response: URLResponse, context: String) throws {
        guard let http = response as? HTTPURLResponse else {
            AppLogger.error("UsageService.validateHTTP", "[\(context)] Non-HTTP response")
            throw UsageServiceError.httpError(-1, "Invalid server response")
        }
        let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""
        if http.statusCode == 401 || http.statusCode == 403 {
            let preview = String(data: data.prefix(300), encoding: .utf8) ?? "<binary>"
            AppLogger.error("UsageService.validateHTTP", "[\(context)] Unauthorized HTTP \(http.statusCode) (contentType=\(contentType)): \(preview)")
            throw UsageServiceError.unauthorized("HTTP \(http.statusCode)")
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            AppLogger.error("UsageService.validateHTTP", "[\(context)] HTTP \(http.statusCode) (contentType=\(contentType)): \(body.prefix(400))")
            throw UsageServiceError.httpError(http.statusCode, body)
        }
        let trimmedPrefix = String(data: data.prefix(64), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if contentType.contains("text/html") || trimmedPrefix.hasPrefix("<") {
            let preview = String(data: data.prefix(300), encoding: .utf8) ?? "<binary>"
            AppLogger.error("UsageService.validateHTTP", "[\(context)] HTML response on HTTP \(http.statusCode) (contentType=\(contentType)): \(preview)")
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
