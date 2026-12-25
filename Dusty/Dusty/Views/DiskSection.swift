import SwiftUI
import CleanerEngine

/// The top of the home screen: how much is free, what the disk is made of, and the one
/// thing to do next.
struct DiskSection: View {
    @ObservedObject var viewModel: DustyViewModel
    @ObservedObject var settings: AppSettings

    private var free: Int64 { viewModel.freeSpaceBytes }
    private var total: Int64 { viewModel.totalSpaceBytes }

    /// What can go, never more than what is used: Trash and snapshots can make the sums
    /// disagree for a moment.
    private var dust: Int64 {
        let found = viewModel.isScanning ? viewModel.bytesFoundSoFar : viewModel.totalReclaimableBytes
        return min(max(0, total - free), found)
    }

    private var files: Int64 { max(0, total - free - dust) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headline
            DiskBar(
                used: share(files), dust: share(dust), clearedAt: viewModel.dustClearedAt
            )
            legend
            nextStep
                .padding(.top, 6)
        }
    }

    private func share(_ bytes: Int64) -> Double {
        total > 0 ? Double(bytes) / Double(total) : 0
    }

    // MARK: - Headline

    private var headline: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            BigBytes(bytes: free, size: 40)
            Text(L10n.f("disk.freeOf", "free of %@", Bytes.format(total)))
                .font(.system(size: 14))
                .foregroundStyle(DustyTheme.inkSoft)
                .lineLimit(1)
            Spacer(minLength: 8)
            health
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.t("header.a11y.label", "Disk space"))
        .accessibilityValue(L10n.f("header.a11y.value", "%1$@ free of %2$@, %3$d percent used",
                                   Bytes.format(free), Bytes.format(total),
                                   total > 0 ? Int((1 - viewModel.freeSpaceRatio) * 100) : 0))
    }

    /// Only said when there is something to say: a healthy disk needs no badge.
    @ViewBuilder private var health: some View {
        switch total > 0 ? DustyTheme.DiskHealth(freeRatio: viewModel.freeSpaceRatio) : .healthy {
        case .healthy: EmptyView()
        case .gettingFull: StatusPill(text: L10n.t("health.gettingFull", "Getting full"), tint: DustyTheme.warn)
        case .low: StatusPill(text: L10n.t("health.low", "Low on space"), tint: DustyTheme.danger)
        }
    }

    private var legend: some View {
        HStack(spacing: 16) {
            LegendItem(color: DustyTheme.usedSpace, label: L10n.t("disk.legend.files", "Your files"), value: Bytes.format(files))
            if dust > 0 {
                HStack(spacing: 5) {
                    DustSwatch()
                    Text(L10n.t("disk.legend.dust", "Can go"))
                        .foregroundStyle(DustyTheme.inkSoft)
                    Text(Bytes.format(dust))
                        .foregroundStyle(DustyTheme.ink)
                        .fontWeight(.medium)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                .font(.system(size: 11.5))
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            if !viewModel.isScanning, viewModel.hasScannedOnce { rescanButton }
        }
        .frame(height: 16)
    }

    private var rescanButton: some View {
        Button {
            viewModel.startScan(settings: settings)
        } label: {
            // Relative on purpose: a bare clock time reads as today even when the scan is
            // days old, and this panel can sit unopened for weeks.
            HStack(spacing: 4) {
                Text(viewModel.scanResult.map { RelativeTime.label(for: $0.scannedAt) } ?? "")
                    .font(.system(size: 11.5))
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(DustyTheme.inkSoft)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut("r", modifiers: .command)
        .disabled(viewModel.isCleaning)
        .help(L10n.t("hero.rescanHelp", "Rescan (⌘R)"))
        .accessibilityLabel(L10n.t("panel.scan.rescan", "Rescan"))
    }

    // MARK: - Next step

    @ViewBuilder private var nextStep: some View {
        let safe = viewModel.cleanableBytes(for: .safe)
        if viewModel.isScanning {
            scanning
        } else if !viewModel.hasScannedOnce {
            notScanned
        } else if safe > 0 || viewModel.cleaningSource == .level(.safe) {
            clean(safe)
        } else {
            nothingEasy
        }
    }

    private var scanning: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                Text(viewModel.bytesFoundSoFar > 0
                     ? L10n.f("scan.found", "%@ found so far", Bytes.format(viewModel.bytesFoundSoFar))
                     : L10n.t("scan.looking", "Looking for things that can go"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DustyTheme.ink)
                    .monospacedDigit()
                Spacer()
                Button(L10n.t("scan.stop", "Stop")) { viewModel.cancelScan() }
                    .buttonStyle(DustyLinkButtonStyle(tint: DustyTheme.inkSoft))
                    .font(.system(size: 12.5))
            }
            ProgressCapsule(fraction: viewModel.scanProgress?.fraction ?? 0)
            Text(viewModel.scanProgress?.currentTargetName ?? "")
                .font(.system(size: 11.5))
                .foregroundStyle(DustyTheme.faint)
                .lineLimit(1)
        }
        .accessibilityElement(children: .contain)
    }

    private var notScanned: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L10n.t("hero.notScanned.body", "A scan lists what can go, with its size. It never deletes anything."))
                .font(.system(size: 13))
                .foregroundStyle(DustyTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.t("panel.scan.start", "Scan my Mac")) { viewModel.startScan(settings: settings) }
                .buttonStyle(DustyPrimaryButtonStyle())
                .keyboardShortcut("r", modifiers: .command)
                .disabled(viewModel.isCleaning)
        }
    }

    private func clean(_ bytes: Int64) -> some View {
        let isCleaning = viewModel.cleaningSource == .level(.safe)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                viewModel.requestClean(level: .safe)
            } label: {
                HStack(spacing: 8) {
                    if isCleaning {
                        Spinner(tint: DustyTheme.inkSoft, size: 13)
                        Text(L10n.t("hero.cleaning", "Cleaning…"))
                    } else {
                        Text(L10n.f("hero.clean", "Clean %@", Bytes.format(bytes)))
                            .monospacedDigit()
                    }
                }
            }
            .buttonStyle(DustyPrimaryButtonStyle())
            .disabled(viewModel.isCleaning)
            Text(settings.dryRunDefault
                 ? L10n.t("confirm.dryRunNote", "Dry run: nothing will be deleted")
                 : L10n.t("hero.cleanNote", "Only what your apps make again on their own. You can undo it for 30 seconds."))
                .font(.system(size: 12))
                .foregroundStyle(DustyTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            quitHint
        }
    }

    @ViewBuilder private var quitHint: some View {
        if let more = viewModel.worthQuitting {
            Text(L10n.f("hero.quitForMore", "Quit %1$@ to clean %2$@ more.",
                        more.apps.formatted(.list(type: .and)), Bytes.format(more.bytes)))
                .font(.system(size: 12))
                .foregroundStyle(DustyTheme.warn)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var nothingEasy: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.t("hero.allClean", "Nothing to clean up right now"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DustyTheme.ink)
            Text(viewModel.hasReclaimableSpace
                 ? L10n.t("hero.allClean.more", "The easy part is done. The rest needs a look from you.")
                 : L10n.t("hero.allClean.body", "Dusty keeps an eye on it in the background."))
                .font(.system(size: 12))
                .foregroundStyle(DustyTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            quitHint
        }
        .accessibilityElement(children: .combine)
    }
}

