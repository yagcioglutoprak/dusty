import SwiftUI
import AppKit
import CleanerEngine

/// The whole panel: one screen at a time (home, a cleanup level, settings)
/// with the receipt toast and the confirmation sheet layered on top.
///
/// Everything is drawn inside the panel, never as a system sheet or popover. A
/// `MenuBarExtra(.window)` panel is a non-activating `NSPanel` that closes the
/// instant a modal sheet pulls focus away, which would dismiss the whole UI
/// mid-action. Keeping every interaction in-panel avoids the focus loss entirely.
struct MainPanelView: View {
    @ObservedObject var viewModel: DustyViewModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var updater: Updater
    @ObservedObject var memory: MemoryModel

    private var isAsking: Bool { viewModel.pendingClean != nil }

    var body: some View {
        ZStack(alignment: .bottom) {
            DustyTheme.canvas.ignoresSafeArea()

            screen
                .disabled(isAsking || memory.pendingQuit != nil || memory.pendingRelaunch != nil)

            if settings.hasSeenWelcome, !isAsking, let result = viewModel.lastDeletionResult {
                ResultToast(
                    result: result,
                    style: viewModel.bannerStyle,
                    undoDeadline: viewModel.undoDeadline,
                    undoWindow: DustyViewModel.undoWindow,
                    onUndo: { viewModel.undoLastDeletion() },
                    onDismiss: { viewModel.dismissResult() }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, toastBottomInset)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(1)
            } else if settings.hasSeenWelcome, !isAsking, memory.pendingQuit == nil, memory.pendingRelaunch == nil,
                      let receipt = memory.receipt {
                MemoryToast(
                    receipt: receipt,
                    reopenDeadline: memory.reopenDeadline,
                    reopenWindow: MemoryModel.reopenWindow,
                    onReopen: { memory.reopenQuitApps() },
                    onDismiss: { memory.dismissReceipt() }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, toastBottomInset)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(1)
            }

            if let pending = memory.pendingQuit, !isAsking {
                Color.black.opacity(0.4)
                    .contentShape(Rectangle())
                    .onTapGesture { memory.cancelQuit() }
                    .transition(.opacity)
                    .zIndex(2)
                MemoryQuitSheet(
                    apps: pending,
                    availableBefore: memory.snapshot?.availableBytes ?? 0,
                    availableAfter: memory.projectedAvailable(afterFreeing: pending.reduce(0) { $0 + $1.footprintBytes }),
                    onConfirm: { Task { await memory.confirmQuit() } },
                    onCancel: { memory.cancelQuit() }
                )
                .transition(.move(edge: .bottom))
                .zIndex(3)
            }

            if let app = memory.pendingRelaunch, !isAsking, memory.pendingQuit == nil {
                Color.black.opacity(0.4)
                    .contentShape(Rectangle())
                    .onTapGesture { memory.cancelRelaunch() }
                    .transition(.opacity)
                    .zIndex(2)
                MemoryQuitSheet(
                    apps: [app],
                    availableBefore: 0,
                    availableAfter: 0,
                    relaunch: true,
                    growth: memory.growth[app.id],
                    onConfirm: { Task { await memory.confirmRelaunch() } },
                    onCancel: { memory.cancelRelaunch() }
                )
                .transition(.move(edge: .bottom))
                .zIndex(3)
            }

            if let request = viewModel.pendingClean {
                Color.black.opacity(0.4)
                    .contentShape(Rectangle())
                    .onTapGesture { viewModel.cancelConfirmation() }
                    .transition(.opacity)
                    .zIndex(2)
                ConfirmationSheet(
                    request: request,
                    settings: settings,
                    onConfirm: { Task { await viewModel.confirmClean(settings: settings) } },
                    onCancel: { viewModel.cancelConfirmation() }
                )
                .transition(.move(edge: .bottom))
                .zIndex(3)
            }
        }
        .frame(width: DustyTheme.panelWidth, height: DustyTheme.panelHeight)
        .clipped()
        .background(quitShortcut)
        .animation(DustyTheme.navSpring, value: viewModel.route)
        .animation(DustyTheme.navSpring, value: settings.hasSeenWelcome)
        .animation(DustyTheme.revealSpring, value: viewModel.pendingClean)
        .animation(DustyTheme.revealSpring, value: viewModel.lastDeletionResult != nil)
        .animation(DustyTheme.revealSpring, value: memory.pendingQuit != nil)
        .animation(DustyTheme.revealSpring, value: memory.pendingRelaunch != nil)
        .animation(DustyTheme.revealSpring, value: memory.receipt != nil)
        .task {
            // First launch holds the silent auto-scan: the welcome screen explains
            // the model first and its button starts the scan, so the first scan is chosen.
            if settings.hasSeenWelcome {
                viewModel.scanIfNeeded(settings: settings)
            }
        }
        .onAppear {
            viewModel.startAutoRefresh(interval: settings.refreshIntervalSeconds)
            memory.panelOpened()
            Task { await viewModel.refreshUsage() }
        }
        .onChange(of: settings.refreshIntervalSeconds) { newValue in
            viewModel.startAutoRefresh(interval: newValue)
        }
    }

    // MARK: - Screens

    @ViewBuilder private var screen: some View {
        if !settings.hasSeenWelcome {
            WelcomeView(
                onScan: {
                    settings.hasSeenWelcome = true
                    viewModel.startScan(settings: settings)
                },
                onSkip: { settings.hasSeenWelcome = true }
            )
            .transition(.opacity.combined(with: .scale(scale: 0.98)))
        } else {
            switch viewModel.route {
            case .home:
                HomeView(viewModel: viewModel, settings: settings, updater: updater, memory: memory)
                    .transition(.move(edge: .leading).combined(with: .opacity))
            case .level(let level):
                LevelDetailView(level: level, viewModel: viewModel, settings: settings)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .makeRoom:
                MakeRoomView(viewModel: viewModel, settings: settings)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .memory:
                MemoryView(memory: memory, viewModel: viewModel, settings: settings)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            case .settings:
                SettingsView(settings: settings, updater: updater, viewModel: viewModel)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
    }

    /// On a level screen the receipt floats above the sticky Clean bar instead
    /// of over it, so the next clean is never blocked by the last one's receipt.
    private var toastBottomInset: CGFloat {
        switch viewModel.route {
        case .level(let level): return viewModel.itemCount(for: level) > 0 ? 66 : 12
        case .memory, .makeRoom: return 66
        case .home, .settings: return 12
        }
    }

    /// ⌘Q from any screen, the way every menu bar app behaves.
    private var quitShortcut: some View {
        Button("") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q", modifiers: .command)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
