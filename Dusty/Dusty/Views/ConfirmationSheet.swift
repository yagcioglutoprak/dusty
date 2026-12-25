import SwiftUI
import AppKit
import CleanerEngine

/// The last step before a clean: how much, exactly what, and what cannot be undone.
/// Every path is in the list. Drawn in-panel (never a system sheet) so the menu bar
/// window keeps focus while the user decides.
struct ConfirmationSheet: View {
    let request: CleanRequest
    let settings: AppSettings
    let onConfirm: () -> Void
    let onCancel: () -> Void

    private struct Group: Identifiable {
        let target: CleanupTarget
        let items: [ResolvedPath]
        var id: String { target.id }
        var bytes: Int64 { items.reduce(0) { $0 + $1.estimatedBytes } }
    }

    @State private var expanded: Set<String> = []

    private var groups: [Group] {
        Dictionary(grouping: request.items, by: \.targetID)
            .compactMap { id, items in
                CleanupTargetRegistry.target(id: id).map {
                    Group(target: $0, items: items.sorted { $0.estimatedBytes > $1.estimatedBytes })
                }
            }
            .sorted { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
    }

    /// Deleted at once: the Trash itself, and what goes through another tool.
    private var permanent: [Group] {
        request.withoutUndo ? groups : groups.filter { $0.target.bypassesTrash || $0.target.action != .files }
    }

    /// Kept in the Trash, so the space only comes back when the user empties it.
    private var toTrash: [Group] {
        guard settings.moveToTrashDefault, !request.withoutUndo else { return [] }
        return groups.filter { $0.target.comeback == .never && !$0.target.bypassesTrash && $0.target.action == .files }
    }

    private var isAllPermanent: Bool { permanent.count == groups.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(settings.dryRunDefault
                     ? L10n.f("confirm.title.dryRun", "Preview cleaning %@", Bytes.format(request.bytes))
                     : L10n.f("confirm.titleBytes", "Clean %@?", Bytes.format(request.bytes)))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(DustyTheme.ink)
                    .monospacedDigit()
                Text(summary)
                    .font(.system(size: 13))
                    .foregroundStyle(DustyTheme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            list
            if !settings.dryRunDefault { warnings }

            HStack(spacing: 10) {
                Button(L10n.t("common.cancel", "Cancel"), action: onCancel)
                    .buttonStyle(DustySecondaryButtonStyle(fullWidth: true))
                    .keyboardShortcut(.cancelAction)
                Button(action: onConfirm) {
                    Text(settings.dryRunDefault
                         ? L10n.t("confirm.action.dryRun", "Show what would go")
                         : L10n.f("hero.clean", "Clean %@", Bytes.format(request.bytes)))
                        .monospacedDigit()
                }
                .buttonStyle(DustyPrimaryButtonStyle(destructive: isAllPermanent && !settings.dryRunDefault))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .dustySheet()
    }

    private var summary: String {
        if settings.dryRunDefault { return L10n.t("confirm.dryRunNote", "Dry run: nothing will be deleted") }
        if request.withoutUndo {
            return L10n.t("confirm.noRoomForUndo",
                          "Your disk is so full that Dusty can’t keep these for 30 seconds. They are deleted at once.")
        }
        if isAllPermanent { return L10n.t("confirm.noUndo", "This cannot be undone.") }
        return L10n.t("confirm.undoNote", "You can put everything back for 30 seconds.")
    }

    // MARK: - List

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(groups) { group in
                    if group.id != groups.first?.id { Hairline(leading: 12) }
                    row(group)
                }
            }
        }
        .frame(height: min(236, CGFloat(groups.count) * 36 + (expanded.isEmpty ? 0 : 120)))
        .background(RoundedRectangle(cornerRadius: DustyTheme.controlRadius, style: .continuous).fill(DustyTheme.inset))
        .clipShape(RoundedRectangle(cornerRadius: DustyTheme.controlRadius, style: .continuous))
    }

    private func row(_ group: Group) -> some View {
        let isExpanded = expanded.contains(group.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DustyTheme.revealSpring) {
                    if isExpanded { expanded.remove(group.id) } else { expanded.insert(group.id) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(group.target.localizedName)
                        .font(.system(size: 13))
                        .foregroundStyle(DustyTheme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(Bytes.format(group.bytes))
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(DustyTheme.inkSoft)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DustyTheme.faint)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 12)
                .frame(height: 35)
            }
            .buttonStyle(DustyRowButtonStyle())
            .accessibilityElement(children: .combine)
            .accessibilityHint(L10n.t("target.a11y.show", "Shows every item"))

            if isExpanded {
                ForEach(group.items) { item in
                    HStack(spacing: 8) {
                        Text(item.path.hasPrefix("/") ? (item.path as NSString).abbreviatingWithTildeInPath : item.displayName)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(item.path)
                        Spacer(minLength: 8)
                        Text(Bytes.format(item.estimatedBytes))
                            .monospacedDigit()
                    }
                    .font(.system(size: 11.5))
                    .foregroundStyle(DustyTheme.inkSoft)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 3)
                }
                Color.clear.frame(height: 6)
            }
        }
    }

    // MARK: - Warnings

    @ViewBuilder private var warnings: some View {
        if !permanent.isEmpty, !isAllPermanent {
            warning(L10n.f("confirm.permanent", "%@: deleted at once, without undo.", names(permanent)), DustyTheme.danger)
        }
        if !toTrash.isEmpty {
            warning(L10n.f("confirm.toTrash", "%@: goes to the Trash. The space comes back when you empty it.", names(toTrash)),
                    DustyTheme.inkSoft)
        }
    }

    private func names(_ groups: [Group]) -> String {
        groups.map(\.target.localizedName).formatted(.list(type: .and))
    }

    private func warning(_ text: String, _ tint: Color) -> some View {
        Text(text)
            .font(.system(size: 12, weight: tint == DustyTheme.danger ? .medium : .regular))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// A sheet that rises from the bottom of the panel.
    func dustySheet() -> some View {
        background(
            RoundedRectangle(cornerRadius: DustyTheme.sheetRadius, style: .continuous)
                .fill(DustyTheme.elevated)
                .shadow(color: .black.opacity(0.25), radius: 24, y: -4)
                // Run the shape past the panel's bottom edge so only the top corners round.
                .padding(.bottom, -DustyTheme.sheetRadius)
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// A receipt that floats above the screen.
    func dustyToast() -> some View {
        background(
            RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous)
                .fill(DustyTheme.elevated)
                .shadow(color: .black.opacity(0.2), radius: 18, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous)
                .strokeBorder(DustyTheme.hairline, lineWidth: 1)
        )
    }
}
