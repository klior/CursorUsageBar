import AppKit
import SwiftUI

@main
struct CursorUsageBarApp: App {
    @StateObject private var vm = UsageViewModel()

    var body: some Scene {
        MenuBarExtra {
            UsagePopoverView(vm: vm)
        } label: {
            menuBarLabel
        }
        .menuBarExtraStyle(.window)
    }

    @ViewBuilder
    private var menuBarLabel: some View {
        let showMenuBarLoader = vm.isLoading && !vm.isPopoverOpen
        let symbolName = showMenuBarLoader ? "arrow.triangle.2.circlepath" : "chart.bar.fill"

        if let usage = vm.usage {
            let dailyText = UsageViewModel.formatCurrency(usage.today.costUSD)
            let mtdText = UsageViewModel.formatCurrency(usage.mtd.costUSD)
            if vm.isDailyWarning || vm.isMTDWarning {
                Image(nsImage: MenuBarLabelRenderer.render(
                    symbolName: symbolName,
                    dailyText: dailyText,
                    mtdText: mtdText,
                    dailyWarning: vm.isDailyWarning,
                    mtdWarning: vm.isMTDWarning
                ))
            } else {
                HStack(spacing: 4) {
                    Image(systemName: symbolName)
                    Text("\(dailyText) / \(mtdText)")
                        .monospacedDigit()
                }
            }
        } else {
            Image(systemName: symbolName)
        }
    }
}

enum MenuBarLabelRenderer {
    static func render(
        symbolName: String,
        dailyText: String,
        mtdText: String,
        dailyWarning: Bool,
        mtdWarning: Bool
    ) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let normalColor = NSColor.labelColor
        let warningColor = NSColor.systemOrange

        let attributed = NSMutableAttributedString()
        attributed.append(NSAttributedString(
            string: dailyText,
            attributes: [.font: font, .foregroundColor: dailyWarning ? warningColor : normalColor]
        ))
        attributed.append(NSAttributedString(
            string: " / ",
            attributes: [.font: font, .foregroundColor: normalColor]
        ))
        attributed.append(NSAttributedString(
            string: mtdText,
            attributes: [.font: font, .foregroundColor: mtdWarning ? warningColor : normalColor]
        ))

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [warningColor]))
        let icon = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)

        let textSize = attributed.size()
        let iconSize = icon?.size ?? NSSize(width: 14, height: 14)
        let spacing: CGFloat = 4
        let height: CGFloat = 18
        let totalWidth = ceil(iconSize.width + spacing + textSize.width + 2)

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { _ in
            if let icon {
                let iconY = (height - iconSize.height) / 2
                icon.draw(in: NSRect(x: 0, y: iconY, width: iconSize.width, height: iconSize.height))
            }
            let textY = (height - textSize.height) / 2
            attributed.draw(at: NSPoint(x: iconSize.width + spacing, y: textY))
            return true
        }
        image.isTemplate = false
        return image
    }
}
