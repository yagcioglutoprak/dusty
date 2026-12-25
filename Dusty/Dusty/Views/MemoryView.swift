import SwiftUI
import AppKit
import CleanerEngine

// MARK: - Pressure

extension MemoryPressure {
    /// Pill text beside "Memory".
    var label: String {
        switch self {
        case .normal: return L10n.t("memory.pressure.normal", "Normal")
        case .warning: return L10n.t("memory.pressure.warning", "Elevated")
        case .critical: return L10n.t("memory.pressure.critical", "High")
        }
    }

    /// The same, as a sentence for places without the "Memory" heading.
    var sentence: String {
        switch self {
        case .normal: return L10n.t("memory.pressure.normalSentence", "Pressure is normal")
        case .warning: return L10n.t("memory.pressure.warningSentence", "Pressure is elevated")
        case .critical: return L10n.t("memory.pressure.criticalSentence", "Pressure is high")
        }
    }

    var tint: Color {
        switch self {
        case .normal: return DustyTheme.success
        case .warning: return DustyTheme.warn
        case .critical: return DustyTheme.danger
        }
    }
}

extension MemorySnapshot {
    /// App, wired, compressed, and cached memory as bar slices; the empty
    /// track after them is memory holding nothing at all.
    var barSegments: [CapacityBar.Segment] {
        guard totalBytes > 0 else { return [] }
        let share = { (bytes: Int64) in Double(bytes) / Double(totalBytes) }
        return [
            CapacityBar.Segment(id: "app", fraction: share(appBytes), color: DustyTheme.memoryApps),
            CapacityBar.Segment(id: "wired", fraction: share(wiredBytes), color: DustyTheme.memorySystem),
            CapacityBar.Segment(id: "compressed", fraction: share(compressedBytes), color: DustyTheme.memoryCompressed),
            CapacityBar.Segment(id: "cached", fraction: share(cachedFilesBytes), color: DustyTheme.memoryCached),
        ]
    }
}

/// Wording shared by the memory views.
enum MemoryText {
    /// "2 hours", "45 minutes": how long, rounded to one unit.
    static func duration(_ seconds: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.maximumUnitCount = 1
        formatter.allowedUnits = seconds >= 86400 ? [.day, .hour] : (seconds >= 3600 ? [.hour, .minute] : [.minute])
        return formatter.string(from: max(60, seconds)) ?? ""
    }

    /// "Slack, Figma, and 2 more": at most three names, then a count.
    static func names(_ names: [String]) -> String {
        guard names.count > 3 else { return names.formatted(.list(type: .and)) }
        let shown = Array(names.prefix(2)) + [L10n.f("memory.names.more", "%d more", names.count - 2)]
        return shown.formatted(.list(type: .and))
    }

    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}

// MARK: - Home card

