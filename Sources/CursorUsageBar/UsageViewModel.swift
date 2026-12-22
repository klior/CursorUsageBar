import Foundation
import ServiceManagement

enum PopoverPage {
    case metrics
    case account
    case settings
    case about
}

enum ThresholdUnit: String {
    case dollar
    case percent
}

enum ThresholdSlot: String, CaseIterable {
    case l1Daily
    case l1MTD
    case l2Daily
    case l2MTD

    var defaultPercent: String {
        switch self {
        case .l1Daily: return "4"
        case .l1MTD: return "80"
        case .l2Daily: return "5"
        case .l2MTD: return "90"
        }
    }

    var dollarKey: String { "threshold_\(rawValue)_dollar" }
    var percentKey: String { "threshold_\(rawValue)_percent" }
    var unitKey: String { "threshold_\(rawValue)_unit" }
}

@MainActor
final class UsageViewModel: ObservableObject {
    static let refreshIntervalKey = "refreshIntervalMinutes"
    static let menuBarMinimizedKey = "isMenuBarMinimized"
    static let level1ColorKey = "warningLevel1Color"
    static let level2ColorKey = "warningLevel2Color"

    static let availableIntervals: [(label: String, minutes: Int)] = [
        ("Every 5 min", 5),
        ("Every 15 min", 15),
        ("Every 30 min", 30),
        ("Every 60 min", 60),
        ("Manual only", 0)
    ]

    @Published var usage: DashboardUsage? {
        didSet {
            recalculateThresholdsForMonthlyLimit()
        }
    }
    @Published var isLoading = false
    @Published var isSilentSigningIn = false
    @Published var errorMessage: String?
    @Published var isUnauthorized = false
    @Published var hasToken: Bool
    @Published var activePage: PopoverPage
    @Published var isPopoverOpen = false
    @Published var isMenuBarMinimized: Bool {
        didSet {
            UserDefaults.standard.set(isMenuBarMinimized, forKey: Self.menuBarMinimizedKey)
        }
    }
    @Published var refreshIntervalMinutes: Int {
        didSet {
            UserDefaults.standard.set(refreshIntervalMinutes, forKey: Self.refreshIntervalKey)
            startAutoRefresh()
        }
    }
    @Published var level1Color: WarningColorOption {
        didSet {
            UserDefaults.standard.set(level1Color.rawValue, forKey: Self.level1ColorKey)
        }
    }
    @Published var level2Color: WarningColorOption {
        didSet {
            UserDefaults.standard.set(level2Color.rawValue, forKey: Self.level2ColorKey)
        }
    }

    @Published var thresholdDollarText: [ThresholdSlot: String] = [:]
    @Published var thresholdPercentText: [ThresholdSlot: String] = [:]
    private var thresholdSourceUnit: [ThresholdSlot: ThresholdUnit] = [:]

    @Published var launchAtLogin: Bool = false

    private let service = UsageService()
    private let signInController = SignInWindowController()
    private var refreshTimer: Timer?
    private var didAttemptSilentSignIn = false

