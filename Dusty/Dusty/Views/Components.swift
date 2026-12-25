import SwiftUI
import AppKit
import CleanerEngine

// Small building blocks shared by every screen. Everything here is drawn in
// SwiftUI (no AppKit-backed controls) so it looks identical in light and dark,
// at any scale, and in the rendered snapshots.

/// The app icon in miniature: a disk whose right half turns to dust.
struct BrandMark: View {
    var size: CGFloat = 24

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(DustyTheme.dust)
            .overlay(DiskAndDust(rows: size < 40 ? 5 : 9).fill(DustyTheme.onDust))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The mark itself: half a disk, then rows of grains that shrink as they drift off.
/// Few rows at small sizes, so the grains stay grains.
struct DiskAndDust: Shape {
    var rows = 9

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height)
        let radius = unit * 0.285
        /// How far the dust reaches to the right of the center.
        let reach = radius * 1.42
        let center = CGPoint(x: rect.minX + (unit - radius - reach) / 2 + radius, y: rect.midY)
        var path = Path()
        // The same direction as the grains, or the overlap would cancel out.
        path.addArc(center: center, radius: radius, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        path.closeSubpath()

        let pitch = radius * 2 / CGFloat(rows)
        let columnPitch = pitch * 0.94
        for column in 0..<Int(reach / columnPitch) + 1 {
            let x = (CGFloat(column) + 0.28) * columnPitch
            let along = min(1, x / reach)
            let grain = pitch * (0.62 - 0.48 * along)
            let isShifted = column % 2 == 1
            for row in 0...rows {
                let y = ((CGFloat(row) + (isShifted ? 0 : 0.5)) * pitch - radius) * 0.96
                // The cloud narrows as it leaves, like the disk it came from.
                guard abs(y) + grain * 0.95 <= radius * max(0, 1 - along * along).squareRoot() else { continue }
                path.addEllipse(in: CGRect(x: center.x + x - grain, y: center.y + y - grain, width: grain * 2, height: grain * 2))
            }
        }
        return path
    }
}

/// An SF Symbol on a quiet tile. `strong` is for the one thing a screen is about.
struct IconTile: View {
    let symbol: String
    var size: CGFloat = 26
    var strong = false

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(strong ? DustyTheme.dust : DustyTheme.inset)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.46, weight: .semibold))
                    .foregroundStyle(strong ? DustyTheme.onDust : DustyTheme.inkSoft)
            )
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// An app's own icon where there is one, a quiet symbol otherwise.
struct ItemIcon: View {
    let image: NSImage?
    let symbol: String
    var size: CGFloat = 20

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: symbol)
                .font(.system(size: size * 0.62, weight: .medium))
                .foregroundStyle(DustyTheme.faint)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

/// Title above a list, with an optional figure on the right.
struct SectionHeader: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DustyTheme.ink)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(DustyTheme.faint)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

/// A colored dot and a short label.
struct StatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(tint).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
    }
}

/// A slim bar of colored segments in order from the left, the remainder shown as the
/// empty track. The disk has its own, see `DiskBar`.
struct CapacityBar: View {
    struct Segment: Identifiable {
        let id: String
        /// Share of the whole bar, 0...1.
        let fraction: Double
        let color: Color
    }

    let segments: [Segment]
    var height: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(segments) { segment in
                    if segment.fraction > 0 {
                        Rectangle()
                            .fill(segment.color)
                            .frame(width: max(3, geo.size.width * CGFloat(min(1, segment.fraction))))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Capsule().fill(DustyTheme.inset))
        .clipShape(Capsule())
        .animation(DustyTheme.revealSpring, value: segments.map(\.fraction))
    }
}

/// Legend entry for the storage bar.
struct LegendItem: View {
    let color: Color
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .foregroundStyle(DustyTheme.inkSoft)
            Text(value)
                .foregroundStyle(DustyTheme.ink)
                .fontWeight(.medium)
                .monospacedDigit()
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Determinate progress on a slim capsule.
struct ProgressCapsule: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(DustyTheme.inset)
                Capsule()
                    .fill(DustyTheme.dust)
                    .frame(width: max(6, geo.size.width * CGFloat(min(1, max(0, fraction)))))
            }
        }
        .frame(height: 4)
        .animation(.easeOut(duration: 0.25), value: fraction)
    }
}

