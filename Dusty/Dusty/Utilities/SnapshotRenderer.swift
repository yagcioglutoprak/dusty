#if DEBUG
import SwiftUI
import AppKit
import CleanerEngine

/// Renders every state of the panel to PNG files from fixture data, plus the
/// frames of the README's demo animation, then the app quits. Debug builds
/// only: `Dusty --render-snapshots <dir>`. CI runs it on every change to the
/// app so a reviewer can see what a change looks like without building it.
///
/// Nothing here scans, cleans, or persists: the models are inert, the stats are
/// shown without being written, and the one setting it flips (the welcome flag)
/// is put back before it returns.
@MainActor
enum SnapshotRenderer {
    enum Shot: String, CaseIterable {
        case welcome, home, scanning, level, developer, deep, room, roomShort, confirm, cleaned, settings, memory, memoryConfirm, memoryRelaunch, memoryFreed,
             memoryCards
    }

    static let panelSize = CGSize(width: DustyTheme.panelWidth, height: DustyTheme.panelHeight)
    static let scale: CGFloat = 2

    static func renderAll(to directory: URL) async {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let settings = AppSettings.shared
        let hadSeenWelcome = settings.hasSeenWelcome
        let updater = Updater(startingUpdater: false)
        SnapshotFixtures.installStats()

        // `--only light`, `--only dark` or `--only demo` renders one part, so three runs
        // can share the work.
        let only = SnapshotMode.value(after: "--only")
        let appearances: [(NSAppearance.Name, String)] = [(NSAppearance.Name.darkAqua, "dark"), (NSAppearance.Name.aqua, "light")]
            .filter { only == nil || only == $0.1 }
        for (appearanceName, suffix) in appearances {
            var rendered: [Shot: NSBitmapImageRep] = [:]
            for scene in Shot.allCases {
                settings.hasSeenWelcome = scene != .welcome
                let model = SnapshotFixtures.model(for: scene)
                let memory = SnapshotFixtures.memory(for: scene)
                let stage = scene == .memoryCards
                    ? Stage(MemoryCardSheet(), appearance: appearanceName)
                    : Stage(MainPanelView(viewModel: model, settings: settings, updater: updater, memory: memory),
                            appearance: appearanceName)
                // The level screen highlights the target an insight pointed at, then
                // fades the highlight; wait it out so the shot shows the resting state.
                try? await Task.sleep(nanoseconds: scene == .developer ? 3_200_000_000 : 1_200_000_000)
                let captured = stage.capture()
                stage.close()
                guard let rep = captured else {
                    print("snapshot: failed to render \(scene.rawValue)-\(suffix)")
                    continue
                }
                rendered[scene] = rep
                write(rep, to: directory.appendingPathComponent("\(scene.rawValue)-\(suffix).png"))
            }

            let dark = appearanceName == .darkAqua
            let tour: [Shot] = [.home, .room, .developer, .confirm]
            let reps = tour.compactMap { rendered[$0] }
            if reps.count == tour.count, let overview = composite(reps, dark: dark, margin: 56) {
                write(overview, to: directory.appendingPathComponent("overview-\(suffix).png"))
            }
            if let home = rendered[.home], let framed = composite([home], dark: dark, margin: 56) {
                write(framed, to: directory.appendingPathComponent("framed-home-\(suffix).png"))
            }
        }

        if only == nil || only == "demo" {
            await renderDemo(to: directory.appendingPathComponent("demo-frames", isDirectory: true),
                             settings: settings, updater: updater)
        }

        if only == "icon" { renderIcon(to: directory) }
        if only == "live" { await renderLive(to: directory, settings: settings, updater: updater) }

        settings.hasSeenWelcome = hadSeenWelcome
        print("snapshot: wrote \(directory.path)")
    }

    // MARK: - Live

