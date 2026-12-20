import AppKit
import SwiftUI

struct UsagePopoverView: View {
    @ObservedObject var vm: UsageViewModel
    @State private var tokenInput = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            switch vm.activePage {
            case .account:
                accountSection
            case .settings:
                settingsSection
            case .metrics:
                if vm.hasToken {
                    metricsSection
                } else {
                    accountSection
                }
            }

            Divider()
            footer
        }
        .padding(14)
        .frame(width: 310)
        .onAppear {
            vm.onPopoverOpen()
        }
        .onDisappear {
            vm.onPopoverClose()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("Cursor Usage")
                    .font(.headline)
                Spacer()
                if vm.hasToken {
                    Button {
                        Task { await vm.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .disabled(vm.isLoading)
                    .help("Fetch latest usage now")
                }

                navButton(
                    systemName: "chart.bar.fill",
                    page: .metrics,
                    helpText: "Usage"
                )

                navButton(
                    systemName: "person.circle",
                    page: .account,
                    helpText: "Account"
                )

                navButton(
                    systemName: "gearshape",
                    page: .settings,
                    helpText: "Settings"
                )
            }

            if vm.isLoading && vm.hasToken {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Updating usage…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func navButton(systemName: String, page: PopoverPage, helpText: String) -> some View {
        let isActive = vm.activePage == page
        return Button {
            vm.selectPage(page)
        } label: {
            Image(systemName: systemName)
                .font(.body.weight(isActive ? .bold : .regular))
                .foregroundStyle(isActive ? .primary : .secondary)
        }
        .buttonStyle(.borderless)
        .help(helpText)
    }

    @ViewBuilder
    private var metricsSection: some View {
        if let usage = vm.usage {
            HStack(spacing: 10) {
                metricCard(
                    title: "Today",
                    bucket: usage.today,
                    isWarning: vm.isDailyWarning
                )
                metricCard(
                    title: "\(usage.monthLabel) MTD",
                    bucket: usage.mtd,
                    isWarning: vm.isMTDWarning
                )
            }
            if usage.isIncomplete {
                Text("Usage total is incomplete. Not every event could be loaded.")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if vm.isLoading {
            HStack {
                Spacer()
                ProgressView("Fetching usage…")
                    .controlSize(.small)
                Spacer()
            }
            .padding(.vertical, 16)
        }

        if let error = vm.errorMessage {
            VStack(alignment: .leading, spacing: 6) {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)

                if vm.isUnauthorized {
                    Button("Sign in again") {
                        vm.signIn()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
    }

    private func metricCard(title: String, bucket: UsageBucket, isWarning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(isWarning ? .orange : .secondary)
                if isWarning {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
            Text(UsageViewModel.formatCurrency(bucket.costUSD))
                .font(.title2.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(isWarning ? .orange : .primary)
            if bucket.totalTokens > 0 {
                Text(UsageViewModel.formatTokens(bucket.totalTokens))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
    }

    private var accountSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(vm.hasToken ? "Cursor Account" : "Sign in to Cursor")
                .font(.subheadline.weight(.medium))

            HStack {
                Button(vm.hasToken ? "Sign in with SSO" : "Sign in with Cursor (SSO)") {
                    vm.signIn()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                if vm.hasToken {
                    Button("Sign Out", role: .destructive) {
                        vm.signOut()
                        tokenInput = ""
                    }
                    .controlSize(.small)
                }

                Spacer()
            }

            Text("Or paste WorkosCursorSessionToken")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                SecureField("Paste session token", text: $tokenInput)
                    .textFieldStyle(.roundedBorder)

                Button("Save") {
                    vm.saveToken(tokenInput)
                    tokenInput = ""
                }
                .controlSize(.small)
                .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Settings")
                .font(.subheadline.weight(.medium))

            HStack {
                Text("Auto-refresh")
                    .font(.caption.weight(.medium))
                Spacer()
                Picker("", selection: $vm.refreshIntervalMinutes) {
                    ForEach(UsageViewModel.availableIntervals, id: \.minutes) { option in
                        Text(option.label).tag(option.minutes)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
            }

            HStack {
                Text("Open at login")
                    .font(.caption.weight(.medium))
                Spacer()
                Toggle("", isOn: Binding(
                    get: { vm.launchAtLogin },
                    set: { vm.setLaunchAtLogin($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            Divider()

            Text("Warning Thresholds")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            HStack {
                Text("Daily limit ($)")
                    .font(.caption)
                Spacer()
                TextField("Off", text: $vm.dailyWarningInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                    .controlSize(.small)
            }

            HStack {
                Text("MTD limit ($)")
                    .font(.caption)
                Spacer()
                TextField("Off", text: $vm.mtdWarningInput)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 72)
                    .multilineTextAlignment(.trailing)
                    .controlSize(.small)
            }

            Text("Build: \(UsageViewModel.buildTimestamp)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack {
            if let last = vm.usage?.lastUpdated {
                Text("Updated \(last.formatted(.relative(presentation: .named)))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("Not synced yet")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                if let url = URL(string: "https://cursor.com/dashboard?tab=usage") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                HStack(spacing: 3) {
                    Text("Dashboard")
                    Image(systemName: "arrow.up.right.square")
                }
            }
            .buttonStyle(.borderless)
            .font(.caption)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                HStack(spacing: 3) {
                    Text("Quit")
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                }
            }
            .buttonStyle(.borderless)
            .font(.caption)
        }
    }
}
