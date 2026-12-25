import SwiftUI

/// The disk as one bar: solid ink for your files, loose grains for what can go, and the
/// bare track for free space. After a clean the grains blow off to the right.
struct DiskBar: View {
    /// Shares of the whole disk, 0...1.
    let used: Double
    let dust: Double
    /// Set when a clean finished; the grains that were there drift away from then on.
    var clearedAt: Date? = nil
    var height: CGFloat = 46

    /// The dust share before the last change, which is what flies away.
    @State private var flying: Double = 0
    @State private var flyingFrom: Double = 0
    @State private var isFlying = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous).fill(DustyTheme.inset)
            GeometryReader { geometry in
                Rectangle()
                    .fill(DustyTheme.usedSpace)
                    .frame(width: geometry.size.width * CGFloat(clamp(used)))
            }
            Grains(from: used, share: dust, progress: 0)
            if isFlying, let clearedAt {
                TimelineView(.animation) { context in
                    let progress = context.date.timeIntervalSince(clearedAt) / DustyTheme.dustDuration
                    Grains(from: flyingFrom, share: flying, progress: min(1, max(0, progress)))
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: DustyTheme.cardRadius, style: .continuous))
        .animation(DustyTheme.revealSpring, value: used)
        .animation(DustyTheme.revealSpring, value: dust)
        .onChange(of: clearedAt) { cleared in
            guard cleared != nil, !reduceMotion, dust > 0 else { return }
            flying = dust
            flyingFrom = used
            isFlying = true
            Task {
                try? await Task.sleep(nanoseconds: UInt64(DustyTheme.dustDuration * 1_000_000_000))
                isFlying = false
            }
        }
        .accessibilityHidden(true)
    }

    private func clamp(_ value: Double) -> Double { min(1, max(0, value)) }
}

/// Grains between two points of the bar. They sit on a jittered grid, denser on the left
/// where they lie against the files and thinner towards the free space, and their places
/// never change between redraws.
private struct Grains: View, Animatable {
    var from: Double
    var share: Double
    /// 0 at rest, 1 when the last grain has left.
    var progress: Double

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, share) }
        set { from = newValue.first; share = newValue.second }
    }

    private static let cell: CGFloat = 4.6

    var body: some View {
        Canvas { context, size in
            guard share > 0 else { return }
            let start = size.width * CGFloat(min(1, max(0, from)))
            let width = max(6, size.width * CGFloat(min(1 - from, share)))
            let columns = Int(width / Self.cell) + 1
            let rows = Int(size.height / Self.cell) + 1
            var seed = SplitMix(state: 0x0D57)

            for column in 0..<columns {
                let along = CGFloat(column) / CGFloat(max(1, columns - 1))
                for _ in 0..<rows {
                    let jitterX = CGFloat(seed.next()), jitterY = CGFloat(seed.next())
                    let weight = CGFloat(seed.next()), keep = CGFloat(seed.next())
                    // Dense against the files, sparse at the far edge.
                    guard keep < 0.95 - along * 0.5 else { continue }
                    var x = start + (CGFloat(column) + jitterX) * Self.cell
                    var y = jitterY * size.height
                    var opacity = 0.55 + 0.45 * Double(weight)
                    if progress > 0 {
                        // Grains at the free edge leave first, each at its own speed.
                        let delay = Double(1 - along) * 0.45
                        let local = max(0, (progress - delay) / (1 - delay))
                        x += CGFloat(local * local) * size.width * (0.5 + weight)
                        y += CGFloat(sin(local * 5 + Double(jitterY) * 6)) * size.height * 0.16 * CGFloat(local)
                        opacity *= 1 - local
                    }
                    guard x < start + width || progress > 0, opacity > 0.02 else { continue }
                    let radius = 0.7 + weight * 1.15
                    context.opacity = opacity
                    context.fill(
                        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                        with: .color(DustyTheme.grain))
                }
            }
        }
    }
}

/// A tiny generator with a fixed start, so the same grains fall in the same places.
private struct SplitMix {
    var state: UInt64

    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }
}