    /// The panel on this Mac's real disk, for checking a change against more than
    /// fixtures. It scans and never cleans.
    private static func renderLive(to directory: URL, settings: AppSettings, updater: Updater) async {
        settings.hasSeenWelcome = true
        let model = DustyViewModel(startsServices: true)
        let memory = SnapshotFixtures.memory(for: .home)
        let stage = Stage(MainPanelView(viewModel: model, settings: settings, updater: updater, memory: memory),
                          appearance: .aqua)
        func shoot(_ name: String, settle: UInt64 = 900_000_000) async {
            try? await Task.sleep(nanoseconds: settle)
            if let rep = stage.capture() { write(rep, to: directory.appendingPathComponent("live-\(name).png")) }
        }
        let start = Date()
        await shoot("scanning", settle: 2_500_000_000)
        while model.isScanning { try? await Task.sleep(nanoseconds: 100_000_000) }
        print("snapshot: scanned in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        await shoot("home")
        for level in CleanupLevel.allCases {
            model.focusedTargetID = model.levelResult(for: level)?.targetResults.max { $0.totalBytes < $1.totalBytes }?.id
            model.route = .level(level)
            await shoot("level-\(level.rawValue)", settle: 3_000_000_000)
        }
        model.openMakeRoom(goal: 50_000_000_000)
        await shoot("room")
        stage.close()
    }

    // MARK: - App icon

    /// The app icon in every size the asset catalog needs, drawn from the same mark the
    /// panel shows. On Apple's grid: the plate takes 824 of 1024 points.
    private static func renderIcon(to directory: URL) {
        for pixels in [16, 32, 64, 128, 256, 512, 1024] {
            let side = CGFloat(pixels)
            // Small sizes fill more of the square, or the mark turns to mush.
            let plate = side * (pixels <= 32 ? 0.94 : 824.0 / 1024)
            let renderer = ImageRenderer(content:
                BrandMark(size: plate)
                    .compositingGroup()
                    .shadow(color: .black.opacity(pixels <= 32 ? 0 : 0.28), radius: side * 0.012, y: side * 0.009)
                    .frame(width: side, height: side)
            )
            renderer.scale = 1
            guard let image = renderer.cgImage else { continue }
            write(NSBitmapImageRep(cgImage: image), to: directory.appendingPathComponent("icon_\(pixels).png"))
        }
    }

    // MARK: - Demo animation

    /// The README demo: a scan filling the bar with dust, a clean that blows it off, and
    /// a plan for a certain amount of space. Written as numbered PNG frames at 20 fps for
    /// gifski. Screen changes are composited here rather than captured mid-animation, so
    /// every frame is deterministic.
    private static func renderDemo(to directory: URL, settings: AppSettings, updater: Updater) async {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let reel = Reel(directory: directory)
        let memory = SnapshotFixtures.memory(for: .home)
        settings.hasSeenWelcome = true

        func stage(_ model: DustyViewModel) -> Stage {
            Stage(MainPanelView(viewModel: model, settings: settings, updater: updater, memory: memory),
                  appearance: .darkAqua)
        }
        func still(_ model: DustyViewModel, settle: UInt64 = 900_000_000) async -> NSBitmapImageRep? {
            let shot = stage(model)
            try? await Task.sleep(nanoseconds: settle)
            let rep = shot.capture()
            shot.close()
            return rep
        }

        // 1. A scan: the dust it finds piles up on the bar.
        let scanning = SnapshotFixtures.model(for: .scanning)
        let found = SnapshotFixtures.scan().totalBytes
        let names = CleanupTargetRegistry.all.map(\.localizedName)
        let scanStage = stage(scanning)
        var scanFrames: [NSBitmapImageRep] = []
        let steps = 22
        for step in 0..<steps {
            let share = Double(step) / Double(steps - 1)
            scanning.scanProgress = ScanProgress(
                completed: Int(share * 640), total: 640, bytesFound: Int64(Double(found) * share * share),
                currentTargetName: names[min(names.count - 1, Int(share * Double(names.count)))])
            try? await Task.sleep(nanoseconds: step == 0 ? 1_000_000_000 : 420_000_000)
            if let rep = scanStage.capture() { scanFrames.append(rep) }
        }
        scanStage.close()
        guard let lastScan = scanFrames.last else { return }
        for frame in scanFrames { reel.hold(frame, frames: 2) }

        // 2. What can go, and the question before anything does.
        guard let home = await still(SnapshotFixtures.model(for: .home)) else { return }
        reel.transition(from: lastScan, to: home, frames: 6, style: .crossfade)
        reel.hold(home, frames: 30)
        guard let confirm = await still(SnapshotFixtures.model(for: .confirm)) else { return }
        reel.transition(from: home, to: confirm, frames: 7, style: .crossfade)
        reel.hold(confirm, frames: 28)

        // 3. The dust blows off, and the undo ring starts to empty.
        let cleaned = SnapshotFixtures.model(for: .home)
        let cleanStage = stage(cleaned)
        try? await Task.sleep(nanoseconds: 900_000_000)
        SnapshotFixtures.showCleaned(cleaned)
        var windFrames: [NSBitmapImageRep] = []
        let start = Date()
        while Date().timeIntervalSince(start) < DustyTheme.dustDuration + 0.4 {
            if let rep = cleanStage.capture() { windFrames.append(rep) }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if let rep = cleanStage.capture() { windFrames.append(rep) }
        }
        cleanStage.close()
        guard let firstWind = windFrames.first, let lastWind = windFrames.last else { return }
        reel.transition(from: confirm, to: firstWind, frames: 4, style: .crossfade)
        for (index, frame) in windFrames.enumerated() { reel.hold(frame, frames: index < windFrames.count - 8 ? 1 : 3) }

        // 4. "Free up 50 GB."
        guard let room = await still(SnapshotFixtures.model(for: .room)) else { return }
        reel.transition(from: lastWind, to: room, frames: 9, style: .push)
        reel.hold(room, frames: 46)
        reel.transition(from: room, to: scanFrames[0], frames: 10, style: .crossfade)
        print("snapshot: demo has \(reel.count) frames")
    }

    // MARK: - Drawing

    static func write(_ rep: NSBitmapImageRep, to url: URL) {
        guard let data = rep.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }

    /// A blank 2x bitmap of `size` points with `body` drawn into it.
    fileprivate static func draw(size: CGSize, _ body: () -> Void) -> NSBitmapImageRep? {
        guard let out = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * scale),
            pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        out.size = size
        guard let context = NSGraphicsContext(bitmapImageRep: out) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        body()
        NSGraphicsContext.restoreGraphicsState()
        return out
    }

