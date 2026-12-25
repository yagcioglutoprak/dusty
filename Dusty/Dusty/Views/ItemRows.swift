import SwiftUI
import AppKit
import CleanerEngine

/// One target in a list: tick it, read what happens after it is gone, or open it to see
/// every item inside.
struct TargetRow: View {
    let target: TargetScanResult
    let isExpanded: Bool
    let isHighlighted: Bool
    /// "Fills up again within 5 days", when the last clean showed that.
    let refillDays: Int?
    let quittableApp: (String) -> NSRunningApplication?
    let onQuit: (NSRunningApplication) -> Void
    let onToggleExpand: () -> Void
    let onSetAll: (Bool) -> Void
    let onTogglePath: (String) -> Void

    /// Rows shown so far, or nil for the first view: at most 30, and none too small to
    /// matter.
    @State private var visibleLimit: Int?

    /// An app holding less than this is not worth quitting.
    private static let worthQuittingBytes: Int64 = 50_000_000

    private var paths: [ResolvedPath] {
        target.resolvedPaths.sorted { $0.estimatedBytes > $1.estimatedBytes }
    }

    private var shownCount: Int {
        visibleLimit ?? min(30, max(3, target.resolvedPaths.filter { $0.estimatedBytes >= 1_000_000 }.count))
    }

    private var available: [ResolvedPath] { target.resolvedPaths.filter { $0.inUseBy == nil } }

    private var checkState: CheckState {
        CheckState(selected: target.selectedCount, total: available.filter { !$0.isUnknown || $0.isSelected }.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if isExpanded {
                details
                    .padding(.bottom, 8)
            }
        }
        .background(isHighlighted ? DustyTheme.dust.opacity(0.18) : .clear)
    }

    /// Folders Dusty does not know are ticked one by one, after a look at them.
    private func toggleAll() {
        if available.allSatisfy({ $0.isUnknown && !$0.isSelected }) {
            if !isExpanded { onToggleExpand() }
        } else {
            onSetAll(checkState != .on)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: toggleAll) {
                DustyCheckbox(state: checkState)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(available.isEmpty)
            .opacity(available.isEmpty ? 0.35 : 1)
            .accessibilityLabel(target.target.localizedName)
            .accessibilityValue(checkState.spoken)

            Button(action: onToggleExpand) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.target.localizedName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(DustyTheme.ink)
                            .lineLimit(1)
                        caption
                    }
                    Spacer(minLength: 6)
                    Text(Bytes.format(available.isEmpty ? target.totalBytes : target.availableBytes))
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(checkState == .off ? DustyTheme.faint : DustyTheme.ink)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DustyTheme.faint)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isExpanded
                               ? L10n.t("target.a11y.hide", "Hides the items")
                               : L10n.t("target.a11y.show", "Shows every item"))
        }
        .padding(.leading, 9)
        .padding(.trailing, 14)
        .padding(.vertical, 9)
    }

    @ViewBuilder private var caption: some View {
        let users = target.usedBy
        let busy = target.totalBytes - target.availableBytes
        if !users.isEmpty, available.isEmpty {
            captionText(L10n.f("target.inUse", "In use by %@", MemoryText.names(users)), DustyTheme.warn)
        } else if let first = users.first, busy >= Self.worthQuittingBytes {
            captionText(L10n.f("target.partlyInUse", "%1$@ more in use by %2$@", Bytes.format(busy),
                               users.count == 1 ? first : MemoryText.names(users)), DustyTheme.warn)
        } else if let refillDays {
            captionText(L10n.f("target.refills", "Full again %d days after the last clean", refillDays), DustyTheme.warn)
        } else {
            captionText(target.target.comeback.label,
                        target.target.comeback == .never ? DustyTheme.danger : DustyTheme.inkSoft)
        }
    }

    private func captionText(_ text: String, _ tint: Color) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(tint)
            .lineLimit(1)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(target.target.explanation)
                .font(.system(size: 12))
                .foregroundStyle(DustyTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 43)
                .padding(.trailing, 14)
                .padding(.bottom, 6)

            ForEach(target.usedBy, id: \.self) { name in
                let held = target.busyBytes[name] ?? 0
                if held >= Self.worthQuittingBytes, let app = quittableApp(name) { quitRow(name, holding: held, app: app) }
            }
            ForEach(paths.prefix(shownCount)) { path in
                PathRow(path: path, target: target.target) { onTogglePath(path.id) }
            }
            if paths.count > shownCount {
                Button(L10n.f("target.showMore", "Show %d more", paths.count - shownCount)) {
                    withAnimation(DustyTheme.revealSpring) { visibleLimit = shownCount + 200 }
                }
                .buttonStyle(DustyLinkButtonStyle(tint: DustyTheme.inkSoft))
                .font(.system(size: 12))
                .padding(.leading, 43)
                .padding(.vertical, 6)
            }
        }
    }

    private func quitRow(_ name: String, holding held: Int64, app: NSRunningApplication) -> some View {
        HStack(spacing: 8) {
            Text(L10n.f("target.quitToClean", "%1$@ is using %2$@ of this.", name, Bytes.format(held)))
                .font(.system(size: 12))
                .foregroundStyle(DustyTheme.warn)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(L10n.f("target.quit", "Quit %@", name)) { onQuit(app) }
                .buttonStyle(DustySecondaryButtonStyle())
        }
        .padding(.leading, 43)
        .padding(.trailing, 14)
        .padding(.vertical, 4)
    }
}

