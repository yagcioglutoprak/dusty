import SwiftUI
import CleanerEngine

/// The receipt after a clean, floating at the bottom of the panel: how much, and (while it
/// lasts) an Undo whose ring empties as the time runs out. Receipts that need no action
/// go away on their own.
struct ResultToast: View {
    let result: DeletionResult
    let style: ResultBannerStyle
    let undoDeadline: Date?
    let undoWindow: TimeInterval
    let onUndo: () -> Void
    let onDismiss: () -> Void

    @State private var showsSkipped = false

    /// How long a finished receipt stays up before it clears itself.
    private static let lingerSeconds: UInt64 = 12

    private var isDryRun: Bool {
        !result.entries.isEmpty && result.entries.allSatisfy(\.dryRun)
    }

    private var headline: String {
        let amount = Bytes.format(result.bytesFreed)
        if isDryRun { return L10n.f("toast.dryRun", "Dry run: %@ would be cleaned", amount) }
        if style == .trashed || result.bytesInTrash == result.bytesFreed, result.bytesInTrash > 0 {
            return L10n.f("toast.trashed", "%@ moved to Trash", amount)
        }
        return L10n.f("toast.cleaned", "%@ cleaned", amount)
    }

    private var detail: String {
        if isDryRun { return L10n.t("toast.dryRunBody", "Nothing was deleted.") }
        if result.bytesInTrash > 0 {
            return L10n.f("toast.inTrash", "%@ of it is in the Trash until you empty it.", Bytes.format(result.bytesInTrash))
        }
        if style == .undoable { return L10n.t("result.body.undoable", "Changed your mind? Put it back.") }
        return L10n.f("toast.freeSpace", "%@ free now", Bytes.format(result.freeSpaceAfter))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 11) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(headline)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DustyTheme.ink)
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

                if style == .undoable {
                    Button(action: onUndo) {
                        HStack(spacing: 6) {
                            if let undoDeadline {
                                CountdownRing(deadline: undoDeadline, duration: undoWindow, size: 13)
                            }
                            Text(L10n.t("common.undo", "Undo"))
                        }
                    }
                    .buttonStyle(DustySecondaryButtonStyle())
                    .keyboardShortcut("z", modifiers: .command)
                    .help(L10n.t("toast.undoHelp", "Put everything back (⌘Z)"))
                } else {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .buttonStyle(DustyIconButtonStyle(size: 24))
                    .accessibilityLabel(L10n.t("common.dismiss", "Dismiss"))
                }
            }

            if !result.skippedPaths.isEmpty { skipped }
        }
        .padding(.vertical, 12)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .dustyToast()
        .task(id: lingerKey) {
            guard style != .undoable else { return }
            try? await Task.sleep(nanoseconds: Self.lingerSeconds * 1_000_000_000)
            guard !Task.isCancelled, !showsSkipped else { return }
            onDismiss()
        }
    }

    /// Restarts the linger timer whenever the receipt changes state.
    private var lingerKey: String {
        "\(style)-\(result.bytesFreed)-\(result.freeSpaceAfter)"
    }

    private var skipped: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(L10n.f("result.skipped", "%d things stayed", result.skippedPaths.count)) {
                withAnimation(DustyTheme.revealSpring) { showsSkipped.toggle() }
            }
            .buttonStyle(DustyLinkButtonStyle(tint: DustyTheme.warn))
            .font(.system(size: 11.5))

            if showsSkipped {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(result.skippedPaths.enumerated()), id: \.offset) { _, item in
                            Text(L10n.f("result.skippedLine", "%1$@: %2$@",
                                        (item.path as NSString).abbreviatingWithTildeInPath, item.reason))
                                .font(.system(size: 11))
                                .foregroundStyle(DustyTheme.inkSoft)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 90)
            }
        }
    }
}
