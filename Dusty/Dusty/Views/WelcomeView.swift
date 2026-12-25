import SwiftUI

/// First run. A new user gives a cleaner about thirty seconds; this spends them on what
/// the app does and why it can be trusted, then one button runs the first scan.
struct WelcomeView: View {
    let onScan: () -> Void
    let onSkip: () -> Void
    @State private var revealed = false
    @State private var cleared: Date?
    @State private var dust = 0.3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                BrandMark(size: 24)
                Text(verbatim: "Dusty")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DustyTheme.ink)
            }
            .padding(.top, 26)

            Spacer(minLength: 24)

            DiskBar(used: 0.5, dust: dust, clearedAt: cleared, height: 76)
            Text(L10n.t("welcome.title", "Your disk is full of things your Mac can make again."))
                .font(.system(size: 26, weight: .semibold))
                .tracking(-0.5)
                .foregroundStyle(DustyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 24)
            Text(L10n.t("welcome.subtitle", "Dusty finds them and shows you each one. You decide what goes."))
                .font(.system(size: 14))
                .foregroundStyle(DustyTheme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            VStack(alignment: .leading, spacing: 12) {
                fact(L10n.t("welcome.fact1", "Documents, photos and mail are out of its reach."))
                fact(L10n.t("welcome.fact2", "It leaves files alone while an app is using them."))
                fact(L10n.t("welcome.fact3", "After a clean you have 30 seconds to put everything back."))
            }
            .padding(.top, 24)

            Spacer(minLength: 24)

            VStack(spacing: 14) {
                Button(L10n.t("panel.scan.start", "Scan my Mac"), action: onScan)
                    .buttonStyle(DustyPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityHint(L10n.t("welcome.scan.hint", "Scans for space to free. Nothing is deleted."))
                Button(L10n.t("welcome.skip", "I'll look around first"), action: onSkip)
                    .buttonStyle(DustyLinkButtonStyle(tint: DustyTheme.inkSoft))
                    .font(.system(size: 13))
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 22)
        }
        .padding(.horizontal, 28)
        .opacity(revealed || reduceMotion ? 1 : 0)
        .animation(.easeOut(duration: 0.35), value: revealed)
        .task {
            revealed = true
            guard !reduceMotion else { return }
            // The whole app in one picture: the dust goes, the files stay, and it settles
            // again over time.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_600_000_000)
                cleared = Date()
                dust = 0
                try? await Task.sleep(nanoseconds: 3_200_000_000)
                withAnimation(.easeInOut(duration: 1.8)) { dust = 0.3 }
            }
        }
    }

    private func fact(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(DustyTheme.accent)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(DustyTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