/// One item: its app or file name, where it lives, how long it was not touched, and what
/// deleting it gives back.
struct PathRow: View {
    let path: ResolvedPath
    let target: CleanupTarget
    var isOn: Bool? = nil
    let onToggle: () -> Void

    /// Rows older than this get an age hint; fresher ages are noise.
    private static let ageHintAfterDays: TimeInterval = 30 * 86400

    private var isFile: Bool { path.path.hasPrefix("/") }
    private var isTicked: Bool { (isOn ?? path.isSelected) && path.inUseBy == nil }

    private var app: AppNames.App? {
        target.id == "user-caches" ? AppNames.app(forFolder: path.displayName) : nil
    }

    private var icon: NSImage? {
        if let app { return app.icon }
        guard target.id == "desktop-app-caches", let name = path.displayName.split(separator: ":").first else { return nil }
        return AppNames.icon(named: String(name))
    }

    private var symbol: String {
        guard isFile else { return "shippingbox" }
        var isFolder: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: path.path, isDirectory: &isFolder)
        return exists && !isFolder.boolValue ? "doc" : "folder"
    }

    /// The one thing worth knowing about this item, if there is one.
    private var remark: (text: String, tint: Color)? {
        if let program = path.inUseBy {
            return (L10n.f("target.inUse", "In use by %@", program), DustyTheme.warn)
        }
        if path.isUnknown {
            return (L10n.t("path.unknown", "Dusty doesn’t know this one. Look inside before you tick it."), DustyTheme.warn)
        }
        if !path.keptPaths.isEmpty {
            return (L10n.f("path.keeps", "Keeps %d parts that are in use", path.keptPaths.count), DustyTheme.inkSoft)
        }
        if path.isMostlyShared {
            return (L10n.f("path.shared", "Looks like %@, but shares most of it with files that stay",
                           Bytes.format(path.onDiskBytes)), DustyTheme.inkSoft)
        }
        if let modified = path.lastModified, Date().timeIntervalSince(modified) > Self.ageHintAfterDays {
            return (L10n.f("path.untouchedSince", "Last used %@", RelativeTime.label(for: modified)), DustyTheme.faint)
        }
        return nil
    }

    var body: some View {
        Button(action: onToggle) {
            HStack(alignment: .center, spacing: 10) {
                DustyCheckbox(state: isTicked ? .on : .off)
                    .opacity(path.inUseBy == nil ? 1 : 0.35)
                ItemIcon(image: icon, symbol: symbol, size: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app?.name ?? path.displayName)
                        .font(.system(size: 12.5))
                        .foregroundStyle(isTicked ? DustyTheme.ink : DustyTheme.inkSoft)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if isFile {
                        Text((path.path as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: 11))
                            .foregroundStyle(DustyTheme.faint)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let remark {
                        Text(remark.text)
                            .font(.system(size: 11))
                            .foregroundStyle(remark.tint)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                Text(Bytes.format(path.estimatedBytes))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(DustyTheme.inkSoft)
            }
            .padding(.leading, 43)
            .padding(.trailing, 14)
            .padding(.vertical, 5)
        }
        .buttonStyle(DustyRowButtonStyle())
        .disabled(path.inUseBy != nil)
        .help(path.path)
        .contextMenu {
            if isFile {
                Button(L10n.t("common.revealInFinder", "Reveal in Finder")) {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path.path)])
                }
                Button(L10n.t("common.copyPath", "Copy Path")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(path.path, forType: .string)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isTicked ? L10n.t("a11y.selected", "selected") : L10n.t("a11y.notSelected", "not selected"))
        .accessibilityAddTraits(.isButton)
    }
}

extension CheckState {
    var spoken: String {
        switch self {
        case .on: return L10n.t("a11y.selected", "selected")
        case .off: return L10n.t("a11y.notSelected", "not selected")
        case .mixed: return L10n.t("a11y.partlySelected", "partly selected")
        }
    }
}

/// The bar at the bottom of a list: what a clean would take, and the button for it.
struct ActionBar<Action: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(DustyTheme.ink)
                        .contentTransition(.numericText())
                    Text(detail)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(DustyTheme.inkSoft)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                action()
            }
            .padding(.horizontal, DustyTheme.gutter)
            .frame(height: 58)
        }
        .background(DustyTheme.canvas)
    }
}

/// A compact search field on an inset capsule.
struct SearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(DustyTheme.faint)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(DustyTheme.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.t("level.clearFilter", "Clear filter"))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: DustyTheme.controlRadius, style: .continuous).fill(DustyTheme.inset))
    }
}
