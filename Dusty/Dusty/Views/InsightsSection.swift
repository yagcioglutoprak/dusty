import SwiftUI
import CleanerEngine

/// What the scan noticed, said out loud: a disk filling up, data orphaned by an
/// uninstalled tool, a cache nothing has touched in months. Each advisory is a
/// link to the target it is about; nothing here selects or deletes anything.
struct InsightsSection: View {
    let forecast: DiskForecast?
    let advisories: [Advisory]
    let onSelect: (Advisory) -> Void

    /// Beyond this the fit is noise, not news.
    private static let forecastHorizonDays = 90.0
    /// At most this many advisories, biggest first.
    private static let maxAdvisories = 3

    private var forecastLine: (text: String, tint: Color)? {
        guard let forecast, let days = forecast.daysUntilFull,
              days <= Self.forecastHorizonDays else { return nil }
        let tint: Color = days < 14 ? DustyTheme.danger : DustyTheme.ink
        let text = L10n.f("insights.forecast", "%1$@ until the disk fills at the current rate (%2$@/day).",
                          Self.horizonLabel(days: days),
                          Bytes.format(forecast.consumedBytesPerDay))
        return (text, tint)
    }

    private var shown: [Advisory] {
        Array(advisories.prefix(Self.maxAdvisories))
    }

    var body: some View {
        if forecastLine != nil || !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: L10n.t("insights.title", "Worth knowing"))
                VStack(spacing: 0) {
                    if let line = forecastLine {
                        Text(line.text)
                            .font(.system(size: 13))
                            .foregroundStyle(line.tint)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                        if !shown.isEmpty { Hairline(leading: 14) }
                    }
                    ForEach(shown) { advisory in
                        advisoryRow(advisory)
                        if advisory.id != shown.last?.id { Hairline(leading: 14) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous))
                .dustyCard()
            }
        }
    }

    private func advisoryRow(_ advisory: Advisory) -> some View {
        Button {
            onSelect(advisory)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(advisory.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DustyTheme.ink)
                        .lineLimit(2)
                    Text(advisory.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DustyTheme.faint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
        .buttonStyle(DustyRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(L10n.t("insights.a11y.hint", "Opens the list that holds it"))
    }

    /// "About 5 days" / "About 3 weeks" / "About 2 months": rough on purpose, a
    /// linear fit does not deserve false precision.
    static func horizonLabel(days: Double) -> String {
        switch days {
        case ..<1: return L10n.t("insights.horizon.lessThanDay", "Less than a day")
        case ..<14: return L10n.f("insights.horizon.days", "About %d days", max(1, Int(days.rounded())))
        case ..<56: return L10n.f("insights.horizon.weeks", "About %d weeks", Int((days / 7).rounded()))
        default: return L10n.f("insights.horizon.months", "About %d months", Int((days / 30).rounded()))
        }
    }
}