/// Indeterminate spinner that takes any tint (the system one cannot be drawn in ink on
/// a yellow button). Driven by the clock rather than a repeating
/// animation, so it never drifts when its container moves.
struct Spinner: View {
    var tint: Color = DustyTheme.inkSoft
    var size: CGFloat = 14

    var body: some View {
        TimelineView(.animation) { context in
            let period = 0.9
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
            Circle()
                .trim(from: 0.1, to: 0.78)
                .stroke(tint, style: StrokeStyle(lineWidth: max(1.5, size / 7), lineCap: .round))
                .rotationEffect(.degrees(phase * 360))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A ring that empties as a deadline approaches: the undo window, made visible.
struct CountdownRing: View {
    let deadline: Date
    let duration: TimeInterval
    var tint: Color = DustyTheme.ink
    var size: CGFloat = 14

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: false)) { context in
            let remaining = max(0, deadline.timeIntervalSince(context.date))
            let fraction = duration > 0 ? remaining / duration : 0
            ZStack {
                Circle().stroke(tint.opacity(0.22), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: CGFloat(fraction))
                    .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Selection state for a checkbox that can stand for a group.
enum CheckState {
    case on, off, mixed

    init(selected: Int, total: Int) {
        if selected == 0 { self = .off }
        else if selected >= total { self = .on }
        else { self = .mixed }
    }
}

/// A drawn checkbox with a mixed state for groups.
struct DustyCheckbox: View {
    let state: CheckState

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        ZStack {
            shape.fill(state == .off ? Color.clear : DustyTheme.dust)
            shape.strokeBorder(state == .off ? DustyTheme.faint.opacity(0.8) : DustyTheme.dustEdge, lineWidth: 1.25)
            if state != .off {
                Image(systemName: state == .on ? "checkmark" : "minus")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(DustyTheme.onDust)
            }
        }
        .frame(width: 16, height: 16)
        .animation(.easeOut(duration: 0.12), value: state)
        .accessibilityHidden(true)
    }
}

/// Top bar for pushed screens: a back button, a title, and optional trailing
/// controls. Esc goes back.
struct NavHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    let onBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(DustyIconButtonStyle())
            .keyboardShortcut(.cancelAction)
            .help(L10n.t("nav.back", "Back"))
            .accessibilityLabel(L10n.t("nav.back", "Back"))

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DustyTheme.ink)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(DustyTheme.inkSoft)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
    }
}

extension NavHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, onBack: @escaping () -> Void) {
        self.init(title: title, subtitle: subtitle, onBack: onBack) { EmptyView() }
    }
}

/// A tinted, full-width message with an optional action and close button.
struct InlineBanner: View {
    let tint: Color
    let title: String
    var message: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
                if let message {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DustyTheme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 6)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(DustySecondaryButtonStyle())
            }
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                }
                .buttonStyle(DustyIconButtonStyle(size: 22))
                .accessibilityLabel(L10n.t("common.dismiss", "Dismiss"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dustyCallout(tint: tint)
    }
}

/// A headline and a message for screens with nothing to list.
struct EmptyStateView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DustyTheme.ink)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(DustyTheme.inkSoft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 36)
        .accessibilityElement(children: .combine)
    }
}

/// A one-pixel divider in the hairline color, inset to line up with row text.
struct Hairline: View {
    var leading: CGFloat = 0

    var body: some View {
        Rectangle()
            .fill(DustyTheme.hairline)
            .frame(height: 1)
            .padding(.leading, leading)
    }
}

// MARK: - Formatting

enum Bytes {
    static func format(_ bytes: Int64) -> String {
        bytes > 0 ? DiskSpaceMonitor.formatBytes(bytes) : zero
    }

    /// RAM in binary units, so a 16 GB Mac reads 16 GB rather than 17.18.
    static func memory(_ bytes: Int64) -> String {
        bytes > 0 ? MemorySnapshot.formatBytes(bytes) : zero
    }

    /// "0 MB" rather than the formatter's spelled-out "Zero KB".
    private static let zero: String = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB]
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: 0)
    }()
}
