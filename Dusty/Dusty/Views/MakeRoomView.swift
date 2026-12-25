import SwiftUI
import CleanerEngine

/// "Free up 20 GB." Dusty picks what somebody would miss least, says what each group means,
/// and leaves the last word to the person.
struct MakeRoomView: View {
    @ObservedObject var viewModel: DustyViewModel
    @ObservedObject var settings: AppSettings
    @State private var expanded: Set<Comeback> = []

    private static let gigabyte: Int64 = 1_000_000_000
    /// Items listed per group before "Show more".
    private static let firstItems = 12

    private var plan: RoomPlanner.Plan? { viewModel.roomPlan }
    private var items: [ResolvedPath] { viewModel.plannedItems }
    private var bytes: Int64 { items.reduce(0) { $0 + $1.estimatedBytes } }

    /// The plan by what happens afterwards, in the order Dusty picks.
    private var groups: [(comeback: Comeback, items: [ResolvedPath])] {
        guard let scan = viewModel.scanResult, let plan else { return [] }
        let picked = scan.targetResults.flatMap(\.resolvedPaths).filter { plan.picked.contains($0.id) }
        let byComeback = Dictionary(grouping: picked) { CleanupTargetRegistry.target(id: $0.targetID)?.comeback ?? .never }
        return Comeback.allCases.compactMap { comeback in
            byComeback[comeback].map { (comeback, $0.sorted { $0.estimatedBytes > $1.estimatedBytes }) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            NavHeader(title: L10n.t("room.title", "Make room"), onBack: { viewModel.goHome() })
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    amount
                    if let error = viewModel.errorMessage {
                        InlineBanner(tint: DustyTheme.danger, title: error, onDismiss: { viewModel.errorMessage = nil })
                    }
                    if !groups.isEmpty { pickedList }
                    if let plan, !plan.isEnough { shortfall(plan) }
                }
                .padding(.horizontal, DustyTheme.gutter)
                .padding(.vertical, 18)
                .animation(DustyTheme.revealSpring, value: viewModel.roomGoal)
            }
            .scrollIndicators(.never)
            bottomBar
        }
        .task { await viewModel.refreshUsage() }
    }

    // MARK: - Amount

    /// The slider's range: from what one tap frees up to everything there is, suggestions
    /// included, so nobody asks for more than the Mac has.
    private var limits: ClosedRange<Double> {
        let most = Double(max(viewModel.totalReclaimableBytes, 5 * Self.gigabyte)) / Double(Self.gigabyte)
        return 1...max(5, most.rounded(.up))
    }

    private var goalInGigabytes: Binding<Double> {
        Binding(
            get: { min(limits.upperBound, Double(viewModel.roomGoal) / Double(Self.gigabyte)) },
            set: { viewModel.roomGoal = Int64($0.rounded()) * Self.gigabyte }
        )
    }

    private var amount: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.t("room.need", "Free up"))
                .font(.system(size: 13))
                .foregroundStyle(DustyTheme.inkSoft)
            HStack(alignment: .center, spacing: 12) {
                BigBytes(bytes: viewModel.roomGoal, size: 40)
                Spacer()
                step("minus", by: -5, label: L10n.t("room.less", "5 GB less"))
                step("plus", by: 5, label: L10n.t("room.more", "5 GB more"))
            }
            DustSlider(value: goalInGigabytes, range: limits)
                .accessibilityLabel(L10n.t("room.need", "Free up"))
                .accessibilityValue(Bytes.whole(viewModel.roomGoal))
                .accessibilityAdjustableAction { direction in
                    change(by: direction == .increment ? 5 : -5)
                }
        }
    }

    private func change(by gigabytes: Int64) {
        let current = viewModel.roomGoal / Self.gigabyte
        let next = min(Int64(limits.upperBound), max(1, current + gigabytes))
        viewModel.roomGoal = next * Self.gigabyte
    }

    private func step(_ symbol: String, by gigabytes: Int64, label: String) -> some View {
        Button { change(by: gigabytes) } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 14)
        }
        .buttonStyle(DustySecondaryButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: - What goes

    private var pickedList: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L10n.t("room.goes", "This can go"), detail: Bytes.format(plan?.pickedBytes ?? 0))
            VStack(spacing: 0) {
                ForEach(groups, id: \.comeback) { group in
                    if group.comeback != groups.first?.comeback { Hairline(leading: 14) }
                    groupRow(group.comeback, items: group.items)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous))
            .dustyCard()
        }
    }

    private func groupRow(_ comeback: Comeback, items: [ResolvedPath]) -> some View {
        let isExpanded = expanded.contains(comeback)
        let taken = items.filter { !viewModel.planRemoved.contains($0.id) }
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DustyTheme.revealSpring) {
                    if isExpanded { expanded.remove(comeback) } else { expanded.insert(comeback) }
                }
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: comeback.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(comeback == .never ? DustyTheme.danger : DustyTheme.inkSoft)
                        .frame(width: 18)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(comeback == .never ? L10n.t("room.trash", "Trash older than 30 days") : comeback.label)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DustyTheme.ink)
                            .lineLimit(1)
                        Text(names(in: items))
                            .font(.system(size: 11.5))
                            .foregroundStyle(DustyTheme.inkSoft)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Text(Bytes.format(taken.reduce(0) { $0 + $1.estimatedBytes }))
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(DustyTheme.ink)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DustyTheme.faint)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .buttonStyle(DustyRowButtonStyle())
            .accessibilityElement(children: .combine)

            if isExpanded {
                ForEach(items.prefix(Self.firstItems)) { item in
                    if let target = CleanupTargetRegistry.target(id: item.targetID) {
                        PathRow(path: item, target: target, isOn: !viewModel.planRemoved.contains(item.id)) {
                            viewModel.togglePlanned(item)
                        }
                    }
                }
                if items.count > Self.firstItems {
                    Text(L10n.f("room.andMore", "and %1$d smaller ones, %2$@", items.count - Self.firstItems,
                                Bytes.format(items.dropFirst(Self.firstItems).reduce(0) { $0 + $1.estimatedBytes })))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.faint)
                        .padding(.leading, 43)
                        .padding(.top, 4)
                        .padding(.bottom, 10)
                }
            }
        }
    }

    /// "npm Cache, Homebrew Downloads and 3 more", largest first.
    private func names(in items: [ResolvedPath]) -> String {
        var totals: [String: Int64] = [:]
        for item in items { totals[item.targetID, default: 0] += item.estimatedBytes }
        let ordered = totals.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .compactMap { CleanupTargetRegistry.target(id: $0.key)?.localizedName }
        return MemoryText.names(ordered)
    }

    // MARK: - Not enough

    private func shortfall(_ plan: RoomPlanner.Plan) -> some View {
        let missing = max(0, viewModel.roomGoal - bytes)
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                SectionHeader(title: missing > 0
                              ? L10n.f("room.missing", "%@ still missing", Bytes.format(missing))
                              : L10n.t("room.reached", "That is enough"))
                Text(plan.suggestions.isEmpty
                     ? L10n.t("room.noMore", "Dusty found nothing else that is large. The rest of the disk is your own files.")
                     : L10n.t("room.yourCall", "These are large, but only you can say if you still need them."))
                    .font(.system(size: 12))
                    .foregroundStyle(DustyTheme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !plan.suggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(plan.suggestions) { item in
                        if let target = CleanupTargetRegistry.target(id: item.targetID) {
                            SuggestionRow(item: item, target: target, isOn: viewModel.planAdded.contains(item.id)) {
                                viewModel.togglePlanned(item)
                            }
                            if item.id != plan.suggestions.last?.id { Hairline(leading: 40) }
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous))
                .dustyCard()
            }
        }
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        ActionBar(
            title: L10n.f("level.bar.selected", "%@ selected", Bytes.format(bytes)),
            detail: L10n.f("level.bar.after", "%@ free afterwards",
                           Bytes.format(viewModel.projectedFreeBytes(afterReclaiming: bytes)))
        ) {
            Button {
                viewModel.requestPlanClean()
            } label: {
                HStack(spacing: 6) {
                    if viewModel.cleaningSource == .plan {
                        Spinner(size: 12)
                        Text(L10n.t("hero.cleaning", "Cleaning…"))
                    } else {
                        Text(settings.dryRunDefault ? L10n.t("level.bar.preview", "Preview") : L10n.t("level.clean", "Clean"))
                    }
                }
            }
            .buttonStyle(DustyPrimaryButtonStyle(compact: true))
            .disabled(items.isEmpty || viewModel.isCleaning)
        }
    }
}

