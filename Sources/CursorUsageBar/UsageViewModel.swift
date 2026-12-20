import Foundation
import ServiceManagement

enum PopoverPage {
    case metrics
    case account
    case settings
}

@MainActor
final class UsageViewModel: ObservableObject {
    static let refreshIntervalKey = "refreshIntervalMinutes"
    static let dailyWarningKey = "dailyWarningThresholdUSD"
    static let mtdWarningKey = "mtdWarningThresholdUSD"

    static let availableIntervals: [(label: String, minutes: Int)] = [
        ("Every 5 min", 5),
        ("Every 15 min", 15),
        ("Every 30 min", 30),
        ("Every 60 min", 60),
        ("Manual only", 0)
    ]

    @Published var usage: DashboardUsage?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var isUnauthorized = false
    @Published var hasToken: Bool
    @Published var activePage: PopoverPage
    @Published var isPopoverOpen = false
    @Published var refreshIntervalMinutes: Int {
        didSet {
            UserDefaults.standard.set(refreshIntervalMinutes, forKey: Self.refreshIntervalKey)
            startAutoRefresh()
        }
    }
    @Published var dailyWarningInput: String {
        didSet {
            UserDefaults.standard.set(dailyWarningInput, forKey: Self.dailyWarningKey)
        }
    }
    @Published var mtdWarningInput: String {
        didSet {
            UserDefaults.standard.set(mtdWarningInput, forKey: Self.mtdWarningKey)
        }
    }
    @Published var launchAtLogin: Bool = false

    private let service = UsageService()
    private let signInController = SignInWindowController()
    private var refreshTimer: Timer?

    init() {
        let tokenExists = KeychainHelper.loadToken() != nil || CursorLocalSession.cookieValue() != nil
        self.hasToken = tokenExists
        self.activePage = tokenExists ? .metrics : .account

        if UserDefaults.standard.object(forKey: Self.refreshIntervalKey) != nil {
            self.refreshIntervalMinutes = UserDefaults.standard.integer(forKey: Self.refreshIntervalKey)
        } else {
            self.refreshIntervalMinutes = 15
        }

        if let savedDaily = UserDefaults.standard.string(forKey: Self.dailyWarningKey) {
            self.dailyWarningInput = savedDaily
        } else {
            self.dailyWarningInput = "10"
        }

        if let savedMTD = UserDefaults.standard.string(forKey: Self.mtdWarningKey) {
            self.mtdWarningInput = savedMTD
        } else {
            self.mtdWarningInput = ""
        }

        self.launchAtLogin = SMAppService.mainApp.status == .enabled

        startAutoRefresh()
        if tokenExists {
            Task { await refresh() }
        }
    }

    deinit {
        refreshTimer?.invalidate()
    }

    var dailyWarningThreshold: Double? {
        Self.parseThreshold(dailyWarningInput)
    }

    var mtdWarningThreshold: Double? {
        Self.parseThreshold(mtdWarningInput)
    }

    var isDailyWarning: Bool {
        guard let usage, let threshold = dailyWarningThreshold else { return false }
        return usage.today.costUSD >= threshold
    }

    var isMTDWarning: Bool {
        guard let usage, let threshold = mtdWarningThreshold else { return false }
        return usage.mtd.costUSD >= threshold
    }

    private static func parseThreshold(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let value = Double(cleaned), value > 0 else {
            return nil
        }
        return value
    }

    func refresh() async {
        guard !isLoading else { return }

        var candidates: [String] = []
        if let local = CursorLocalSession.cookieValue() {
            candidates.append(local)
        }
        if let saved = KeychainHelper.loadToken() {
            candidates.append(saved)
        }
        candidates = candidates.reduce(into: [String]()) { list, token in
            if !list.contains(token) {
                list.append(token)
            }
        }

        guard !candidates.isEmpty else {
            hasToken = false
            activePage = .account
            errorMessage = UsageServiceError.missingToken.localizedDescription
            return
        }

        isLoading = true
        errorMessage = nil
        isUnauthorized = false
        defer { isLoading = false }

        var lastError: Error?
        for token in candidates {
            do {
                usage = try await service.fetchUsage(sessionToken: token)
                hasToken = true
                errorMessage = nil
                isUnauthorized = false
                _ = KeychainHelper.saveToken(token)
                return
            } catch {
                lastError = error
            }
        }

        if let serviceError = lastError as? UsageServiceError, case .unauthorized = serviceError {
            isUnauthorized = true
        }
        errorMessage = lastError?.localizedDescription
    }

    func refreshIfStale(maxAge: TimeInterval = 300) async {
        guard hasToken else { return }
        if let last = usage?.lastUpdated, Date().timeIntervalSince(last) < maxAge {
            return
        }
        await refresh()
    }

    func signIn() {
        signInController.present { [weak self] token in
            self?.saveToken(token)
        }
    }

    func onPopoverOpen() {
        isPopoverOpen = true
        activePage = hasToken ? .metrics : .account
        Task { await refresh() }
    }

    func onPopoverClose() {
        isPopoverOpen = false
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            errorMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }

    func selectPage(_ page: PopoverPage) {
        activePage = page
    }

    func saveToken(_ rawToken: String) {
        if KeychainHelper.saveToken(rawToken) {
            hasToken = true
            activePage = .metrics
            errorMessage = nil
            isUnauthorized = false
            Task { await refresh() }
        } else {
            errorMessage = "Could not save token to Keychain."
        }
    }

    func signOut() {
        KeychainHelper.deleteToken()
        SignInWindowController.clearWebCookies()
        hasToken = false
        usage = nil
        errorMessage = nil
        isUnauthorized = false
        activePage = .account
    }

    private func startAutoRefresh() {
        refreshTimer?.invalidate()
        refreshTimer = nil

        guard refreshIntervalMinutes > 0 else { return }
        let seconds = TimeInterval(refreshIntervalMinutes * 60)
        refreshTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refresh()
            }
        }
    }

    static var buildTimestamp: String {
        (Bundle.main.object(forInfoDictionaryKey: "BuildTimestamp") as? String) ?? "Development"
    }

    static func formatCurrency(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "en_US")
        formatter.currencySymbol = "$"
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? String(format: "$%.2f", value)
    }

    static func formatTokens(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM tokens", Double(count) / 1_000_000.0)
        } else if count >= 1_000 {
            return String(format: "%.1fK tokens", Double(count) / 1_000.0)
        } else {
            return "\(count) tokens"
        }
    }
}