    init() {
        let tokenExists = KeychainHelper.loadToken() != nil || CursorLocalSession.cookieValue() != nil
        self.hasToken = tokenExists
        self.activePage = tokenExists ? .metrics : .account
        self.isMenuBarMinimized = UserDefaults.standard.bool(forKey: Self.menuBarMinimizedKey)

        if UserDefaults.standard.object(forKey: Self.refreshIntervalKey) != nil {
            self.refreshIntervalMinutes = UserDefaults.standard.integer(forKey: Self.refreshIntervalKey)
        } else {
            self.refreshIntervalMinutes = 15
        }

        if let raw = UserDefaults.standard.string(forKey: Self.level1ColorKey),
           let saved = WarningColorOption(rawValue: raw) {
            self.level1Color = saved
        } else {
            self.level1Color = .orange
        }

        if let raw = UserDefaults.standard.string(forKey: Self.level2ColorKey),
           let saved = WarningColorOption(rawValue: raw) {
            self.level2Color = saved
        } else {
            self.level2Color = .red
        }

        for slot in ThresholdSlot.allCases {
            if let savedPercent = UserDefaults.standard.string(forKey: slot.percentKey),
               let savedDollar = UserDefaults.standard.string(forKey: slot.dollarKey) {
                self.thresholdPercentText[slot] = savedPercent
                self.thresholdDollarText[slot] = savedDollar
                let unitRaw = UserDefaults.standard.string(forKey: slot.unitKey) ?? ThresholdUnit.percent.rawValue
                self.thresholdSourceUnit[slot] = ThresholdUnit(rawValue: unitRaw) ?? .percent
            } else {
                self.thresholdPercentText[slot] = slot.defaultPercent
                self.thresholdDollarText[slot] = ""
                self.thresholdSourceUnit[slot] = .percent
                Self.persistThreshold(slot: slot, dollar: "", percent: slot.defaultPercent, unit: .percent)
            }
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

    var monthlyLimitUSD: Double? {
        guard let limit = usage?.monthlyLimitUSD, limit > 0 else { return nil }
        return limit
    }

    var dailyLimitPercentLabel: String? {
        guard let usage, let limit = monthlyLimitUSD else { return nil }
        let pct = (usage.today.costUSD / limit) * 100.0
        return "\(Self.formatOneDecimal(pct))%"
    }

    var mtdLimitPercentLabel: String? {
        guard let usage, let limit = monthlyLimitUSD else { return nil }
        let pct = (usage.mtd.costUSD / limit) * 100.0
        return "\(Self.formatOneDecimal(pct))%"
    }

    var dailyWarningLevel: WarningLevel {
        guard let cost = usage?.today.costUSD else { return .none }
        return evaluateWarningLevel(costUSD: cost, level1Slot: .l1Daily, level2Slot: .l2Daily)
    }

    var mtdWarningLevel: WarningLevel {
        guard let cost = usage?.mtd.costUSD else { return .none }
        return evaluateWarningLevel(costUSD: cost, level1Slot: .l1MTD, level2Slot: .l2MTD)
    }

    func warningColor(for level: WarningLevel) -> WarningColorOption? {
        switch level {
        case .none: return nil
        case .level1: return level1Color
        case .level2: return level2Color
        }
    }

    func dollarText(for slot: ThresholdSlot) -> String {
        thresholdDollarText[slot] ?? ""
    }

    func percentText(for slot: ThresholdSlot) -> String {
        thresholdPercentText[slot] ?? ""
    }

    func updateThresholdDollar(_ newValue: String, for slot: ThresholdSlot) {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        thresholdDollarText[slot] = newValue
        thresholdSourceUnit[slot] = .dollar

        let computedPercent: String
        if trimmed.isEmpty {
            computedPercent = ""
        } else if let dollars = Self.parseThreshold(newValue), let limit = monthlyLimitUSD {
            let pct = (dollars / limit) * 100.0
            computedPercent = Self.formatOneDecimal(pct)
        } else {
            computedPercent = thresholdPercentText[slot] ?? ""
        }
        thresholdPercentText[slot] = computedPercent
        Self.persistThreshold(slot: slot, dollar: newValue, percent: computedPercent, unit: .dollar)
    }

    func updateThresholdPercent(_ newValue: String, for slot: ThresholdSlot) {
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        thresholdPercentText[slot] = newValue
        thresholdSourceUnit[slot] = .percent

        let computedDollar: String
        if trimmed.isEmpty {
            computedDollar = ""
        } else if let pct = Self.parseThreshold(newValue), let limit = monthlyLimitUSD {
            let dollars = (pct / 100.0) * limit
            computedDollar = Self.formatOneDecimal(dollars)
        } else {
            computedDollar = thresholdDollarText[slot] ?? ""
        }
        thresholdDollarText[slot] = computedDollar
        Self.persistThreshold(slot: slot, dollar: computedDollar, percent: newValue, unit: .percent)
    }

    private func recalculateThresholdsForMonthlyLimit() {
        guard let limit = monthlyLimitUSD else { return }
        for slot in ThresholdSlot.allCases {
            let unit = thresholdSourceUnit[slot] ?? .percent
            switch unit {
            case .percent:
                let pctText = thresholdPercentText[slot] ?? ""
                if pctText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    thresholdDollarText[slot] = ""
                    Self.persistThreshold(slot: slot, dollar: "", percent: "", unit: .percent)
                } else if let pct = Self.parseThreshold(pctText) {
                    let dollars = Self.formatOneDecimal((pct / 100.0) * limit)
                    thresholdDollarText[slot] = dollars
                    Self.persistThreshold(slot: slot, dollar: dollars, percent: pctText, unit: .percent)
                }
            case .dollar:
                let dollarText = thresholdDollarText[slot] ?? ""
                if dollarText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    thresholdPercentText[slot] = ""
                    Self.persistThreshold(slot: slot, dollar: "", percent: "", unit: .dollar)
                } else if let dollars = Self.parseThreshold(dollarText) {
                    let pct = Self.formatOneDecimal((dollars / limit) * 100.0)
                    thresholdPercentText[slot] = pct
                    Self.persistThreshold(slot: slot, dollar: dollarText, percent: pct, unit: .dollar)
                }
            }
        }
    }