    /// Panels side by side on the brand color, with rounded corners and a window
    /// shadow, the way they look over a desktop.
    fileprivate static func composite(_ reps: [NSBitmapImageRep], dark: Bool, margin: CGFloat,
                                      solidBackground: NSColor? = nil) -> NSBitmapImageRep? {
        let gap: CGFloat = 36
        let count = CGFloat(reps.count)
        let canvas = CGSize(width: margin * 2 + count * panelSize.width + (count - 1) * gap,
                            height: margin * 2 + panelSize.height)
        return draw(size: canvas) {
            let bounds = NSRect(origin: .zero, size: canvas)
            if let solidBackground {
                solidBackground.setFill()
                bounds.fill()
            } else {
                NSColor(hex: dark ? 0x0B0A07 : 0xF3CF3A).setFill()
                bounds.fill()
            }

            for (index, rep) in reps.enumerated() {
                let rect = NSRect(x: margin + CGFloat(index) * (panelSize.width + gap), y: margin,
                                  width: panelSize.width, height: panelSize.height)
                let shape = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)

                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowBlurRadius = min(34, margin * 0.8)
                shadow.shadowOffset = NSSize(width: 0, height: -min(12, margin * 0.3))
                shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.55 : 0.22)
                shadow.set()
                NSColor.black.setFill()
                shape.fill()
                NSGraphicsContext.restoreGraphicsState()

                NSGraphicsContext.saveGraphicsState()
                shape.addClip()
                rep.draw(in: rect)
                NSGraphicsContext.restoreGraphicsState()

                NSColor(white: dark ? 1 : 0, alpha: dark ? 0.14 : 0.10).setStroke()
                shape.lineWidth = 1
                shape.stroke()
            }
        }
    }

    /// One demo frame: the panel with rounded corners on a flat dark ground
    /// (flat, because a gradient bands badly in a 256-color GIF).
    fileprivate static func poster(_ rep: NSBitmapImageRep) -> NSBitmapImageRep? {
        composite([rep], dark: true, margin: 22, solidBackground: NSColor(hex: 0x0B0A07))
    }

    /// The in-between frame of a screen change at progress `t` (0...1).
    fileprivate static func mix(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, t: CGFloat, style: Reel.Style) -> NSBitmapImageRep? {
        // Ease in and out, like the panel's own springs.
        let u = -2 * t + 2
        let e = t < 0.5 ? 2 * t * t : 1 - u * u / 2
        let rect = NSRect(origin: .zero, size: panelSize)
        return draw(size: panelSize) {
            NSColor(hex: 0x15140F).setFill()
            rect.fill()
            switch style {
            case .crossfade:
                a.draw(in: rect)
                b.draw(in: rect, from: .zero, operation: .sourceOver, fraction: e, respectFlipped: false, hints: nil)
            case .push:
                a.draw(in: rect.offsetBy(dx: -e * rect.width * 0.3, dy: 0), from: .zero, operation: .sourceOver,
                       fraction: 1 - 0.6 * e, respectFlipped: false, hints: nil)
                b.draw(in: rect.offsetBy(dx: (1 - e) * rect.width, dy: 0), from: .zero, operation: .sourceOver,
                       fraction: 1, respectFlipped: false, hints: nil)
            }
        }
    }
}