/// A large item only a person can judge: what it is, and that it is gone for good.
private struct SuggestionRow: View {
    let item: ResolvedPath
    let target: CleanupTarget
    let isOn: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 10) {
                DustyCheckbox(state: isOn ? .on : .off)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DustyTheme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(item.displayName == target.localizedName
                         ? target.comeback.label
                         : [target.localizedName, target.comeback.label].joined(separator: ". "))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.inkSoft)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(Bytes.format(item.estimatedBytes))
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(DustyTheme.ink)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .buttonStyle(DustyRowButtonStyle())
        .help(item.path)
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOn ? L10n.t("a11y.selected", "selected") : L10n.t("a11y.notSelected", "not selected"))
    }
}

/// A slider in the look of the disk bar: dust up to the handle.
struct DustSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    @State private var isDragging = false

    private var fraction: CGFloat {
        CGFloat((min(range.upperBound, max(range.lowerBound, value)) - range.lowerBound)
                / max(0.0001, range.upperBound - range.lowerBound))
    }

    var body: some View {
        GeometryReader { geometry in
            let knob: CGFloat = 20
            let travel = max(1, geometry.size.width - knob)
            ZStack(alignment: .leading) {
                Capsule().fill(DustyTheme.inset).frame(height: 6)
                Capsule().fill(DustyTheme.dust)
                    .overlay(Capsule().strokeBorder(DustyTheme.dustEdge, lineWidth: 1))
                    .frame(width: knob / 2 + travel * fraction, height: 6)
                Circle()
                    .fill(DustyTheme.elevated)
                    .overlay(Circle().strokeBorder(DustyTheme.ink, lineWidth: 2))
                    .frame(width: knob, height: knob)
                    .scaleEffect(isDragging ? 1.1 : 1)
                    .offset(x: travel * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        isDragging = true
                        let share = min(1, max(0, (drag.location.x - knob / 2) / travel))
                        value = range.lowerBound + Double(share) * (range.upperBound - range.lowerBound)
                    }
                    .onEnded { _ in isDragging = false }
            )
            .animation(DustyTheme.pressSpring, value: isDragging)
        }
        .frame(height: 26)
        .accessibilityElement()
    }
}