    private func evaluateWarningLevel(
        costUSD: Double,
        level1Slot: ThresholdSlot,
        level2Slot: ThresholdSlot
    ) -> WarningLevel {
        if exceedsThreshold(costUSD: costUSD, slot: level2Slot) {
            return .level2
        }
        if exceedsThreshold(costUSD: costUSD, slot: level1Slot) {
            return .level1
        }
        return .none
    }

    private func exceedsThreshold(costUSD: Double, slot: ThresholdSlot) -> Bool {
        let unit = thresholdSourceUnit[slot] ?? .percent
        switch unit {
        case .percent:
            if let thresholdPct = Self.parseThreshold(thresholdPercentText[slot] ?? ""),
               let limit = monthlyLimitUSD {
                let displayedPct = (((costUSD / limit) * 100.0) * 10.0).rounded() / 10.0
                let targetPct = (thresholdPct * 10.0).rounded() / 10.0
                return displayedPct >= targetPct
            }
            if let thresholdDollars = Self.parseThreshold(thresholdDollarText[slot] ?? "") {
                let displayedCost = (costUSD * 100.0).rounded() / 100.0
                let targetDollars = (thresholdDollars * 100.0).rounded() / 100.0
                return displayedCost >= targetDollars
            }
            return false
        case .dollar:
            if let thresholdDollars = Self.parseThreshold(thresholdDollarText[slot] ?? "") {
                let displayedCost = (costUSD * 100.0).rounded() / 100.0
                let targetDollars = (thresholdDollars * 100.0).rounded() / 100.0
                return displayedCost >= targetDollars
            }
            if let thresholdPct = Self.parseThreshold(thresholdPercentText[slot] ?? ""),
               let limit = monthlyLimitUSD {
                let displayedPct = (((costUSD / limit) * 100.0) * 10.0).rounded() / 10.0
                let targetPct = (thresholdPct * 10.0).rounded() / 10.0
                return displayedPct >= targetPct
            }
            return false
        }
    }

    private static func persistThreshold(slot: ThresholdSlot, dollar: String, percent: String, unit: ThresholdUnit) {
        UserDefaults.standard.set(dollar, forKey: slot.dollarKey)
        UserDefaults.standard.set(percent, forKey: slot.percentKey)
        UserDefaults.standard.set(unit.rawValue, forKey: slot.unitKey)
    }

    private static func parseThreshold(_ raw: String) -> Double? {
        let cleaned = raw
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let value = Double(cleaned), value > 0 else {
            return nil
        }
        return value
    }

    static func formatOneDecimal(_ value: Double) -> String {
        let rounded = (value * 10.0).rounded() / 10.0
        if rounded.truncatingRemainder(dividingBy: 1.0) == 0 {
            return String(format: "%.0f", rounded)
        }
        return String(format: "%.1f", rounded)
    }