/// The home screen's memory card in every state, stacked on one canvas: with
/// idle apps to free, calm, under pressure, and still reading.
private struct MemoryCardSheet: View {
    var body: some View {
        ZStack(alignment: .top) {
            DustyTheme.canvas
            VStack(alignment: .leading, spacing: 18) {
                MemoryCard(memory: SnapshotFixtures.memory(for: .home), onOpen: {}, onFreeUp: {})
                MemoryCard(memory: SnapshotFixtures.memory(for: .home, pressure: .normal, suggestions: false),
                           onOpen: {}, onFreeUp: {})
                MemoryCard(memory: SnapshotFixtures.memory(for: .home, pressure: .critical, suggestions: false),
                           onOpen: {}, onFreeUp: {})
                MemoryCard(memory: MemoryModel(startsServices: false), onOpen: {}, onFreeUp: {})
            }
            .padding(.horizontal, DustyTheme.gutter)
            .padding(.vertical, 18)
        }
        .frame(width: DustyTheme.panelWidth, height: DustyTheme.panelHeight)
    }
}

/// An offscreen window hosting one panel, so AppKit-backed controls (switches,
/// pickers) draw for real, and a way to capture it at 2x.
@MainActor
private final class Stage {
    private let appearance: NSAppearance
    private let hosting: NSView
    private let window: NSWindow

    init<V: View>(_ view: V, appearance name: NSAppearance.Name) {
        let size = SnapshotRenderer.panelSize
        let appearance = NSAppearance(named: name) ?? NSAppearance(named: .darkAqua)!
        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, name == .darkAqua ? .dark : .light))
        hosting.frame = CGRect(origin: .zero, size: size)
        hosting.appearance = appearance
        self.appearance = appearance
        self.hosting = hosting
        self.window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.contentView = hosting
        window.orderFrontRegardless()
    }

    func capture() -> NSBitmapImageRep? {
        hosting.layoutSubtreeIfNeeded()
        let size = SnapshotRenderer.panelSize
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(size.width * SnapshotRenderer.scale),
            pixelsHigh: Int(size.height * SnapshotRenderer.scale),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        let hosting = self.hosting
        appearance.performAsCurrentDrawingAppearance {
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
        }
        return rep
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
    }
}

/// Numbered demo frames on disk, each framed as a poster.
@MainActor
private final class Reel {
    enum Style { case crossfade, push }

    private let directory: URL
    private(set) var count = 0

    init(directory: URL) {
        self.directory = directory
    }

    func hold(_ rep: NSBitmapImageRep, frames: Int) {
        guard let data = SnapshotRenderer.poster(rep)?.representation(using: .png, properties: [:]) else { return }
        for _ in 0..<frames { append(data) }
    }

    func transition(from a: NSBitmapImageRep, to b: NSBitmapImageRep, frames: Int, style: Style) {
        guard frames > 0 else { return }
        for i in 1...frames {
            let t = CGFloat(i) / CGFloat(frames + 1)
            guard let mixed = SnapshotRenderer.mix(a, b, t: t, style: style),
                  let data = SnapshotRenderer.poster(mixed)?.representation(using: .png, properties: [:]) else { continue }
            append(data)
        }
    }

    private func append(_ data: Data) {
        count += 1
        try? data.write(to: directory.appendingPathComponent(String(format: "%04d.png", count)))
    }
}

// MARK: - Fixtures

/// A believable developer Mac: a disk getting full, gigabytes of caches, build
/// data, and a couple of forgotten installers.
@MainActor
private enum SnapshotFixtures {
    /// Binary units, for memory.
    static let gb: Int64 = 1_073_741_824
    static let mb: Int64 = 1_048_576
    /// Decimal units, the way macOS counts disk space.
    static let dgb: Int64 = 1_000_000_000
    static let dmb: Int64 = 1_000_000
    static let totalBytes: Int64 = 494_380_000_000
    static let freeBytes: Int64 = 61_300_000_000

