import SwiftUI
import CleanerEngine

/// One cleanup level, largest first. Every target says what happens after it is gone, and
/// opens to the items inside. The bar at the bottom always says what a clean would take.
struct LevelDetailView: View {
    let level: CleanupLevel
    @ObservedObject var viewModel: DustyViewModel
    @ObservedObject var settings: AppSettings
    @State private var query = ""
    @State private var expanded: Set<String> = []
    @State private var highlighted: String?
    @State private var showsSmall = false

    /// Targets below this share one line at the end of the list.
    private static let smallBytes: Int64 = 50_000_000

    private var result: LevelScanResult? { viewModel.levelResult(for: level) }

    private var found: [TargetScanResult] {
        (result?.targetResults ?? [])
            .filter { !$0.resolvedPaths.isEmpty }
            .sorted { $0.availableBytes == $1.availableBytes ? $0.totalBytes > $1.totalBytes : $0.availableBytes > $1.availableBytes }
    }

    private var matching: [TargetScanResult] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return found }
        return found.filter { target in
            target.target.localizedName.localizedCaseInsensitiveContains(needle)
                || target.resolvedPaths.contains { $0.path.localizedCaseInsensitiveContains(needle) }
        }
    }

    private var small: [TargetScanResult] {
        guard query.isEmpty, !showsSmall else { return [] }
        let small = matching.filter { $0.totalBytes < Self.smallBytes && $0.id != viewModel.focusedTargetID }
        return small.count > 1 ? small : []
    }

    private var shown: [TargetScanResult] {
        let hidden = Set(small.map(\.id))
        return matching.filter { !hidden.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            NavHeader(title: level.name, subtitle: level.blurb, onBack: { viewModel.goHome() }) {
                if !found.isEmpty { selectAllButton }
            }
            Hairline()
            if found.isEmpty {
                empty
            } else {
                list
                bottomBar
            }
        }
        .task { await viewModel.refreshUsage() }
    }

    private var selectAllButton: some View {
        let anySelected = viewModel.selectedCount(for: level) > 0
        return Button(anySelected ? L10n.t("level.selectNone", "Select None") : L10n.t("level.selectAll", "Select All")) {
            withAnimation(.easeOut(duration: 0.15)) {
                viewModel.setAllSelected(level: level, selected: !anySelected)
            }
        }
        .buttonStyle(DustySecondaryButtonStyle())
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Spacer()
            if viewModel.isScanning {
                Spinner(size: 20)
            } else if result == nil {
                EmptyStateView(title: L10n.t("level.notScanned.title", "Not scanned yet"),
                               message: L10n.t("level.notScanned", "A scan shows what is in here."))
                Button(L10n.t("panel.scan.start", "Scan my Mac")) { viewModel.startScan(settings: settings) }
                    .buttonStyle(DustyPrimaryButtonStyle(compact: true))
            } else {
                EmptyStateView(title: L10n.t("level.empty.title", "Nothing in here"),
                               message: L10n.f("level.empty.body", "Dusty looked in %d places.", result?.targetResults.count ?? 0))
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if found.count > 6 {
                        SearchField(text: $query, prompt: L10n.t("level.filter", "Filter by name or path"))
                    }
                    if let error = viewModel.errorMessage {
                        InlineBanner(tint: DustyTheme.danger, title: error, onDismiss: { viewModel.errorMessage = nil })
                    }
                    if shown.isEmpty, small.isEmpty {
                        Text(L10n.f("level.noMatches", "Nothing matches “%@”.", query))
                            .font(.system(size: 13))
                            .foregroundStyle(DustyTheme.inkSoft)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        rows
                    }
                }
                .padding(.horizontal, DustyTheme.gutter)
                .padding(.vertical, 14)
                // Leave room for the receipt so it never hides the last row.
                .padding(.bottom, viewModel.lastDeletionResult == nil ? 0 : 64)
            }
            .task(id: viewModel.focusedTargetID) {
                guard let id = viewModel.focusedTargetID else { return }
                expanded.insert(id)
                highlighted = id
                try? await Task.sleep(nanoseconds: 350_000_000)
                withAnimation(DustyTheme.revealSpring) { proxy.scrollTo(id, anchor: .top) }
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                withAnimation(.easeOut(duration: 0.5)) { highlighted = nil }
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(shown) { target in
                if target.id != shown.first?.id { Hairline(leading: 43) }
                TargetRow(
                    target: target,
                    isExpanded: expanded.contains(target.id),
                    isHighlighted: highlighted == target.id,
                    refillDays: RefillStore.shared.history.refilledWithinDays(target),
                    quittableApp: { viewModel.quittableApp(named: $0) },
                    onQuit: { viewModel.quit($0) },
                    onToggleExpand: { toggleExpanded(target.id) },
                    onSetAll: { viewModel.setAllSelected(level: level, targetID: target.id, selected: $0) },
                    onTogglePath: { viewModel.togglePathSelection(level: level, targetID: target.id, pathID: $0) }
                )
                .id(target.id)
            }
            if !small.isEmpty {
                if !shown.isEmpty { Hairline(leading: 43) }
                Button {
                    withAnimation(DustyTheme.revealSpring) { showsSmall = true }
                } label: {
                    HStack {
                        Text(L10n.f("level.small", "%d smaller things", small.count))
                        Spacer()
                        Text(Bytes.format(small.reduce(0) { $0 + $1.totalBytes }))
                            .monospacedDigit()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 12.5))
                    .foregroundStyle(DustyTheme.inkSoft)
                    .padding(.leading, 43)
                    .padding(.trailing, 14)
                    .padding(.vertical, 11)
                }
                .buttonStyle(DustyRowButtonStyle())
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous))
        .dustyCard()
    }

    private func toggleExpanded(_ id: String) {
        withAnimation(DustyTheme.revealSpring) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        let bytes = viewModel.cleanableBytes(for: level)
        let count = viewModel.selectedCount(for: level)
        let isCleaningHere = viewModel.cleaningSource == .level(level)
        return ActionBar(
            title: count > 0
                ? L10n.f("level.bar.selected", "%@ selected", Bytes.format(bytes))
                : L10n.t("level.bar.nothing", "Nothing selected"),
            detail: count > 0
                ? L10n.f("level.bar.after", "%@ free afterwards",
                         Bytes.format(viewModel.projectedFreeBytes(afterReclaiming: bytes)))
                : L10n.t("level.bar.pick", "Tick what you want gone")
        ) {
            Button {
                viewModel.requestClean(level: level)
            } label: {
                HStack(spacing: 6) {
                    if isCleaningHere {
                        Spinner(size: 12)
                        Text(L10n.t("hero.cleaning", "Cleaning…"))
                    } else {
                        Text(settings.dryRunDefault ? L10n.t("level.bar.preview", "Preview") : L10n.t("level.clean", "Clean"))
                    }
                }
            }
            .buttonStyle(DustyPrimaryButtonStyle(compact: true))
            .disabled(count == 0 || viewModel.isCleaning)
        }
    }
}