/// A few grains, the key to the dust on the bar.
struct DustSwatch: View {
    private static let grains: [(x: CGFloat, y: CGFloat, r: CGFloat)] = [
        (2, 2.4, 1.3), (5.2, 1.6, 0.9), (7.6, 3.4, 1.2), (1.5, 5.6, 0.9), (4.4, 4.9, 1.5), (7.2, 6.8, 1.0), (3.2, 7.8, 1.1),
    ]

    var body: some View {
        Canvas { context, _ in
            for grain in Self.grains {
                context.fill(
                    Path(ellipseIn: CGRect(x: grain.x - grain.r, y: grain.y - grain.r, width: grain.r * 2, height: grain.r * 2)),
                    with: .color(DustyTheme.grain))
            }
        }
        .frame(width: 9, height: 9)
        .accessibilityHidden(true)
    }
}

/// A byte count set as a headline: the number large, the unit smaller beside it
/// ("182.4" + "GB"), so the figure is what the eye lands on.
struct BigBytes: View {
    let bytes: Int64
    var size: CGFloat = 40
    /// Binary units, for RAM.
    var memory = false

    var body: some View {
        let parts = Bytes.split(bytes, memory: memory)
        HStack(alignment: .firstTextBaseline, spacing: size * 0.12) {
            Text(parts.value)
                .font(.system(size: size, weight: .semibold))
                .tracking(-size * 0.028)
                .monospacedDigit()
                .contentTransition(.numericText())
            if !parts.unit.isEmpty {
                Text(parts.unit)
                    .font(.system(size: size * 0.45, weight: .semibold))
            }
        }
        .foregroundStyle(DustyTheme.ink)
        .lineLimit(1)
        .fixedSize()
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: bytes)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(memory ? Bytes.memory(bytes) : Bytes.format(bytes))
    }
}

extension Bytes {
    /// "182,4 GB" -> ("182,4", "GB"). Splits at the last space the formatter put
    /// in (regular or no-break), so every locale's unit survives intact.
    static func split(_ bytes: Int64, memory: Bool = false) -> (value: String, unit: String) {
        let formatted = memory ? Bytes.memory(bytes) : Bytes.format(bytes)
        guard let space = formatted.lastIndex(where: { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }) else {
            return (formatted, "")
        }
        return (String(formatted[..<space]), String(formatted[formatted.index(after: space)...]))
    }
}