    static func installStats() {
        let now = Date()
        CleanStatsStore.shared.showForSnapshot(
            lifetimeBytes: 412 * gb + 300 * mb,
            cleanCount: 37,
            firstCleanAt: now.addingTimeInterval(-86400 * 160),
            recent: [
                CleanRecord(date: now.addingTimeInterval(-3600 * 20), level: 1, bytes: 9 * gb + 610 * mb, items: 41),
                CleanRecord(date: now.addingTimeInterval(-86400 * 3), level: 2, bytes: 14 * gb + 200 * mb, items: 12),
                CleanRecord(date: now.addingTimeInterval(-86400 * 9), level: 1, bytes: 6 * gb + 80 * mb, items: 33),
                CleanRecord(date: now.addingTimeInterval(-86400 * 16), level: 0, bytes: 30 * dgb + 700 * dmb, items: 22)
            ]
        )
    }

    static func model(for scene: SnapshotRenderer.Shot) -> DustyViewModel {
        let model = DustyViewModel(startsServices: false)
        model.freeSpaceBytes = freeBytes
        model.totalSpaceBytes = totalBytes

        switch scene {
        case .welcome:
            break
        case .scanning:
            model.isScanning = true
            model.scanProgress = ScanProgress(
                completed: 240, total: 640, bytesFound: 31 * dgb + 400 * dmb,
                currentTargetName: CleanupTargetRegistry.target(id: "gradle-cache")?.localizedName ?? "")
        default:
            model.scanResult = scan()
            model.hasScannedOnce = true
            model.advisories = advisories
            model.diskForecast = DiskForecast(consumedBytesPerDay: 1 * dgb + 600 * dmb, daysUntilFull: 38)
        }

        switch scene {
        case .level:
            model.route = .level(.safe)
        case .developer:
            model.route = .level(.developer)
            model.focusedTargetID = "pnpm-cache"
        case .deep:
            model.route = .level(.deep)
        case .room:
            model.openMakeRoom(goal: 50 * dgb)
        case .roomShort:
            model.openMakeRoom(goal: 90 * dgb)
        case .confirm:
            model.requestClean(level: .safe)
        case .cleaned:
            showCleaned(model)
        case .settings:
            model.route = .settings
        case .memory, .memoryConfirm, .memoryRelaunch, .memoryFreed:
            model.route = .memory
        default:
            break
        }
        return model
    }

    // MARK: Memory

