import SwiftUI
import AppKit
import CleanerEngine

/// The root screen, in the order of the questions people ask: how full is it, what can go
/// now, can I get a certain amount, and what is all this.
struct HomeView: View {
    @ObservedObject var viewModel: DustyViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var updater: Updater
    @ObservedObject var memory: MemoryModel
    @ObservedObject private var stats = CleanStatsStore.shared
    @AppStorage("fullDiskAccessDismissed") private var fullDiskAccessDismissed = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    DiskSection(viewModel: viewModel, settings: settings)
                    if let error = viewModel.errorMessage {
                        InlineBanner(tint: DustyTheme.danger, title: error, onDismiss: { viewModel.errorMessage = nil })
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if viewModel.hasScannedOnce, !viewModel.isScanning, !viewModel.suggestedGoals.isEmpty {
                        makeRoom
                    }
                    if viewModel.hasScannedOnce, viewModel.hasReclaimableSpace {
                        lookThrough
                    }
                    MemoryCard(
                        memory: memory,
                        onOpen: { viewModel.open(.memory) },
                        onFreeUp: { memory.requestQuit(memory.suggestedIDs) }
                    )
                    InsightsSection(
                        forecast: viewModel.diskForecast,
                        advisories: viewModel.advisories,
                        onSelect: { viewModel.focus(on: $0) }
                    )
                    if viewModel.needsFullDiskAccess && !fullDiskAccessDismissed {
                        fullDiskAccess
                    }
                }
                .padding(.horizontal, DustyTheme.gutter)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .animation(DustyTheme.revealSpring, value: viewModel.isScanning)
                .animation(DustyTheme.revealSpring, value: viewModel.advisories)
                .animation(DustyTheme.revealSpring, value: viewModel.errorMessage)
            }
            .scrollIndicators(.never)
            footer
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            BrandMark(size: 20)
            Text(verbatim: "Dusty")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DustyTheme.ink)
            if settings.dryRunDefault {
                StatusPill(text: L10n.t("common.dryRun", "Dry Run"), tint: DustyTheme.accent)
                    .help(L10n.t("home.dryRunHelp", "Dry run is on: cleans only report what they would delete."))
            }
            Spacer()
            Button {
                viewModel.open(.settings)
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(DustyIconButtonStyle())
            .keyboardShortcut(",", modifiers: .command)
            .help(L10n.t("common.settings", "Settings"))
            .accessibilityLabel(L10n.t("common.settings", "Settings"))

            Menu {
                Button(L10n.t("menu.deletionLog", "Open Deletion Log")) { viewModel.openDeletionLog() }
                Button(L10n.t("menu.checkUpdates", "Check for Updates…")) { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
                Divider()
                Button(L10n.t("menu.quit", "Quit Dusty")) { NSApplication.shared.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 28, height: 28)
            .help(L10n.t("menu.more", "More"))
            .accessibilityLabel(L10n.t("menu.more", "More"))
        }
        .padding(.leading, DustyTheme.gutter)
        .padding(.trailing, 12)
        .frame(height: 48)
    }

    // MARK: - Make room

    private var makeRoom: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L10n.t("room.question", "Need a certain amount?"))
            HStack(spacing: 8) {
                ForEach(viewModel.suggestedGoals, id: \.self) { goal in
                    Button(Bytes.whole(goal)) { viewModel.openMakeRoom(goal: goal) }
                        .buttonStyle(DustySecondaryButtonStyle(fullWidth: true))
                        .accessibilityLabel(L10n.f("room.a11y.goal", "Make room for %@", Bytes.whole(goal)))
                }
            }
            Text(L10n.t("room.hint", "Dusty picks what you will miss least and shows it to you first."))
                .font(.system(size: 12))
                .foregroundStyle(DustyTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Look through it

    private var lookThrough: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L10n.t("home.levels", "Look through it yourself"))
            VStack(spacing: 0) {
                ForEach(CleanupLevel.allCases) { level in
                    LevelRow(level: level, result: viewModel.levelResult(for: level)) {
                        viewModel.open(.level(level))
                    }
                    if level != CleanupLevel.allCases.last {
                        Hairline(leading: 14)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous))
            .dustyCard()
        }
    }

    private var fullDiskAccess: some View {
        InlineBanner(
            tint: DustyTheme.ink,
            title: L10n.t("fda.title", "macOS hides some folders from Dusty"),
            message: L10n.t("fda.body", "Turn on Full Disk Access for Dusty to include the Trash and a few system caches."),
            actionTitle: L10n.t("common.open", "Open"),
            action: { viewModel.openFullDiskAccessSettings() },
            onDismiss: { fullDiskAccessDismissed = true }
        )
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 6) {
            Text(stats.cleanCount > 0
                 ? L10n.f("panel.footer.lifetime", "%@ cleaned so far", Bytes.format(stats.lifetimeBytes))
                 : "Dusty \(Bundle.main.shortVersion)")
                .monospacedDigit()
            Spacer(minLength: 8)
            HStack(spacing: 3) {
                Text(L10n.t("panel.footer.madeBy", "made by"))
                Link(destination: URL(string: "https://toprak.sh")!) {
                    Text(verbatim: "toprak.sh").underline(true, color: DustyTheme.faint.opacity(0.5))
                }
                .help(L10n.t("panel.footer.openSite", "Open toprak.sh"))
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(DustyTheme.faint)
        .lineLimit(1)
        .padding(.horizontal, DustyTheme.gutter)
        .frame(height: 34)
        .overlay(alignment: .top) { Hairline() }
    }
}

/// One cleanup level on the home screen: what it means and how much it holds.
private struct LevelRow: View {
    let level: CleanupLevel
    let result: LevelScanResult?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(level.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DustyTheme.ink)
                    Text(level.blurb)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.inkSoft)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                }
                Spacer(minLength: 8)
                Text(Bytes.format(result?.availableBytes ?? 0))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(DustyTheme.ink)
                    .contentTransition(.numericText())
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DustyTheme.faint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .buttonStyle(DustyRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(L10n.t("home.level.hint", "Shows every item found at this level"))
    }
}

extension Bytes {
    /// "20 GB", for amounts that are round to begin with.
    static func whole(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useGB]
        formatter.zeroPadsFractionDigits = false
        return formatter.string(fromByteCount: bytes)
    }
}