/// Memory on the home screen: how much is in use, how hard macOS is working for it, and,
/// when idle apps are sitting on some of it, a button that goes straight to the
/// confirmation. The rest of the card opens the memory screen.
struct MemoryCard: View {
    @ObservedObject var memory: MemoryModel
    let onOpen: () -> Void
    let onFreeUp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: L10n.t("memory.title", "Memory"))
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(headline)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DustyTheme.ink)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        detail
                    }
                    Spacer(minLength: 4)
                    trailing
                }
                if let snapshot = memory.snapshot {
                    CapacityBar(segments: snapshot.barSegments, height: 6)
                        .accessibilityHidden(true)
                }
            }
            .padding(14)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .dustyCard()
            .accessibilityElement(children: .contain)
            .accessibilityAction(.default, onOpen)
        }
    }

    private var headline: String {
        guard let snapshot = memory.snapshot else { return L10n.t("memory.reading", "Reading memory…") }
        return L10n.f("memory.card.inUse", "%1$@ of %2$@ in use",
                      Bytes.memory(snapshot.usedBytes), Bytes.memory(snapshot.totalBytes))
    }

    @ViewBuilder private var detail: some View {
        let idle = memory.suggestedApps
        if !idle.isEmpty {
            Text(L10n.f("memory.card.idleApps", "Not used lately: %@", MemoryText.names(idle.map(\.name))))
                .font(.system(size: 11.5))
                .foregroundStyle(DustyTheme.inkSoft)
                .lineLimit(1)
        } else if let snapshot = memory.snapshot {
            Text(snapshot.swapUsedBytes >= 512 * 1_048_576
                 ? L10n.f("memory.card.withSwap", "%1$@ · %2$@ swap", snapshot.pressure.sentence,
                          Bytes.memory(snapshot.swapUsedBytes))
                 : snapshot.pressure.sentence)
                .font(.system(size: 11.5))
                .foregroundStyle(snapshot.pressure == .normal ? DustyTheme.inkSoft : snapshot.pressure.tint)
                .lineLimit(1)
        }
    }

    @ViewBuilder private var trailing: some View {
        if memory.isQuitting {
            Spinner(size: 14)
        } else if memory.suggestedBytes > 0 {
            Button(action: onFreeUp) {
                Text(L10n.f("memory.hero.free", "Free up %@", Bytes.memory(memory.suggestedBytes)))
                    .monospacedDigit()
            }
            .buttonStyle(DustySecondaryButtonStyle())
            .fixedSize()
            .help(L10n.t("memory.card.freeHelp", "Quit the apps you have not used lately. Dusty lists them and asks first."))
        } else {
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(DustyTheme.faint)
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Screen

/// Memory, app by app: what is in use, what macOS thinks of it, and the apps
/// holding the most, with the idle ones already ticked. Quitting always goes
/// through a confirmation, uses the app's own Quit, and can be undone by
/// reopening from the receipt.
struct MemoryView: View {
    @ObservedObject var memory: MemoryModel
    @ObservedObject var viewModel: DustyViewModel
    @ObservedObject var settings: AppSettings
    @State private var showsAll = false

    /// Apps listed before "Show all".
    private static let collapsedCount = 8

    private var visibleApps: [RunningAppMemory] {
        showsAll ? memory.apps : Array(memory.apps.prefix(Self.collapsedCount))
    }

    var body: some View {
        VStack(spacing: 0) {
            NavHeader(title: L10n.t("memory.title", "Memory"), subtitle: subtitle, onBack: { viewModel.goHome() }) {
                // Only a way out of the suggestions: "quit everything" is never
                // one click away.
                if !memory.selection.isEmpty {
                    Button(L10n.t("level.selectNone", "Select None")) {
                        withAnimation(.easeOut(duration: 0.15)) { memory.clearSelection() }
                    }
                    .buttonStyle(DustySecondaryButtonStyle())
                }
            }
            Hairline()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    MemoryHeroCard(memory: memory, settings: settings)
                    if let error = memory.errorMessage {
                        InlineBanner(tint: DustyTheme.danger, title: error, onDismiss: { memory.errorMessage = nil })
                    }
                    appsSection
                    if !memory.backgroundProcesses.isEmpty {
                        backgroundSection
                    }
                    Text(L10n.t("memory.footnote",
                                "Dusty quits apps the way ⌘Q does and never force quits. It doesn’t run purge either: macOS already hands cached memory back the moment an app needs it."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, DustyTheme.gutter)
                .padding(.vertical, 14)
                // Leave room for the receipt so it never hides the last row.
                .padding(.bottom, memory.receipt == nil ? 0 : 64)
                .animation(DustyTheme.revealSpring, value: memory.errorMessage)
            }
            .scrollIndicators(.never)
            bottomBar
        }
        .onAppear { memory.setLive(true) }
        .onDisappear { memory.setLive(false) }
    }

    private var subtitle: String {
        guard let snapshot = memory.snapshot else { return L10n.t("memory.reading", "Reading memory…") }
        return L10n.f("memory.subtitle", "%@ of RAM · updates live", Bytes.memory(snapshot.totalBytes))
    }

    // MARK: Apps

    private var appsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(
                title: L10n.t("memory.apps", "Apps"),
                detail: memory.apps.isEmpty ? nil : Bytes.memory(memory.totalAppBytes)
            )
            if !memory.hasLoadedApps {
                HStack(spacing: 8) {
                    Spinner(size: 13)
                    Text(L10n.t("memory.apps.loading", "Measuring apps…"))
                        .font(.system(size: 13))
                        .foregroundStyle(DustyTheme.inkSoft)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .dustyCard()
            } else if memory.apps.isEmpty {
                Text(L10n.t("memory.apps.none", "No apps are open."))
                    .font(.system(size: 13))
                    .foregroundStyle(DustyTheme.inkSoft)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 22)
                    .dustyCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(visibleApps.enumerated()), id: \.element.id) { index, app in
                        AppMemoryRow(
                            app: app,
                            isSelected: memory.selection.contains(app.id),
                            isSuggested: memory.suggestedIDs.contains(app.id),
                            growth: memory.growth[app.id],
                            isQuitting: memory.quittingIDs.contains(app.id),
                            onToggle: { memory.toggle(app.id) },
                            onQuit: { memory.requestQuit([app.id]) },
                            onRelaunch: { memory.requestRelaunch(app) }
                        )
                        if index < visibleApps.count - 1 {
                            Hairline(leading: 70)
                        }
                    }
                    if memory.apps.count > Self.collapsedCount {
                        Hairline()
                        Button {
                            withAnimation(DustyTheme.revealSpring) { showsAll.toggle() }
                        } label: {
                            Text(showsAll
                                 ? L10n.t("memory.apps.showFewer", "Show fewer")
                                 : L10n.f("memory.apps.showAll", "Show all %d apps", memory.apps.count))
                                .font(.system(size: 12, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(DustyLinkButtonStyle())
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous))
                .dustyCard()
            }
        }
    }

    // MARK: Other processes

    private var backgroundSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: L10n.t("memory.background", "Other processes"))
            VStack(spacing: 0) {
                ForEach(Array(memory.backgroundProcesses.enumerated()), id: \.element.id) { index, process in
                    HStack(spacing: 11) {
                        IconTile(symbol: "terminal", size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(process.name)
                                .font(.system(size: 13))
                                .lineLimit(1)
                            Text((process.id as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 11.5))
                                .foregroundStyle(DustyTheme.faint)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Text(Bytes.memory(process.footprintBytes))
                            .font(.system(size: 13).monospacedDigit())
                            .foregroundStyle(DustyTheme.inkSoft)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .help(process.id)
                    .accessibilityElement(children: .combine)
                    if index < memory.backgroundProcesses.count - 1 {
                        Hairline(leading: 49)
                    }
                }
            }
            .dustyCard()
            Text(L10n.t("memory.background.note",
                        "These are not apps, so Dusty leaves them alone. Stop them where you started them."))
                .font(.system(size: 11.5))
                .foregroundStyle(DustyTheme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        let bytes = memory.selectedBytes
        let count = memory.selectedApps.count
        return ActionBar(
            title: bytes > 0
                ? L10n.f("level.bar.selected", "%@ selected", Bytes.memory(bytes))
                : L10n.t("level.bar.nothing", "Nothing selected"),
            detail: count > 0
                ? L10n.f("memory.bar.apps", "%d apps, each can ask to save first", count)
                : L10n.t("memory.bar.pick", "Tick the apps you want to quit")
        ) {
            Button {
                memory.requestQuit()
            } label: {
                HStack(spacing: 6) {
                    if memory.isQuitting {
                        Spinner(size: 12)
                        Text(L10n.t("memory.quitting", "Quitting…"))
                    } else {
                        Text(L10n.t("memory.quit", "Quit"))
                    }
                }
            }
            .buttonStyle(DustyPrimaryButtonStyle(compact: true))
            .disabled(count == 0 || memory.isQuitting)
            .accessibilityLabel(L10n.t("memory.a11y.quitSelected", "Quit the selected apps"))
        }
    }
}

// MARK: - Hero

/// The top of the memory screen: memory in use against the total, split the
/// way Activity Monitor splits it, the last hour at a glance, and the one
/// action worth taking (or the reassurance that there is none).
private struct MemoryHeroCard: View {
    @ObservedObject var memory: MemoryModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            usage
                .padding(16)
            Hairline()
            status
                .padding(16)
        }
        .dustyCard()
    }

    @ViewBuilder private var usage: some View {
        if let snapshot = memory.snapshot {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    BigBytes(bytes: snapshot.usedBytes, size: 34, memory: true)
                    Text(L10n.f("memory.hero.usedOf", "used of %@", Bytes.memory(snapshot.totalBytes)))
                        .font(.system(size: 13))
                        .foregroundStyle(DustyTheme.inkSoft)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    StatusPill(text: snapshot.pressure.label, tint: snapshot.pressure.tint)
                        .help(L10n.t("memory.pressure.help",
                                     "Memory pressure: how hard macOS is working to find memory. This, not free memory, says whether the Mac needs more."))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.t("memory.title", "Memory"))
                .accessibilityValue(L10n.f("memory.a11y.value", "%1$@ used of %2$@, %3$@",
                                           Bytes.memory(snapshot.usedBytes), Bytes.memory(snapshot.totalBytes),
                                           snapshot.pressure.sentence))

                CapacityBar(segments: snapshot.barSegments, height: 10)
                    .accessibilityHidden(true)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    GridRow {
                        LegendItem(color: DustyTheme.memoryApps, label: L10n.t("memory.legend.apps", "Apps"),
                                   value: Bytes.memory(snapshot.appBytes))
                        LegendItem(color: DustyTheme.memoryCompressed, label: L10n.t("memory.legend.compressed", "Compressed"),
                                   value: Bytes.memory(snapshot.compressedBytes))
                    }
                    GridRow {
                        LegendItem(color: DustyTheme.memorySystem, label: L10n.t("memory.legend.wired", "System"),
                                   value: Bytes.memory(snapshot.wiredBytes))
                            .help(L10n.t("memory.legend.wiredHelp", "Wired memory: held by macOS itself, never swapped out."))
                        LegendItem(color: DustyTheme.memoryCached, label: L10n.t("memory.legend.cached", "Cached files"),
                                   value: Bytes.memory(snapshot.cachedFilesBytes))
                            .help(L10n.t("memory.legend.cachedHelp", "Recently used files kept in spare memory. macOS hands it to any app that asks, instantly."))
                    }
                }

                if memory.usageHistory.count >= 2 {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(L10n.t("memory.hero.lastHour", "In use, last hour"))
                            Spacer()
                            if snapshot.swapUsedBytes > 0 {
                                Text(L10n.f("memory.hero.swap", "Swap %@", Bytes.memory(snapshot.swapUsedBytes)))
                                    .monospacedDigit()
                                    .help(L10n.t("memory.hero.swapHelp", "Memory moved to disk to make room. A lot of it, while pressure is up, is when a Mac feels slow."))
                            }
                        }
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.faint)
                        MemorySparkline(points: memory.usageHistory, now: snapshot.sampledAt, tint: DustyTheme.ink)
                            .frame(height: 30)
                            .accessibilityHidden(true)
                    }
                }
            }
        } else {
            HStack(spacing: 8) {
                Spinner(size: 13)
                Text(L10n.t("memory.reading", "Reading memory…"))
                    .font(.system(size: 13))
                    .foregroundStyle(DustyTheme.inkSoft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var status: some View {
        let suggested = memory.suggestedApps
        if !suggested.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        BigBytes(bytes: memory.suggestedBytes, size: 22, memory: true)
                        Text(L10n.t("memory.hero.idleHeld", "held by idle apps"))
                            .font(.system(size: 13))
                            .foregroundStyle(DustyTheme.inkSoft)
                    }
                    Text(L10n.f("memory.hero.idleNames", "Not used for at least %1$@: %2$@.",
                                MemoryText.duration(TimeInterval(settings.memoryIdleMinutes) * 60),
                                MemoryText.names(suggested.map(\.name))))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Button {
                    memory.requestQuit(Set(suggested.map(\.id)))
                } label: {
                    HStack(spacing: 7) {
                        if memory.isQuitting {
                            Spinner(size: 13)
                            Text(L10n.t("memory.quitting", "Quitting…"))
                        } else {
                            Text(L10n.f("memory.hero.free", "Free up %@", Bytes.memory(memory.suggestedBytes)))
                                .monospacedDigit()
                        }
                    }
                }
                .buttonStyle(DustyPrimaryButtonStyle())
                .disabled(memory.isQuitting)
            }
        } else if let snapshot = memory.snapshot, snapshot.pressure > .normal {
            verdict(tint: snapshot.pressure.tint,
                    title: L10n.t("memory.hero.tight.title", "Memory is tight"),
                    body: L10n.t("memory.hero.tight.body",
                                 "Quitting an app you are not using gives its memory back right away. Tick one below."))
        } else if memory.snapshot != nil {
            verdict(tint: DustyTheme.ink,
                    title: L10n.t("memory.hero.fine.title", "Memory is in good shape"),
                    body: L10n.t("memory.hero.fine.body",
                                 "macOS keeps spare memory busy caching files and hands it back the moment an app needs it. There is nothing to free up."))
        }
    }

    private func verdict(tint: Color, title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
            Text(body)
                .font(.system(size: 12))
                .foregroundStyle(DustyTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Memory in use over the last hour, as a filled line. The time axis is fixed
/// to the hour, so a freshly started Dusty draws a short line at the right.
private struct MemorySparkline: View {
    let points: [MemoryUsagePoint]
    let now: Date
    let tint: Color
    var span: TimeInterval = 3600

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            // The axis hugs the readings with at least a 30-point span: a climb
            // reads as a climb, and a steady Mac draws a steady line instead of
            // its noise blown up to fill the box.
            let fractions = points.map { min(1, max(0, $0.usedFraction)) }
            let bottom = max(0, (fractions.min() ?? 0) - 0.1)
            let top = min(1, max((fractions.max() ?? 1) + 0.05, bottom + 0.3))
            let plotted = points.map { point -> CGPoint in
                let x = (1 - CGFloat(now.timeIntervalSince(point.date) / span)) * size.width
                let share = (min(top, max(bottom, point.usedFraction)) - bottom) / max(0.05, top - bottom)
                let y = (1 - CGFloat(share)) * (size.height - 2) + 1
                return CGPoint(x: min(size.width, max(0, x)), y: y)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(DustyTheme.inset)
                if let first = plotted.first, let last = plotted.last {
                    Path { path in
                        path.move(to: CGPoint(x: first.x, y: size.height))
                        for point in plotted { path.addLine(to: point) }
                        path.addLine(to: CGPoint(x: last.x, y: size.height))
                        path.closeSubpath()
                    }
                    .fill(tint.opacity(0.10))
                    Path { path in
                        path.move(to: first)
                        for point in plotted.dropFirst() { path.addLine(to: point) }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }
}

// MARK: - App row

/// One app: a checkbox, its icon and name, what it is doing, and its memory
/// (helpers included). An app that keeps growing gets a Relaunch button.
private struct AppMemoryRow: View {
    let app: RunningAppMemory
    let isSelected: Bool
    let isSuggested: Bool
    let growth: MemoryGrowth?
    let isQuitting: Bool
    let onToggle: () -> Void
    let onQuit: () -> Void
    let onRelaunch: () -> Void

    private var status: (text: String, tint: Color) {
        let base: (text: String, tint: Color)
        if app.isFrontmost {
            base = (L10n.t("memory.row.frontmost", "In use now"), DustyTheme.faint)
        } else if app.isUsingMicrophone {
            base = (L10n.t("memory.row.microphone", "Using the microphone"), DustyTheme.inkSoft)
        } else if app.isPlayingAudio {
            base = (L10n.t("memory.row.audio", "Playing audio"), DustyTheme.inkSoft)
        } else if let growth {
            base = (L10n.f("memory.row.grew", "Grew by %1$@ in %2$@", Bytes.memory(growth.grownBytes),
                           MemoryText.duration(Date().timeIntervalSince(growth.since))), DustyTheme.warn)
        } else if isSuggested {
            base = (L10n.f("memory.row.idle", "Not used for %@",
                           MemoryText.duration(Date().timeIntervalSince(app.idleSince))),
                    DustyTheme.accent)
        } else if let last = app.lastActiveAt {
            base = (L10n.f("memory.row.lastUsed", "Last used %@", RelativeTime.label(for: last)), DustyTheme.faint)
        } else {
            base = (L10n.t("memory.row.background", "In the background"), DustyTheme.faint)
        }
        // A growth line is long enough on its own; the Relaunch button sits beside it.
        guard app.processCount > 1, growth == nil || app.isFrontmost || app.isPlayingAudio || app.isUsingMicrophone else {
            return base
        }
        return (text: L10n.f("memory.row.withProcesses", "%1$@ · %2$@", base.text,
                             L10n.f("memory.row.processes", "%d processes", app.processCount)),
                tint: base.tint)
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onToggle) {
                HStack(spacing: 10) {
                    DustyCheckbox(state: isSelected ? .on : .off)
                    icon
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(isSelected ? DustyTheme.ink : DustyTheme.ink.opacity(0.85))
                            .lineLimit(1)
                        Text(status.text)
                            .font(.system(size: 11.5))
                            .foregroundStyle(status.tint)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    if isQuitting {
                        Spinner(size: 12)
                    }
                    Text(Bytes.memory(app.footprintBytes))
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(isSelected ? DustyTheme.ink : DustyTheme.inkSoft)
                        .contentTransition(.numericText())
                }
                .padding(.leading, 12)
                .padding(.trailing, showsRelaunch ? 8 : 14)
                .padding(.vertical, 8)
            }
            .buttonStyle(DustyRowButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityValue(isSelected ? L10n.t("a11y.selected", "selected") : L10n.t("a11y.notSelected", "not selected"))

            if showsRelaunch {
                Button(L10n.t("memory.relaunch", "Relaunch"), action: onRelaunch)
                    .buttonStyle(DustySecondaryButtonStyle())
                    .help(L10n.t("memory.relaunchHelp", "Quit and reopen it. Most apps pick up where they left off, with their memory back to a fresh start."))
                    .padding(.trailing, 12)
                    .disabled(isQuitting)
            }
        }
        .contextMenu {
            Button(L10n.f("memory.menu.quit", "Quit %@", app.name), action: onQuit)
            if app.bundleURL != nil {
                Button(L10n.f("memory.menu.relaunch", "Relaunch %@", app.name), action: onRelaunch)
            }
            if let url = app.bundleURL {
                Divider()
                Button(L10n.t("common.revealInFinder", "Reveal in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }

    /// Growing apps get a Relaunch button, except the ones whose work would end
    /// with them (terminals, VMs, calls): those keep it in the context menu only.
    private var showsRelaunch: Bool { growth != nil && app.bundleURL != nil && !app.isNeverSuggested }

    @ViewBuilder private var icon: some View {
        if let image = app.icon {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
        } else {
            IconTile(symbol: "app", size: 26)
        }
    }
}

// MARK: - Confirmation

/// The last gate before quitting (or relaunching): which apps, how much
/// memory, and what it means (their own Quit, save prompts included, and a way
/// back).
struct MemoryQuitSheet: View {
    let apps: [RunningAppMemory]
    let availableBefore: Int64
    let availableAfter: Int64
    /// Relaunch one app instead of quitting: it opens again on its own, so
    /// there is no Reopen and no lasting change to available memory.
    var relaunch = false
    var growth: MemoryGrowth? = nil
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private var bytes: Int64 { apps.reduce(0) { $0 + $1.footprintBytes } }

    private var title: String {
        if relaunch, let app = apps.first {
            return L10n.f("memory.confirm.relaunchTitle", "Relaunch %@?", app.name)
        }
        return L10n.f("memory.confirm.title", "Quit %d apps?", apps.count)
    }

    private var subtitle: String {
        if relaunch {
            if let growth {
                return L10n.f("memory.row.grew", "Grew by %1$@ in %2$@", Bytes.memory(growth.grownBytes),
                              MemoryText.duration(Date().timeIntervalSince(growth.since)))
            }
            return L10n.f("memory.confirm.relaunchSubtitle", "It is holding %@", Bytes.memory(bytes))
        }
        return L10n.f("memory.confirm.subtitle", "Frees about %@ of memory", Bytes.memory(bytes))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(DustyTheme.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(DustyTheme.inkSoft)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)

                if !relaunch {
                    availableRow
                }

                if !relaunch {
                    Group {
                        if apps.count > 4 {
                            ScrollView { appList }
                                .frame(height: 118)
                        } else {
                            appList
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DustyTheme.inset))
                }

                VStack(alignment: .leading, spacing: 7) {
                    if relaunch {
                        note(symbol: "arrow.clockwise",
                             text: L10n.t("memory.confirm.relaunchNote", "It quits the way ⌘Q quits it, then opens again in the background. Most apps bring their windows back."))
                        note(symbol: "hand.raised",
                             text: L10n.t("memory.confirm.relaunchSaveNote", "If it has unsaved work, it asks you first."))
                    } else {
                        note(symbol: "hand.raised",
                             text: L10n.t("memory.confirm.saveNote", "Each app quits the way ⌘Q quits it. Apps with unsaved work ask you first."))
                        note(symbol: "arrow.uturn.backward",
                             text: L10n.t("memory.confirm.reopenNote", "Reopen them from the receipt for a few seconds."))
                    }
                    note(symbol: "checkmark.shield",
                         text: L10n.t("memory.confirm.safeNote", "Nothing is force quit, and no files are touched."))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 18)

            HStack(spacing: 10) {
                Button(L10n.t("common.cancel", "Cancel"), action: onCancel)
                    .buttonStyle(DustySecondaryButtonStyle(fullWidth: true))
                    .keyboardShortcut(.cancelAction)
                Button(action: onConfirm) {
                    Text(relaunch
                         ? L10n.t("memory.relaunch", "Relaunch")
                         : L10n.f("memory.confirm.action", "Quit %d apps", apps.count))
                }
                .buttonStyle(DustyPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
        .dustySheet()
    }

    private var availableRow: some View {
        HStack(spacing: 8) {
            Text(L10n.t("memory.confirm.available", "Available memory"))
                .foregroundStyle(DustyTheme.inkSoft)
            Spacer()
            Text(Bytes.memory(availableBefore))
                .foregroundStyle(DustyTheme.inkSoft)
            Image(systemName: "arrow.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(DustyTheme.faint)
            Text(L10n.f("memory.confirm.about", "about %@", Bytes.memory(availableAfter)))
                .fontWeight(.semibold)
                .foregroundStyle(DustyTheme.success)
        }
        .font(.system(size: 13).monospacedDigit())
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DustyTheme.inset))
        .accessibilityElement(children: .combine)
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(apps) { app in
                HStack(spacing: 8) {
                    if let image = app.icon {
                        Image(nsImage: image)
                            .resizable()
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                    }
                    Text(app.name)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(Bytes.memory(app.footprintBytes))
                        .monospacedDigit()
                        .foregroundStyle(DustyTheme.inkSoft)
                }
                .font(.system(size: 11.5))
            }
        }
        .padding(12)
    }

    private func note(symbol: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 16)
            Text(text)
                .font(.system(size: 11.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(DustyTheme.inkSoft)
    }
}

// MARK: - Receipt

/// What a quit did: memory freed and available before and after, anything that
/// stayed open (usually asking to save), and a Reopen that brings it all back
/// while its ring runs down.
struct MemoryToast: View {
    let receipt: MemoryQuitReceipt
    let reopenDeadline: Date?
    let reopenWindow: TimeInterval
    let onReopen: () -> Void
    let onDismiss: () -> Void

    private static let lingerSeconds: UInt64 = 12

    private var canReopen: Bool { reopenDeadline != nil }

    private var headline: String {
        if receipt.quit.isEmpty {
            return receipt.isRelaunch
                ? L10n.t("memory.toast.notRelaunched", "Nothing was relaunched")
                : L10n.t("memory.toast.nothingQuit", "No apps quit")
        }
        if receipt.isRelaunch {
            return L10n.f("memory.toast.relaunched", "Relaunched %@", receipt.quit.map(\.name).formatted(.list(type: .and)))
        }
        return L10n.f("memory.toast.freed", "%@ of memory freed", Bytes.memory(receipt.freedBytes))
    }

    private var detail: String {
        if !receipt.stillOpen.isEmpty {
            return L10n.f("memory.toast.stillOpen", "Still open: %@. It may be asking about unsaved work.",
                          receipt.stillOpen.formatted(.list(type: .and)))
        }
        if receipt.isRelaunch {
            return L10n.f("memory.toast.relaunchedBody", "It was holding %@.", Bytes.memory(receipt.freedBytes))
        }
        return L10n.f("memory.toast.available", "Available memory %1$@ → %2$@",
                      Bytes.memory(receipt.availableBefore), Bytes.memory(receipt.availableAfter))
    }

    var body: some View {
        HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(DustyTheme.inkSoft)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            Spacer(minLength: 6)

            if canReopen {
                Button(action: onReopen) {
                    HStack(spacing: 6) {
                        if let reopenDeadline {
                            CountdownRing(deadline: reopenDeadline, duration: reopenWindow, size: 13)
                        }
                        Text(L10n.t("memory.toast.reopen", "Reopen"))
                    }
                }
                .buttonStyle(DustySecondaryButtonStyle())
                .keyboardShortcut("z", modifiers: .command)
                .help(L10n.t("memory.toast.reopenHelp", "Open the apps again (⌘Z)"))
            } else {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(DustyIconButtonStyle(size: 24))
                .accessibilityLabel(L10n.t("common.dismiss", "Dismiss"))
            }
        }
        .padding(.vertical, 12)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .dustyToast()
        .task(id: "\(canReopen)-\(receipt.quit.count)-\(receipt.freedBytes)-\(receipt.stillOpen.count)") {
            guard !canReopen else { return }
            try? await Task.sleep(nanoseconds: Self.lingerSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            onDismiss()
        }
    }
}