    /// A 16 GB Mac under some pressure: Xcode in front, a Chrome that has been
    /// growing all afternoon, and three apps nobody has touched in hours.
    static func memory(
        for scene: SnapshotRenderer.Shot,
        pressure: MemoryPressure = .warning,
        suggestions: Bool = true
    ) -> MemoryModel {
        let memory = MemoryModel(startsServices: false)
        guard scene != .welcome else { return memory }
        let now = Date()
        let snapshot = MemorySnapshot(
            totalBytes: 16 * gb,
            appBytes: 7 * gb + 310 * mb,
            wiredBytes: 2 * gb + 620 * mb,
            compressedBytes: 2 * gb + 150 * mb,
            cachedFilesBytes: 2 * gb + 900 * mb,
            swapUsedBytes: pressure == .normal ? 0 : 1 * gb + 380 * mb,
            swapTotalBytes: 3 * gb,
            pressure: pressure,
            sampledAt: now
        )
        let hour: TimeInterval = 3600
        let apps = [
            memoryApp("Xcode", "/Applications/Xcode.app", "com.apple.dt.Xcode", 2 * gb + 940 * mb, processes: 6,
                      frontmost: true, lastUsed: nil, now: now),
            memoryApp("Google Chrome", "/Applications/Google Chrome.app", "com.google.Chrome", 2 * gb + 610 * mb,
                      processes: 24, lastUsed: now.addingTimeInterval(-0.4 * hour), now: now),
            memoryApp("Photos", "/System/Applications/Photos.app", "com.apple.Photos", 1 * gb + 330 * mb, processes: 3,
                      lastUsed: now.addingTimeInterval(-3.2 * hour), now: now),
            memoryApp("Safari", "/Applications/Safari.app", "com.apple.Safari", 830 * mb, processes: 9,
                      lastUsed: now.addingTimeInterval(-0.2 * hour), now: now),
            memoryApp("Maps", "/System/Applications/Maps.app", "com.apple.Maps", 720 * mb, processes: 2,
                      lastUsed: now.addingTimeInterval(-2.1 * hour), now: now),
            memoryApp("Music", "/System/Applications/Music.app", "com.apple.Music", 540 * mb, processes: 2,
                      lastUsed: now.addingTimeInterval(-1.5 * hour), audio: true, now: now),
            memoryApp("Notes", "/System/Applications/Notes.app", "com.apple.Notes", 330 * mb, processes: 1,
                      lastUsed: now.addingTimeInterval(-5 * hour), now: now),
            memoryApp("Mail", "/System/Applications/Mail.app", "com.apple.mail", 260 * mb, processes: 2,
                      lastUsed: now.addingTimeInterval(-0.7 * hour), now: now),
            memoryApp("Preview", "/System/Applications/Preview.app", "com.apple.Preview", 150 * mb, processes: 1,
                      lastUsed: nil, now: now),
        ]
        let suggested: Set<String> = suggestions
            ? ["/System/Applications/Photos.app", "/System/Applications/Maps.app", "/System/Applications/Notes.app"]
            : []
        let background = [
            AppMemoryUsage(id: "/opt/homebrew/bin/node", name: "node", bundlePath: nil, leaderPID: 4410,
                           pids: [4410, 4411, 4415], footprintBytes: 1 * gb + 120 * mb),
            AppMemoryUsage(id: "/opt/homebrew/opt/postgresql@16/bin/postgres", name: "postgres", bundlePath: nil,
                           leaderPID: 812, pids: [812, 813, 814, 815], footprintBytes: 410 * mb),
        ]
        // A slow climb over the hour, with a little noise.
        let history = (0..<60).map { minute -> MemoryUsagePoint in
            let t = Double(minute) / 59
            let fraction = 0.66 + 0.09 * t + 0.012 * sin(Double(minute) * 0.9)
            return MemoryUsagePoint(date: now.addingTimeInterval(-Double(59 - minute) * 60),
                                    usedFraction: fraction, pressure: t > 0.7 ? .warning : .normal)
        }
        memory.showForSnapshot(
            snapshot: snapshot,
            apps: apps,
            background: background,
            suggested: suggested,
            growth: ["/Applications/Google Chrome.app": MemoryGrowth(fromBytes: 1 * gb + 280 * mb,
                                                                     toBytes: 2 * gb + 610 * mb,
                                                                     since: now.addingTimeInterval(-3 * hour))],
            history: history
        )
        switch scene {
        case .memoryConfirm:
            memory.pendingQuit = apps.filter { suggested.contains($0.id) }
        case .memoryRelaunch:
            memory.pendingRelaunch = apps.first { $0.name == "Google Chrome" }
        case .memoryFreed:
            let quit = apps.filter { suggested.contains($0.id) }
            let freed = quit.reduce(Int64(0)) { $0 + $1.footprintBytes }
            memory.showForSnapshot(
                snapshot: snapshot,
                apps: apps.filter { !suggested.contains($0.id) },
                background: background,
                suggested: [],
                growth: ["/Applications/Google Chrome.app": MemoryGrowth(fromBytes: 1 * gb + 280 * mb,
                                                                         toBytes: 2 * gb + 610 * mb,
                                                                         since: now.addingTimeInterval(-3 * hour))],
                history: history,
                receipt: MemoryQuitReceipt(
                    quit: quit.map { MemoryQuitReceipt.QuitApp(id: $0.id, name: $0.name, bundleURL: $0.bundleURL,
                                                               bytes: $0.footprintBytes) },
                    stillOpen: [],
                    availableBefore: snapshot.availableBytes,
                    availableAfter: snapshot.availableBytes + freed,
                    isRelaunch: false
                ),
                reopenDeadline: now.addingTimeInterval(MemoryModel.reopenWindow)
            )
        default:
            break
        }
        return memory
    }

    private static func memoryApp(
        _ name: String, _ path: String, _ bundleID: String, _ bytes: Int64, processes: Int,
        frontmost: Bool = false, lastUsed: Date?, audio: Bool = false, now: Date
    ) -> RunningAppMemory {
        RunningAppMemory(
            id: path,
            name: name,
            bundleIdentifier: bundleID,
            bundleURL: URL(fileURLWithPath: path),
            pid: 0,
            launchDate: now.addingTimeInterval(-8 * 3600),
            footprintBytes: bytes,
            processCount: processes,
            icon: NSWorkspace.shared.icon(forFile: path),
            isFrontmost: frontmost,
            lastActiveAt: lastUsed,
            idleSince: frontmost ? now : (lastUsed ?? now.addingTimeInterval(-6 * 3600)),
            isPlayingAudio: audio,
            isUsingMicrophone: false
        )
    }

