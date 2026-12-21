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
        let showMenuBarLoader = (vm.isLoading || vm.isSilentSigningIn) && !vm.isPopoverOpen
        let symbolName = showMenuBarLoader ? "arrow.triangle.2.circlepath" : "chart.bar.fill"

        let dailyLevel = vm.dailyWarningLevel
        let mtdLevel = vm.mtdWarningLevel
        let maxLevel = max(dailyLevel, mtdLevel)

        if !vm.isMenuBarMinimized, let usage = vm.usage {
            let dailyText = UsageViewModel.formatCurrency(usage.today.costUSD)
            let mtdText = UsageViewModel.formatCurrency(usage.mtd.costUSD)

            if maxLevel != .none {
                Image(nsImage: MenuBarLabelRenderer.render(
                    symbolName: symbolName,
                    dailyText: dailyText,
                    mtdText: mtdText,
                    dailyColor: vm.warningColor(for: dailyLevel)?.nsColor,
                    mtdColor: vm.warningColor(for: mtdLevel)?.nsColor
                ))
                .id("\(symbolName)-\(dailyText)-\(mtdText)-\(dailyLevel.rawValue)-\(mtdLevel.rawValue)-\(vm.level1Color.rawValue)-\(vm.level2Color.rawValue)")
            } else {
                HStack(spacing: 4) {
                    Image(systemName: symbolName)
                    Text("\(dailyText) / \(mtdText)")
                        .monospacedDigit()
                }
            }
        } else if vm.isMenuBarMinimized, vm.usage != nil, let warningColor = vm.warningColor(for: maxLevel)?.nsColor {
            Image(nsImage: MenuBarLabelRenderer.renderIconOnly(
                symbolName: symbolName,
                color: warningColor
            ))
            .id("min-\(symbolName)-\(maxLevel.rawValue)-\(vm.level1Color.rawValue)-\(vm.level2Color.rawValue)")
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
        dailyColor: NSColor?,
        mtdColor: NSColor?
    ) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let normalColor = NSColor.labelColor

        let attributed = NSMutableAttributedString()
        attributed.append(NSAttributedString(
            string: dailyText,
            attributes: [.font: font, .foregroundColor: dailyColor ?? normalColor]
        ))
        attributed.append(NSAttributedString(
            string: " / ",
            attributes: [.font: font, .foregroundColor: normalColor]
        ))
        attributed.append(NSAttributedString(
            string: mtdText,
            attributes: [.font: font, .foregroundColor: mtdColor ?? normalColor]
        ))

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
            .applying(.init(paletteColors: [normalColor]))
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

    static func renderIconOnly(symbolName: String, color: NSColor) -> NSImage {
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(.init(paletteColors: [color]))
        let icon = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)

        let iconSize = icon?.size ?? NSSize(width: 14, height: 14)
        let height: CGFloat = 18
        let width = ceil(iconSize.width + 2)

        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            if let icon {
                let iconX = (width - iconSize.width) / 2
                let iconY = (height - iconSize.height) / 2
                icon.draw(in: NSRect(x: iconX, y: iconY, width: iconSize.width, height: iconSize.height))
            }
            return true
        }
        image.isTemplate = false
        return image
    }
}