    func refresh() async {
        guard !isLoading, !isSilentSigningIn else { return }

        var candidates: [(source: String, token: String)] = []
        if let local = CursorLocalSession.cookieValue() {
            candidates.append(("local", local))
        }
        if let saved = KeychainHelper.loadToken() {
            if !candidates.contains(where: { $0.token == saved }) {
                candidates.append(("keychain", saved))
            }
        }

        guard !candidates.isEmpty else {
            hasToken = false
            activePage = .account
            errorMessage = UsageServiceError.missingToken.localizedDescription
            AppLogger.error("UsageViewModel.refresh", "No session token available")
            return
        }

        isLoading = true
        errorMessage = nil
        isUnauthorized = false

        var lastError: Error?
        for candidate in candidates {
            do {
                usage = try await service.fetchUsage(sessionToken: candidate.token)
                hasToken = true
                errorMessage = nil
                isUnauthorized = false
                didAttemptSilentSignIn = false
                _ = KeychainHelper.saveToken(candidate.token)
                isLoading = false
                return
            } catch {
                AppLogger.error("UsageViewModel.refresh", "Fetch failed using \(candidate.source) token: \(error.localizedDescription)")
                lastError = error
            }
        }

        isLoading = false

        if let serviceError = lastError as? UsageServiceError, case .unauthorized = serviceError {
            if !didAttemptSilentSignIn {
                didAttemptSilentSignIn = true
                isSilentSigningIn = true
                AppLogger.info("UsageViewModel.refresh", "Attempting one-time silent sign-in")
                let token = await signInController.attemptSilentSignIn()
                isSilentSigningIn = false

                if let token {
                    AppLogger.info("UsageViewModel.refresh", "Silent sign-in succeeded; continuing usage fetch")
                    _ = KeychainHelper.saveToken(token)
                    hasToken = true
                    errorMessage = nil
                    isUnauthorized = false
                    await fetchWithToken(token)
                    return
                } else {
                    AppLogger.error("UsageViewModel.refresh", "Silent sign-in failed or timed out")
                }
            }
            isUnauthorized = true
        }
        errorMessage = lastError?.localizedDescription
        if let msg = errorMessage {
            AppLogger.error("UsageViewModel.refresh", "Surfacing error to UI: \(msg)")
        }
    }

    private func fetchWithToken(_ token: String) async {
        isLoading = true
        errorMessage = nil
        isUnauthorized = false
        defer { isLoading = false }

        do {
            usage = try await service.fetchUsage(sessionToken: token)
            hasToken = true
            errorMessage = nil
            isUnauthorized = false
            didAttemptSilentSignIn = false
            _ = KeychainHelper.saveToken(token)
        } catch {
            AppLogger.error("UsageViewModel.fetchWithToken", "Post-sign-in fetch failed: \(error.localizedDescription)")
            if let serviceError = error as? UsageServiceError, case .unauthorized = serviceError {
                isUnauthorized = true
            }
            errorMessage = error.localizedDescription
        }
    }

    func toggleMenuBarMinimized() {
        isMenuBarMinimized.toggle()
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

    func onPopoverOpen(refresh shouldRefresh: Bool = true) {
        isPopoverOpen = true
        activePage = hasToken ? .metrics : .account
        if shouldRefresh {
            Task { await refresh() }
        }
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
            AppLogger.error("UsageViewModel.setLaunchAtLogin", errorMessage ?? error.localizedDescription)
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
            didAttemptSilentSignIn = false
            Task { await refresh() }
        } else {
            errorMessage = "Could not save token to Keychain."
            AppLogger.error("UsageViewModel.saveToken", "Could not save token to Keychain")
        }
    }

    func signOut() {
        KeychainHelper.deleteToken()
        SignInWindowController.clearWebCookies()
        hasToken = false
        usage = nil
        errorMessage = nil
        isUnauthorized = false
        isSilentSigningIn = false
        didAttemptSilentSignIn = false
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

    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1.0.0"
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