    /// Right after a Safe clean: that level is empty, the space is back, and the receipt's
    /// undo window is open.
    static func showCleaned(_ model: DustyViewModel) {
        let freed = scan().levelResults[.safe]?.selectedBytes ?? 0
        model.freeSpaceBytes = freeBytes + freed
        model.scanResult = scan(safeCleaned: true)
        model.dustClearedAt = Date()
        model.lastDeletionResult = DeletionResult(
            entries: [DeletionEntry(path: "~/Library/Caches/com.spotify.client", bytes: freed,
                                    movedToTrash: false, dryRun: false, trashedPath: "/tmp/x", targetID: "user-caches")],
            bytesFreed: freed,
            skippedPaths: [],
            freeSpaceBefore: freeBytes,
            freeSpaceAfter: freeBytes + freed
        )
        model.bannerStyle = .undoable
        model.canUndo = true
        model.undoDeadline = Date().addingTimeInterval(DustyViewModel.undoWindow)
    }

    private static let advisories: [Advisory] = SmartAdvisor(applicationsDirectories: ["/nowhere"]).advisories(for: scan())
        .filter { $0.id == "orphan-unity-cache" || $0.id.hasPrefix("stale-") }

    private static func registryTarget(_ id: String) -> CleanupTarget? {
        CleanupTargetRegistry.all.first { $0.id == id }
    }

    /// One item: its name, its path under home, what it gives back, and how long ago it
    /// was used. The rest is for the special cases.
    private struct Item {
        let name: String
        let path: String
        let bytes: Int64
        let age: Double
        var ticked = true
        var onDisk: Int64?
        var usedBy: String?
        var kept: [String] = []
    }

    private static func result(_ id: String, _ items: [Item]) -> TargetScanResult? {
        guard let target = registryTarget(id) else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = items.map { item in
            ResolvedPath(
                id: "\(id)/\(item.name)",
                path: item.path.hasPrefix("~") ? home + item.path.dropFirst() : item.path,
                displayName: item.name,
                targetID: id,
                estimatedBytes: item.bytes,
                onDiskBytes: item.onDisk,
                isSelected: item.ticked && !target.needsUserSelection,
                lastModified: Date().addingTimeInterval(-86400 * item.age),
                inUseBy: item.usedBy,
                keptPaths: item.kept
            )
        }
        return TargetScanResult(target: target, resolvedPaths: paths)
    }

    private static func level(_ level: CleanupLevel, _ found: [TargetScanResult?]) -> LevelScanResult {
        let byID = Dictionary(uniqueKeysWithValues: found.compactMap { $0 }.map { ($0.id, $0) })
        let targets = CleanupTargetRegistry.targets(for: level).map { byID[$0.id] ?? TargetScanResult(target: $0, resolvedPaths: []) }
        return LevelScanResult(level: level, targetResults: targets)
    }

    private static func cache(_ id: String, _ megabytes: Int64, age: Double, usedBy: String? = nil) -> Item {
        Item(name: id, path: "~/Library/Caches/\(id)", bytes: megabytes * dmb, age: age, usedBy: usedBy)
    }

