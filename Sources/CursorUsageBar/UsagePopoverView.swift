import AppKit
import SwiftUI

struct UsagePopoverView: View {
    @ObservedObject var vm: UsageViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var tokenInput = ""
    @State private var didCopyLogPath = false
    @State private var expandedColorPickerLevel: WarningLevel? = nil

    private var activeIconColor: Color {
        colorScheme == .dark ? .white : .black
    }

    private var inactiveIconColor: Color {
        colorScheme == .dark ? Color(white: 0.72) : Color(white: 0.35)
    }

    private var disabledIconColor: Color {
        colorScheme == .dark ? Color(white: 0.38) : Color(white: 0.68)
    }

    private var primaryTextColor: Color {
        colorScheme == .dark ? .white : .black
    }

    private var secondaryTextColor: Color {
        colorScheme == .dark ? Color(white: 0.78) : Color(white: 0.30)
    }

    private var headerTitle: String {
        switch vm.activePage {
        case .metrics:
            return vm.hasToken ? "Cursor Usage" : "Cursor Usage | Account"
        case .settings:
            return "Cursor Usage | Settings"
        case .about:
            return "Cursor Usage | About"
        case .account:
            return "Cursor Usage | Account"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            switch vm.activePage {
            case .account:
                accountSection
            case .settings:
                settingsSection
                    .zIndex(expandedColorPickerLevel != nil ? 100 : 0)
            case .about:
                aboutSection
            case .metrics:
                if vm.hasToken {
                    metricsSection
                } else {
                    accountSection
                }
            }

            Divider()
            footer
                .allowsHitTesting(expandedColorPickerLevel == nil)
        }
        .padding(16)
        .frame(width: 420)
        .foregroundStyle(primaryTextColor)
        .onAppear {
            vm.onPopoverOpen()
        }
        .onDisappear {
            expandedColorPickerLevel = nil
            vm.onPopoverClose()
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Text(headerTitle)
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 8)

            navButton(
                systemName: "chart.bar.fill",
                page: .metrics,
                helpText: "Usage"
            )

            navButton(
                systemName: "gearshape",
                page: .settings,
                helpText: "Settings"
            )

            navButton(
                systemName: "questionmark.circle",
                page: .about,
                helpText: "About"
            )

            navButton(
                systemName: "person.circle",
                page: .account,
                helpText: "Account"
            )
        }
    }

    private func navButton(systemName: String, page: PopoverPage, helpText: String) -> some View {
        let isActive = vm.activePage == page
        return HoverIconButton(
            systemName: systemName,
            isActive: isActive,
            isDisabled: false,
            activeColor: activeIconColor,
            inactiveColor: inactiveIconColor,
            disabledColor: disabledIconColor,
            helpText: helpText
        ) {
            expandedColorPickerLevel = nil
            vm.selectPage(page)
        }
    }

    @ViewBuilder
    private var metricsSection: some View {
        if vm.isSilentSigningIn {
            HStack {
                Spacer()
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Signing in...")
                        .font(.system(size: 13))
                        .foregroundStyle(secondaryTextColor)
                }
                Spacer()
            }
            .padding(.vertical, 18)
        } else {
            if let usage = vm.usage {
                HStack(spacing: 12) {
                    metricCard(
                        title: "Today",
                        bucket: usage.today,
                        percentLabel: vm.dailyLimitPercentLabel,
                        warningColor: vm.warningColor(for: vm.dailyWarningLevel)?.swiftUIColor
                    )
                    metricCard(
                        title: "\(usage.monthLabel) MTD",
                        bucket: usage.mtd,
                        percentLabel: vm.mtdLimitPercentLabel,
                        warningColor: vm.warningColor(for: vm.mtdWarningLevel)?.swiftUIColor
                    )
                }
                if usage.isIncomplete {
                    Text("Usage total is incomplete. Not every event could be loaded.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if vm.isLoading {
                HStack {
                    Spacer()
                    ProgressView("Fetching usage…")
                        .font(.system(size: 13))
                        .controlSize(.small)
                    Spacer()
                }
                .padding(.vertical, 18)
            }

            if let error = vm.errorMessage {
                VStack(alignment: .leading, spacing: 8) {
                    Text(error)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)

                    if vm.isUnauthorized {
                        HoverActionButton(title: "Sign in again", kind: .prominent) {
                            vm.signIn()
                        }
                    }
                }
            }
        }
    }

    private func metricCard(
        title: String,
        bucket: UsageBucket,
        percentLabel: String?,
        warningColor: Color?
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(warningColor ?? secondaryTextColor)
                if let warningColor {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(warningColor)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(UsageViewModel.formatCurrency(bucket.costUSD))
                    .font(.system(size: 21, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(warningColor ?? primaryTextColor)
                if let percentLabel {
                    Text("(\(percentLabel))")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(warningColor ?? secondaryTextColor)
                }
            }
            if bucket.totalTokens > 0 {
                Text(UsageViewModel.formatTokens(bucket.totalTokens))
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryTextColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                if vm.hasToken && !vm.isUnauthorized {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.green)
                    Text("Signed in")
                        .font(.system(size: 13, weight: .medium))
                } else if vm.hasToken && vm.isUnauthorized {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.orange)
                    Text("Session expired")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.orange)
                } else {
                    Image(systemName: "circle")
                        .font(.system(size: 13))
                        .foregroundStyle(secondaryTextColor)
                    Text("Not signed in")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(secondaryTextColor)
                }
            }

            HStack(spacing: 10) {
                HoverActionButton(
                    title: "Sign in",
                    kind: .prominent
                ) {
                    vm.signIn()
                }

                if vm.hasToken {
                    HoverActionButton(title: "Sign out", kind: .destructive) {
                        vm.signOut()
                        tokenInput = ""
                    }
                }

                Spacer()
            }

            Text("Or paste WorkosCursorSessionToken")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(secondaryTextColor)

            HStack(spacing: 8) {
                SecureField("Paste session token", text: $tokenInput)
                    .font(.system(size: 13))
                    .textFieldStyle(.roundedBorder)

                HoverActionButton(
                    title: "Save",
                    kind: .normal,
                    isDisabled: tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    vm.saveToken(tokenInput)
                    tokenInput = ""
                }
            }
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Auto-refresh")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Picker("", selection: $vm.refreshIntervalMinutes) {
                    ForEach(UsageViewModel.availableIntervals, id: \.minutes) { option in
                        Text(option.label).tag(option.minutes)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .font(.system(size: 13))
                .modifier(HoverHighlightModifier())
            }

            HStack {
                Text("Open at login")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { vm.launchAtLogin },
                    set: { vm.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .modifier(HoverHighlightModifier())
            }

            HStack {
                Text("Minimize menu bar (icon only)")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
                Toggle("", isOn: $vm.isMenuBarMinimized)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .modifier(HoverHighlightModifier())
            }

            Divider()

            VStack(alignment: .leading, spacing: 3) {
                Text("Warning Thresholds")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                if let limit = vm.monthlyLimitUSD {
                    Text("Monthly limit: \(UsageViewModel.formatCurrency(limit))")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryTextColor)
                        .padding(.top, 6)
                } else {
                    Text("Monthly limit: Unavailable")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryTextColor)
                        .padding(.top, 6)
                }
            }

            thresholdMatrix
        }
    }

    private var thresholdMatrix: some View {
        let labelColWidth: CGFloat = 78
        let cellColWidth: CGFloat = 138

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Color.clear
                    .frame(width: labelColWidth, height: 1)
                Text("Daily")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .frame(width: cellColWidth, alignment: .leading)
                Text("MTD")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .frame(width: cellColWidth, alignment: .leading)
            }

            thresholdMatrixRow(
                title: "Level 1",
                level: .level1,
                selectedColor: $vm.level1Color,
                dailySlot: .l1Daily,
                mtdSlot: .l1MTD,
                labelColWidth: labelColWidth,
                cellColWidth: cellColWidth
            )
            .zIndex(expandedColorPickerLevel == .level1 ? 10 : 1)
            .allowsHitTesting(expandedColorPickerLevel == nil || expandedColorPickerLevel == .level1)

            thresholdMatrixRow(
                title: "Level 2",
                level: .level2,
                selectedColor: $vm.level2Color,
                dailySlot: .l2Daily,
                mtdSlot: .l2MTD,
                labelColWidth: labelColWidth,
                cellColWidth: cellColWidth
            )
            .zIndex(expandedColorPickerLevel == .level2 ? 10 : 1)
            .allowsHitTesting(expandedColorPickerLevel == nil || expandedColorPickerLevel == .level2)
        }
    }

    private func thresholdMatrixRow(
        title: String,
        level: WarningLevel,
        selectedColor: Binding<WarningColorOption>,
        dailySlot: ThresholdSlot,
        mtdSlot: ThresholdSlot,
        labelColWidth: CGFloat,
        cellColWidth: CGFloat
    ) -> some View {
        let isPickerExpanded = expandedColorPickerLevel == level
        return HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .frame(width: 46, alignment: .leading)
                InlineColorSwatchButton(
                    color: selectedColor.wrappedValue,
                    isSelected: isPickerExpanded,
                    isInteractive: expandedColorPickerLevel == nil || isPickerExpanded,
                    helpText: "Choose \(title) color"
                ) {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    expandedColorPickerLevel = isPickerExpanded ? nil : level
                }
            }
            .frame(width: labelColWidth, alignment: .leading)
            .overlay(alignment: .topLeading) {
                if isPickerExpanded {
                    HStack(spacing: 6) {
                        ForEach(WarningColorOption.allCases) { option in
                            InlineColorSwatchButton(
                                color: option,
                                isSelected: option == selectedColor.wrappedValue,
                                helpText: option.displayName
                            ) {
                                selectedColor.wrappedValue = option
                                expandedColorPickerLevel = nil
                            }
                        }
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(colorScheme == .dark
                                  ? Color(red: 0.16, green: 0.16, blue: 0.17)
                                  : Color(red: 0.96, green: 0.96, blue: 0.97))
                            .shadow(color: Color.black.opacity(0.35), radius: 6, y: 2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.14),
                                lineWidth: 1
                            )
                    )
                    .fixedSize()
                    .contentShape(RoundedRectangle(cornerRadius: 8))
                    .offset(y: 26)
                }
            }

            thresholdCell(slot: dailySlot)
                .frame(width: cellColWidth, alignment: .leading)
                .allowsHitTesting(expandedColorPickerLevel == nil)

            thresholdCell(slot: mtdSlot)
                .frame(width: cellColWidth, alignment: .leading)
                .allowsHitTesting(expandedColorPickerLevel == nil)
        }
    }

    private func thresholdCell(slot: ThresholdSlot) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 3) {
                Text("$")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                TextField("Off", text: Binding(
                    get: { vm.dollarText(for: slot) },
                    set: { vm.updateThresholdDollar($0, for: slot) }
                ))
                .font(.system(size: 12.5))
                .textFieldStyle(.roundedBorder)
                .frame(width: 40)
                .multilineTextAlignment(.trailing)
            }

            HStack(spacing: 3) {
                TextField("Off", text: Binding(
                    get: { vm.percentText(for: slot) },
                    set: { vm.updateThresholdPercent($0, for: slot) }
                ))
                .font(.system(size: 12.5))
                .textFieldStyle(.roundedBorder)
                .frame(width: 44)
                .multilineTextAlignment(.trailing)
                Text("%")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
            }
        }
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("CursorUsageBar v\(UsageViewModel.appVersion)")
                    .font(.system(size: 13.5, weight: .medium))
                Text("Build: \(UsageViewModel.buildTimestamp)")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryTextColor)
            }

            Divider()

            Text("Logs")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(secondaryTextColor)

            HStack(spacing: 10) {
                HoverActionButton(title: "View log file", kind: .normal) {
                    AppLogger.openLogFile()
                }

                HoverActionButton(title: "Show in Finder", kind: .normal) {
                    AppLogger.showLogsInFinder()
                }
            }

            HStack(spacing: 6) {
                Text(AppLogger.displayPath)
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HoverIconButton(
                    systemName: didCopyLogPath ? "checkmark" : "doc.on.doc",
                    iconSize: 12.5,
                    isActive: didCopyLogPath,
                    isDisabled: false,
                    activeColor: .green,
                    inactiveColor: inactiveIconColor,
                    disabledColor: disabledIconColor,
                    helpText: didCopyLogPath ? "Copied!" : "Copy log path"
                ) {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(AppLogger.logFileURL.path, forType: .string)
                    didCopyLogPath = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        didCopyLogPath = false
                    }
                }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if vm.hasToken {
                    let isRefreshDisabled = vm.isLoading || vm.isSilentSigningIn
                    HoverIconButton(
                        systemName: "arrow.clockwise",
                        iconSize: 13.5,
                        isActive: false,
                        isDisabled: isRefreshDisabled,
                        activeColor: activeIconColor,
                        inactiveColor: inactiveIconColor,
                        disabledColor: disabledIconColor,
                        helpText: "Fetch latest usage now"
                    ) {
                        Task { await vm.refresh() }
                    }
                }

                if let last = vm.usage?.lastUpdated {
                    Text("Updated \(last.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryTextColor)
                } else {
                    Text("Not synced yet")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryTextColor)
                }

                Spacer()

            HoverLinkButton(
                title: "Dashboard",
                systemName: "arrow.up.right.square",
                baseColor: primaryTextColor
            ) {
                DashboardOpener.open()
            }

                HoverLinkButton(
                    title: "Quit",
                    systemName: "rectangle.portrait.and.arrow.right",
                    baseColor: primaryTextColor
                ) {
                    NSApplication.shared.terminate(nil)
                }
            }

            if vm.isSilentSigningIn {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Signing in...")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryTextColor)
                }
            } else if vm.isLoading && vm.hasToken {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Updating usage…")
                        .font(.system(size: 12))
                        .foregroundStyle(secondaryTextColor)
                }
            }
        }
    }
}

// MARK: - Hover-Aware Interactive Controls

private struct HoverIconButton: View {
    let systemName: String
    var iconSize: CGFloat = 15
    let isActive: Bool
    let isDisabled: Bool
    let activeColor: Color
    let inactiveColor: Color
    let disabledColor: Color
    let helpText: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var foregroundColor: Color {
        if isDisabled { return disabledColor }
        if isHovered { return Color.accentColor }
        return isActive ? activeColor : inactiveColor
    }

    private var hoverBackground: Color {
        guard isHovered && !isDisabled else { return .clear }
        return colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    }

    var body: some View {
        let frameSize = iconSize + 4
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: isActive ? .semibold : .regular))
                .foregroundStyle(foregroundColor)
                .frame(width: frameSize, height: frameSize)
                .padding(4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(hoverBackground)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            isHovered = hovering
        }
        .help(helpText)
    }
}

private struct HoverLinkButton: View {
    let title: String
    let systemName: String
    let baseColor: Color
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var hoverBackground: Color {
        guard isHovered else { return .clear }
        return colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.07)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: systemName)
                    .font(.system(size: 12.5))
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isHovered ? Color.accentColor : baseColor)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(hoverBackground)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct HoverActionButton: View {
    enum Kind {
        case prominent
        case normal
        case destructive
    }

    let title: String
    let kind: Kind
    var isDisabled: Bool = false
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    private var backgroundColor: Color {
        if isDisabled {
            return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
        }
        switch kind {
        case .prominent:
            return isHovered ? Color.accentColor.opacity(0.82) : Color.accentColor
        case .normal:
            if isHovered {
                return Color.accentColor.opacity(colorScheme == .dark ? 0.35 : 0.20)
            }
            return colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
        case .destructive:
            if isHovered {
                return Color.red.opacity(colorScheme == .dark ? 0.45 : 0.22)
            }
            return colorScheme == .dark ? Color.red.opacity(0.22) : Color.red.opacity(0.10)
        }
    }

    private var foregroundColor: Color {
        if isDisabled {
            return colorScheme == .dark ? Color(white: 0.45) : Color(white: 0.60)
        }
        switch kind {
        case .prominent:
            return .white
        case .normal:
            return isHovered ? (colorScheme == .dark ? .white : Color.accentColor) : (colorScheme == .dark ? .white : .black)
        case .destructive:
            return colorScheme == .dark ? Color(red: 1.0, green: 0.48, blue: 0.48) : .red
        }
    }

    private var borderColor: Color {
        guard !isDisabled else { return .clear }
        if isHovered {
            switch kind {
            case .prominent: return Color.white.opacity(0.35)
            case .normal: return Color.accentColor.opacity(0.7)
            case .destructive: return Color.red.opacity(0.7)
            }
        }
        return .clear
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(borderColor, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

private struct InlineColorSwatchButton: View {
    let color: WarningColorOption
    let isSelected: Bool
    var isInteractive: Bool = true
    let helpText: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false
    @FocusState private var isFocused: Bool

    private var isHighlighted: Bool {
        isInteractive && (isHovered || isFocused)
    }

    private var ringColor: Color {
        if isHighlighted {
            return Color.accentColor
        }
        if isSelected {
            return colorScheme == .dark ? .white : .black
        }
        return .clear
    }

    var body: some View {
        Button {
            guard isInteractive else { return }
            action()
        } label: {
            Circle()
                .fill(color.swiftUIColor)
                .frame(width: 14, height: 14)
                .padding(3)
                .overlay(
                    Circle()
                        .strokeBorder(ringColor, lineWidth: (isSelected || isHighlighted) ? 1.5 : 0)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disableSystemFocusRing()
        .focused($isFocused)
        .disabled(!isInteractive)
        .onHover { hovering in
            isHovered = isInteractive ? hovering : false
        }
        .onChange(of: isInteractive) { interactive in
            if !interactive {
                isHovered = false
                isFocused = false
            }
        }
        .help(helpText)
    }
}

private extension View {
    @ViewBuilder
    func disableSystemFocusRing() -> some View {
        if #available(macOS 14.0, *) {
            self.focusEffectDisabled()
        } else {
            self
        }
    }
}

private struct HoverHighlightModifier: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isHovered ? Color.accentColor.opacity(0.18) : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isHovered ? Color.accentColor.opacity(0.55) : .clear, lineWidth: 1)
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

// MARK: - Dashboard Tab Reuse

private enum DashboardOpener {
    private static let dashboardURL = URL(string: "https://cursor.com/dashboard/usage")!
    private static let matchFragment = "cursor.com/dashboard"

    @MainActor
    static func open() {
        if focusExistingTabInDefaultBrowser() {
            return
        }
        NSWorkspace.shared.open(dashboardURL)
    }

    private static func focusExistingTabInDefaultBrowser() -> Bool {
        guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: dashboardURL),
              let bundle = Bundle(url: appURL),
              let bundleId = bundle.bundleIdentifier else {
            return false
        }

        let appName = appURL.deletingPathExtension().lastPathComponent
        let scriptSource: String

        if bundleId == "com.apple.Safari" {
            scriptSource = """
            tell application "Safari"
                repeat with w in windows
                    repeat with t in tabs of w
                        if (URL of t as text) contains "\(matchFragment)" then
                            set current tab of w to t
                            set URL of t to "\(dashboardURL.absoluteString)"
                            set index of w to 1
                            activate
                            return "found"
                        end if
                    end repeat
                end repeat
            end tell
            return "not_found"
            """
        } else if [
            "com.google.Chrome",
            "com.google.Chrome.canary",
            "com.brave.Browser",
            "com.microsoft.edgemac",
            "com.vivaldi.Vivaldi",
            "company.thebrowser.Browser",
            "com.operasoftware.Opera"
        ].contains(bundleId) {
            scriptSource = """
            tell application "\(appName)"
                repeat with w in windows
                    set tabIndex to 1
                    repeat with t in tabs of w
                        if (URL of t as text) contains "\(matchFragment)" then
                            set active tab index of w to tabIndex
                            set index of w to 1
                            set tabURL to URL of t as text
                            if tabURL contains "/dashboard/usage" or tabURL contains "tab=usage" then
                                reload t
                            else
                                set URL of t to "\(dashboardURL.absoluteString)"
                            end if
                            activate
                            return "found"
                        end if
                        set tabIndex to tabIndex + 1
                    end repeat
                end repeat
            end tell
            return "not_found"
            """
        } else {
            return false
        }

        var error: NSDictionary?
        guard let script = NSAppleScript(source: scriptSource) else { return false }
        let result = script.executeAndReturnError(&error)
        return error == nil && result.stringValue == "found"
    }
}