    static func scan(safeCleaned: Bool = false) -> FullScanResult {
        let busySafe = result("safari-cache", [
            Item(name: "WebKitCache", path: "~/Library/Caches/com.apple.Safari/WebKitCache", bytes: 640 * dmb, age: 0, usedBy: "Safari")
        ])
        let safe = safeCleaned ? level(.safe, [busySafe]) : level(.safe, [
            result("user-caches", [
                cache("com.apple.Music", 3_940, age: 1),
                cache("com.apple.podcasts", 1_870, age: 41),
                cache("com.apple.Maps", 720, age: 12),
                cache("com.apple.dt.Xcode", 610, age: 3),
                cache("com.apple.AppStore", 268, age: 64),
            ]),
            result("chrome-cache", [
                Item(name: "Default", path: "~/Library/Caches/Google/Chrome/Default", bytes: 2_460 * dmb, age: 1),
                Item(name: "Profile 1", path: "~/Library/Caches/Google/Chrome/Profile 1", bytes: 510 * dmb, age: 9),
            ]),
            result("desktop-app-caches", [
                Item(name: "Slack: CacheStorage", path: "~/Library/Application Support/Slack/Service Worker/CacheStorage", bytes: 1_120 * dmb, age: 2),
                Item(name: "Code: CachedData", path: "~/Library/Application Support/Code/CachedData", bytes: 480 * dmb, age: 5),
            ]),
            busySafe,
            result("user-logs", [Item(name: "DiagnosticMessages", path: "~/Library/Logs/DiagnosticMessages", bytes: 96 * dmb, age: 3)]),
        ])
        let developer = level(.developer, [
            result("xcode-derived-data", [
                Item(name: "Dusty-bqzvhxkcgmqoaf", path: "~/Library/Developer/Xcode/DerivedData/Dusty-bqzvhxkcgmqoaf", bytes: 6_820 * dmb, age: 0.3),
                Item(name: "Atlas-gyrfdtkeowmzqb", path: "~/Library/Developer/Xcode/DerivedData/Atlas-gyrfdtkeowmzqb", bytes: 4_310 * dmb, age: 78),
            ]),
            result("npm-cache", [Item(name: "_cacache", path: "~/.npm/_cacache", bytes: 7_380 * dmb, age: 2)]),
            result("uv-cache", [
                Item(name: "archive-v0", path: "~/.cache/uv/archive-v0", bytes: 5_200 * dmb, age: 1, onDisk: 18_900 * dmb,
                     kept: ["~/.cache/uv/archive-v0/a", "~/.cache/uv/archive-v0/b"]),
            ]),
            result("gradle-cache", [Item(name: "modules-2", path: "~/.gradle/caches/modules-2", bytes: 4_900 * dmb, age: 142)]),
            result("test-browsers", [
                Item(name: "chromium-1180", path: "~/Library/Caches/ms-playwright/chromium-1180", bytes: 1_840 * dmb, age: 96),
                Item(name: "webkit-2170", path: "~/Library/Caches/ms-playwright/webkit-2170", bytes: 960 * dmb, age: 96),
            ]),
            result("homebrew-cache", [Item(name: "downloads", path: "~/Library/Caches/Homebrew/downloads", bytes: 2_230 * dmb, age: 8)]),
            result("unity-cache", [Item(name: "packages", path: "~/Library/Unity/cache/packages", bytes: 4_200 * dmb, age: 300)]),
            result("pnpm-cache", [
                Item(name: "v10", path: "~/Library/pnpm/store/v10", bytes: 310 * dmb, age: 1, onDisk: 8_640 * dmb),
            ]),
            result("docker-prune", [Item(name: "Unused images, build cache and stopped containers", path: "docker:system prune", bytes: 6_200 * dmb, age: 0)]),
            result("deno-cache", [Item(name: "npm", path: "~/Library/Caches/deno/npm", bytes: 21 * dmb, age: 30)]),
            result("composer-cache", [Item(name: "files", path: "~/.composer/cache/files", bytes: 34 * dmb, age: 80)]),
        ])
        let deep = level(.deep, [
            result("empty-trash", [
                Item(name: "Old videos", path: "~/.Trash/Old videos", bytes: 1_640 * dmb, age: 52),
                Item(name: "slides.key", path: "~/.Trash/slides.key", bytes: 210 * dmb, age: 4),
            ]),
            result("old-simulators", [
                Item(name: "iPhone 16 Pro, iOS 26.1", path: "~/Library/Developer/CoreSimulator/Devices/A", bytes: 9_400 * dmb, age: 61),
                Item(name: "iPad Air, iOS 18.5", path: "~/Library/Developer/CoreSimulator/Devices/B", bytes: 5_150 * dmb, age: 190),
            ]),
            result("ollama-models", [Item(name: "Ollama Models", path: "~/.ollama/models", bytes: 14_700 * dmb, age: 33)]),
            result("downloads-installers", [
                Item(name: "Xcode_26.1.xip", path: "~/Downloads/Xcode_26.1.xip", bytes: 3_090 * dmb, age: 70),
                Item(name: "Docker.dmg", path: "~/Downloads/Docker.dmg", bytes: 610 * dmb, age: 120),
            ]),
            result("stale-project-artifacts", [
                Item(name: "landing-page/node_modules", path: "~/Code/landing-page/node_modules", bytes: 1_310 * dmb, age: 210),
                Item(name: "old-api/.venv", path: "~/Code/old-api/.venv", bytes: 870 * dmb, age: 330),
            ]),
            result("xcode-archives", [
                Item(name: "Dusty 2.1.0.xcarchive", path: "~/Library/Developer/Xcode/Archives/2026-09-26/Dusty 2.1.0.xcarchive", bytes: 380 * dmb, age: 90),
            ]),
        ])
        return FullScanResult(
            levelResults: [.safe: safe, .developer: developer, .deep: deep],
            scannedAt: Date().addingTimeInterval(-8 * 60)
        )
    }
}
#endif
