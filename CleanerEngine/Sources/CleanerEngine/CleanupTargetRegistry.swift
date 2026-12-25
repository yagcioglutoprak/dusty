import Foundation

/// Every place Dusty can clean. A path that no target here names is out of reach.
///
/// Targets never overlap: when one target's folder lies inside another's, the inner
/// target owns it and the outer one leaves it out (see `SafetyValidator.scope`). So
/// `~/Library/Caches/Homebrew` counts as Homebrew and not a second time as an app cache.
public enum CleanupTargetRegistry {
    public static let all: [CleanupTarget] = level1 + level2 + level3

    public static func targets(for level: CleanupLevel) -> [CleanupTarget] {
        all.filter { $0.level == level }
    }

    public static func target(id: String) -> CleanupTarget? {
        all.first { $0.id == id }
    }

    /// Real data that apps keep inside a cache folder. No target may take these, wherever
    /// they turn up: they are compared by their real location, so a linked cache folder
    /// changes nothing. A `*` may stand for part of a file name too.
    ///
    /// A target that names a folder in here itself (the opt-in AI models) can still clean
    /// that folder.
    public static let protectedSubpaths: [String] = modelStores + [
        // Dusty's own cache holds an update while it installs.
        "~/Library/Caches/sh.toprak.dusty",
        // Unsaved documents after a crash.
        "~/Library/Caches/Adobe*",
        "~/Library/Caches/TemporaryItems",
        "~/Library/Caches/Cleanup At Startup",
        // Files that still wait to be uploaded.
        "~/Library/Caches/rclone",
        "~/.cache/rclone",
        "~/Library/Caches/CloudKit",
        "~/Library/Caches/com.apple.bird",
        "~/Library/Caches/com.apple.cloudd",
        "~/Library/Caches/com.apple.nsurlsessiond",
        // An editor's own undo history of source files.
        "~/Library/Caches/JetBrains/*/LocalHistory",
        "~/Library/Caches/Google/AndroidStudio*/LocalHistory",
        // Unstaged changes pre-commit puts aside while it runs.
        "~/.cache/pre-commit/patch*",
        // Browser profiles with logins.
        "~/Library/Caches/ms-playwright-mcp",
        "~/Library/Caches/ms-playwright/mcp-*",
        "~/.cache/ms-playwright-mcp",
        "~/.cache/ms-playwright/mcp-*",
        "~/.cache/chrome-devtools-mcp",
        // Local databases and memories of tools that run from a cache.
        "~/Library/Caches/deno/*location_data",
        "~/.npm/_npx/*/node_modules/@modelcontextprotocol/server-memory",
        // Environments and tools that installed projects link to.
        "~/Library/Caches/pypoetry/virtualenvs",
        "~/.cache/pypoetry/virtualenvs",
        "~/Library/Caches/org.R-project.R",
        "~/.cache/R",
        "~/Library/Caches/Coursier/jvm",
        "~/Library/Caches/Coursier/arc",
        "~/.pub-cache/credentials.json",
        "~/.pub-cache/bin",
        "~/.pub-cache/global_packages",
        // Shell history, where some setups keep it.
        "~/.cache/zsh",
        "~/.cache/bash",
        "~/.cache/fish",
    ]

    /// Multi-gigabyte downloads somebody chose, not junk, and in some cases the login
    /// token next to them. Most tools put these in ~/.cache, some in ~/Library/Caches.
    private static let modelStores: [String] = [
        "huggingface", "lm-studio", "torch", "whisper", "gpt4all", "modelscope", "clip",
        "kagglehub", "chroma", "fastembed", "llama.cpp", "mlx", "nltk_data",
    ].flatMap { ["~/.cache/" + $0, "~/Library/Caches/" + $0] }

    // MARK: - Level 1: Safe

    public static let level1: [CleanupTarget] = [
        CleanupTarget(
            id: "user-caches",
            displayName: "App Caches",
            level: .safe,
            pathTemplates: ["~/Library/Caches"],
            category: "Caches",
            deletesContentsNotDirectory: true
        ),
        CleanupTarget(
            // Apps built on Chromium (Slack, Discord, VS Code, Claude, Postman and most
            // others) keep their caches in Application Support, where a sweep of
            // ~/Library/Caches misses them. `ChromiumAppCaches` finds them by layout.
            id: "desktop-app-caches",
            displayName: "Desktop App Caches",
            level: .safe,
            pathTemplates: ["~/Library/Application Support"],
            category: "Caches",
            usesDynamicPaths: true
        ),
        CleanupTarget(
            id: "user-logs",
            displayName: "App Logs",
            level: .safe,
            pathTemplates: ["~/Library/Logs"],
            category: "Logs",
            deletesContentsNotDirectory: true
        ),
        CleanupTarget(
            id: "safari-cache",
            displayName: "Safari Cache",
            level: .safe,
            pathTemplates: ["~/Library/Caches/com.apple.Safari"],
            category: "Browser",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Safari",
            requiresAppBundleID: "com.apple.Safari"
        ),
        CleanupTarget(
            id: "chrome-cache",
            displayName: "Chrome Cache",
            level: .safe,
            pathTemplates: [
                "~/Library/Caches/Google/Chrome",
                "~/Library/Application Support/Google/Chrome/*/Service Worker/CacheStorage",
            ],
            category: "Browser",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Google Chrome",
            requiresAppBundleID: "com.google.Chrome"
        ),
        CleanupTarget(
            id: "brave-cache",
            displayName: "Brave Cache",
            level: .safe,
            pathTemplates: [
                "~/Library/Caches/BraveSoftware/Brave-Browser",
                "~/Library/Application Support/BraveSoftware/Brave-Browser/*/Service Worker/CacheStorage",
            ],
            category: "Browser",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Brave Browser",
            requiresAppBundleID: "com.brave.Browser"
        ),
        CleanupTarget(
            id: "vivaldi-cache",
            displayName: "Vivaldi Cache",
            level: .safe,
            pathTemplates: [
                "~/Library/Caches/Vivaldi",
                "~/Library/Application Support/Vivaldi/*/Service Worker/CacheStorage",
            ],
            category: "Browser",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Vivaldi",
            requiresAppBundleID: "com.vivaldi.Vivaldi"
        ),
        CleanupTarget(
            id: "arc-cache",
            displayName: "Arc Cache",
            level: .safe,
            pathTemplates: [
                "~/Library/Caches/Arc",
                "~/Library/Application Support/Arc/User Data/*/Service Worker/CacheStorage",
            ],
            category: "Browser",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Arc",
            requiresAppBundleID: "company.thebrowser.Browser"
        ),
        CleanupTarget(
            // Firefox keeps the disk cache of each profile under this root.
            id: "firefox-cache",
            displayName: "Firefox Cache",
            level: .safe,
            pathTemplates: ["~/Library/Caches/Firefox/Profiles"],
            category: "Browser",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Firefox",
            requiresAppBundleID: "org.mozilla.firefox"
        ),
        CleanupTarget(
            id: "edge-cache",
            displayName: "Edge Cache",
            level: .safe,
            pathTemplates: [
                "~/Library/Caches/Microsoft Edge",
                "~/Library/Application Support/Microsoft Edge/*/Service Worker/CacheStorage",
            ],
            category: "Browser",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Microsoft Edge",
            requiresAppBundleID: "com.microsoft.edgemac"
        ),
        CleanupTarget(
            // Opt-in: next to the streaming cache, this folder holds the songs somebody
            // downloaded for offline listening.
            id: "spotify-cache",
            displayName: "Spotify Offline Data",
            level: .safe,
            pathTemplates: ["~/Library/Application Support/Spotify/PersistentCache"],
            category: "Caches",
            deletesContentsNotDirectory: true,
            comeback: .download,
            requiresAppClosed: "Spotify",
            requiresAppBundleID: "com.spotify.client",
            requiresExplicitOptIn: true
        ),
        CleanupTarget(
            // The sandboxed Teams keeps its caches in its container, which the
            // ~/Library/Caches sweep does not reach.
            id: "teams-cache",
            displayName: "Microsoft Teams Cache",
            level: .safe,
            pathTemplates: ["~/Library/Containers/com.microsoft.teams2/Data/Library/Caches"],
            category: "Caches",
            deletesContentsNotDirectory: true,
            requiresAppClosed: "Microsoft Teams",
            requiresAppBundleID: "com.microsoft.teams2"
        ),
        CleanupTarget(
            // Zoom keeps every update installer it ever downloaded. Only AutoUpdater is
            // listed, never zoom.us itself (meeting data, settings).
            id: "zoom-updates",
            displayName: "Zoom Update Installers",
            level: .safe,
            pathTemplates: ["~/Library/Application Support/zoom.us/AutoUpdater"],
            category: "Caches",
            deletesContentsNotDirectory: true,
            comeback: .download,
            requiresAppClosed: "zoom.us",
            requiresAppBundleID: "us.zoom.xos"
        ),
        CleanupTarget(
            // Media comes back from Telegram's cloud on demand, except that of secret
            // chats, which exists nowhere else. So nothing here is ticked. The App Store build
            // keeps one media cache per account in its group container, the telegram.org
            // build uses fixed folders under tdata. Chats and settings are never reached.
            id: "telegram-media-cache",
            displayName: "Telegram Media Cache",
            level: .safe,
            pathTemplates: [
                "~/Library/Application Support/Telegram Desktop/tdata/user_data/cache",
                "~/Library/Application Support/Telegram Desktop/tdata/user_data/media_cache",
                "~/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/account-*/postbox/media",
                "~/Library/Group Containers/6N38VWS5BX.ru.keepcoder.Telegram/appstore/account-*/postbox/media",
            ],
            category: "Caches",
            deletesContentsNotDirectory: true,
            comeback: .download,
            requiresAppClosed: "Telegram",
            requiresAppBundleID: "ru.keepcoder.Telegram",
            requiresExplicitOptIn: true
        ),
    ]

    // MARK: - Level 2: Developer

    public static let level2: [CleanupTarget] = [
        CleanupTarget(
            id: "xcode-derived-data",
            displayName: "Xcode DerivedData",
            level: .developer,
            pathTemplates: ["~/Library/Developer/Xcode/DerivedData"],
            category: "Xcode",
            deletesContentsNotDirectory: true,
            comeback: .rebuild
        ),
        CleanupTarget(
            id: "xcode-previews",
            displayName: "Xcode SwiftUI Previews",
            level: .developer,
            pathTemplates: ["~/Library/Developer/Xcode/UserData/Previews"],
            category: "Xcode",
            deletesContentsNotDirectory: true,
            comeback: .rebuild
        ),
        CleanupTarget(
            // Debug symbols Xcode copies from every device and system version it ever
            // met. The newest version of each device model stays.
            id: "xcode-device-support",
            displayName: "Old Device Support Files",
            level: .developer,
            pathTemplates: DeviceSupport.roots,
            category: "Xcode",
            comeback: .download,
            usesDynamicPaths: true
        ),
        CleanupTarget(
            id: "core-simulator-caches",
            displayName: "Simulator Caches",
            level: .developer,
            pathTemplates: ["~/Library/Developer/CoreSimulator/Caches"],
            category: "Simulator",
            deletesContentsNotDirectory: true,
            comeback: .rebuild
        ),
        CleanupTarget(
            id: "simulator-unavailable",
            displayName: "Unavailable Simulators",
            level: .developer,
            pathTemplates: [],
            category: "Simulator",
            comeback: .never,
            action: .simctlDeleteUnavailable,
            usesDynamicPaths: true,
            // A simulator also counts as unavailable while another Xcode is selected, and
            // the data inside it does not come back.
            requiresExplicitOptIn: true
        ),
        CleanupTarget(
            // Only npm's own folders: some people install global tools into ~/.npm too.
            id: "npm-cache",
            displayName: "npm Cache",
            level: .developer,
            pathTemplates: ["~/.npm/_cacache", "~/.npm/_logs", "~/.npm/_prebuilds"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "yarn-cache",
            displayName: "Yarn Cache",
            level: .developer,
            pathTemplates: ["~/Library/Caches/Yarn", "~/.yarn/cache", "~/.yarn/berry/cache"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "pnpm-cache",
            displayName: "pnpm Store",
            level: .developer,
            pathTemplates: ["~/Library/pnpm/store", "~/Library/Caches/pnpm"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "pip-cache",
            displayName: "pip Cache",
            level: .developer,
            pathTemplates: [
                "~/Library/Caches/pip",
                "~/Library/Caches/pypoetry/cache",
                "~/Library/Caches/pypoetry/artifacts",
                "~/Library/Caches/pdm",
            ],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            // uvx runs tools straight out of archive-v0, one folder per tool.
            id: "uv-cache",
            displayName: "uv Cache",
            level: .developer,
            pathTemplates: ["~/.cache/uv", "~/Library/Caches/uv"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download,
            inUseDepth: 2
        ),
        CleanupTarget(
            id: "gradle-cache",
            displayName: "Gradle Cache",
            level: .developer,
            pathTemplates: ["~/.gradle/caches", "~/.gradle/wrapper/dists"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "cocoapods-cache",
            displayName: "CocoaPods Cache",
            level: .developer,
            pathTemplates: ["~/Library/Caches/CocoaPods"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "swiftpm-cache",
            displayName: "SwiftPM Cache",
            level: .developer,
            pathTemplates: ["~/Library/Caches/org.swift.swiftpm"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "cargo-cache",
            displayName: "Cargo Cache",
            level: .developer,
            pathTemplates: [
                "~/.cargo/registry/cache",
                "~/.cargo/registry/index",
                "~/.cargo/registry/src",
                "~/.cargo/git/checkouts",
                "~/.cargo/git/db",
            ],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "go-cache",
            displayName: "Go Build and Module Cache",
            level: .developer,
            pathTemplates: ["~/Library/Caches/go-build", "~/go/pkg/mod/cache/download"],
            category: "Build Cache",
            deletesContentsNotDirectory: true,
            comeback: .rebuild
        ),
        CleanupTarget(
            id: "homebrew-cache",
            displayName: "Homebrew Downloads",
            level: .developer,
            pathTemplates: ["~/Library/Caches/Homebrew"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "composer-cache",
            displayName: "Composer Cache",
            level: .developer,
            pathTemplates: ["~/.composer/cache", "~/Library/Caches/composer"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "bun-cache",
            displayName: "Bun Install Cache",
            level: .developer,
            pathTemplates: ["~/.bun/install/cache"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "dart-pub-cache",
            displayName: "Dart and Flutter Packages",
            level: .developer,
            pathTemplates: ["~/.pub-cache"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "deno-cache",
            displayName: "Deno Cache",
            level: .developer,
            pathTemplates: ["~/Library/Caches/deno"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            // Whole browsers, one per version, that test tools download for themselves.
            id: "test-browsers",
            displayName: "Playwright, Puppeteer and Cypress Browsers",
            level: .developer,
            pathTemplates: [
                "~/Library/Caches/ms-playwright",
                "~/Library/Caches/ms-playwright-go",
                "~/Library/Caches/Cypress",
                "~/.cache/puppeteer",
            ],
            category: "Test Browsers",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "electron-build-cache",
            displayName: "Electron Build Downloads",
            level: .developer,
            pathTemplates: [
                "~/Library/Caches/electron",
                "~/Library/Caches/electron-builder",
                "~/Library/Caches/node-gyp",
            ],
            category: "Build Cache",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "compiler-cache",
            displayName: "ccache",
            level: .developer,
            pathTemplates: ["~/Library/Caches/ccache", "~/.ccache"],
            category: "Build Cache",
            deletesContentsNotDirectory: true,
            comeback: .rebuild
        ),
        CleanupTarget(
            id: "lima-downloads",
            displayName: "Lima and Colima Downloads",
            level: .developer,
            pathTemplates: ["~/Library/Caches/lima", "~/Library/Caches/colima"],
            category: "Virtual Machines",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            // The cache folder command line tools share (pre-commit, gh and friends).
            // The model stores some tools keep here are left out, see `protectedSubpaths`,
            // and folders of tools Dusty does not know are not ticked, see `KnownCaches`.
            id: "xdg-cache",
            displayName: "Command Line Tool Caches",
            level: .developer,
            pathTemplates: ["~/.cache"],
            category: "Caches",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "maven-wrapper",
            displayName: "Maven Versions",
            level: .developer,
            pathTemplates: ["~/.m2/wrapper/dists"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            // Opt-in: `mvn install` puts locally built artifacts here that no remote
            // repository can give back, unlike a pure download cache.
            id: "maven-repository",
            displayName: "Maven Local Repository",
            level: .developer,
            pathTemplates: ["~/.m2/repository"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .never,
            requiresExplicitOptIn: true
        ),
        CleanupTarget(
            id: "kotlin-native",
            displayName: "Kotlin/Native Toolchains",
            level: .developer,
            pathTemplates: ["~/.konan"],
            category: "Build Cache",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "android-studio-cache",
            displayName: "Android Studio Caches",
            level: .developer,
            pathTemplates: [
                "~/Library/Caches/Google/AndroidStudio*",
                "~/.android/cache",
                "~/.android/build-cache",
            ],
            category: "IDE",
            deletesContentsNotDirectory: true,
            comeback: .rebuild,
            requiresAppClosed: "Android Studio",
            requiresAppBundleID: "com.google.android.studio"
        ),
        CleanupTarget(
            id: "jetbrains-cache",
            displayName: "JetBrains IDE Caches",
            level: .developer,
            pathTemplates: ["~/Library/Caches/JetBrains"],
            category: "IDE",
            deletesContentsNotDirectory: true,
            comeback: .rebuild
        ),
        CleanupTarget(
            id: "unity-cache",
            displayName: "Unity Asset Cache",
            level: .developer,
            pathTemplates: ["~/Library/Unity/cache"],
            category: "Build Cache",
            deletesContentsNotDirectory: true,
            comeback: .download
        ),
        CleanupTarget(
            id: "docker-prune",
            displayName: "Docker Unused Data",
            level: .developer,
            pathTemplates: [],
            category: "Docker",
            comeback: .rebuild,
            action: .dockerPrune,
            usesDynamicPaths: true,
            requiresExplicitOptIn: true
        ),
    ]

    // MARK: - Level 3: Deep

    public static let level3: [CleanupTarget] = [
        CleanupTarget(
            id: "empty-trash",
            displayName: "Trash",
            level: .deep,
            pathTemplates: ["~/.Trash"],
            category: "Trash",
            deletesContentsNotDirectory: true,
            comeback: .never,
            // The destination is the Trash, so moving an item there would do nothing.
            bypassesTrash: true,
            requiresIndividualSelection: true,
            attendedOnly: true
        ),
        CleanupTarget(
            id: "downloads-installers",
            displayName: "Old Installers in Downloads",
            level: .deep,
            pathTemplates: ["~/Downloads"],
            category: "Downloads",
            comeback: .never,
            usesDynamicPaths: true,
            requiresIndividualSelection: true
        ),
        CleanupTarget(
            // System images Finder downloads to update or restore a device.
            id: "ios-firmware",
            displayName: "iPhone and iPad Software Updates",
            level: .deep,
            pathTemplates: [
                "~/Library/iTunes/iPhone Software Updates",
                "~/Library/iTunes/iPad Software Updates",
                "~/Library/iTunes/iPod Software Updates",
            ],
            category: "Downloads",
            deletesContentsNotDirectory: true,
            comeback: .download,
            requiresIndividualSelection: true
        ),
        CleanupTarget(
            // Archives hold the dSYMs of builds already shipped, which nothing can
            // regenerate, so each one is a separate choice.
            id: "xcode-archives",
            displayName: "Xcode Archives",
            level: .deep,
            pathTemplates: ["~/Library/Developer/Xcode/Archives"],
            category: "Xcode",
            comeback: .never,
            usesDynamicPaths: true,
            requiresIndividualSelection: true
        ),
        CleanupTarget(
            id: "old-simulators",
            displayName: "Simulators",
            level: .deep,
            pathTemplates: ["~/Library/Developer/CoreSimulator/Devices"],
            category: "Simulator",
            comeback: .never,
            action: .simctlDeleteDevice,
            usesDynamicPaths: true,
            requiresIndividualSelection: true
        ),
        CleanupTarget(
            id: "diagnostic-logs",
            displayName: "Crash Reports",
            level: .deep,
            pathTemplates: [
                "~/Library/Logs/DiagnosticReports",
                "/Library/Logs/DiagnosticReports",
                "~/Library/Logs/CrashReporter",
            ],
            category: "Logs",
            comeback: .never,
            requiresIndividualSelection: true,
            respectsLogAgeThreshold: true
        ),
        CleanupTarget(
            // One folder per tool. A tool runs right out of here and may keep files of its
            // own beside its code, so each one is a separate choice.
            id: "npx-tools",
            displayName: "npx Tools",
            level: .deep,
            pathTemplates: ["~/.npm/_npx"],
            category: "Package Manager",
            deletesContentsNotDirectory: true,
            comeback: .download,
            requiresIndividualSelection: true
        ),
        CleanupTarget(
            // Models are multi-gigabyte downloads somebody chose: strictly opt-in.
            id: "ollama-models",
            displayName: "Ollama Models",
            level: .deep,
            pathTemplates: ["~/.ollama/models"],
            category: "AI Models",
            comeback: .download,
            requiresExplicitOptIn: true
        ),
        CleanupTarget(
            // The stores other AI tools keep. Same rule as Ollama, listed one by one.
            // Only model folders are named, never the tokens, settings or chats beside them.
            id: "ai-model-caches",
            displayName: "AI Models",
            level: .deep,
            pathTemplates: [
                "~/.cache/huggingface/hub",
                "~/.cache/torch/hub",
                "~/.cache/whisper",
                "~/.cache/lm-studio/models",
                "~/.lmstudio/models",
                "~/.cache/gpt4all",
                "~/.cache/modelscope/hub",
                "~/.cache/clip",
                "~/.cache/kagglehub",
                "~/Library/Caches/llama.cpp",
            ],
            category: "AI Models",
            deletesContentsNotDirectory: true,
            comeback: .download,
            requiresExplicitOptIn: true
        ),
        CleanupTarget(
            // The on-device model Chrome downloads for its writing features, about 4 GB.
            id: "chrome-ai-model",
            displayName: "Chrome's Built-in AI Model",
            level: .deep,
            pathTemplates: ["~/Library/Application Support/Google/Chrome/OptGuideOnDeviceModel"],
            category: "AI Models",
            deletesContentsNotDirectory: true,
            comeback: .download,
            requiresAppClosed: "Google Chrome",
            requiresAppBundleID: "com.google.Chrome",
            requiresExplicitOptIn: true
        ),
        CleanupTarget(
            // node_modules, Cargo targets, virtualenvs, Pods: build output inside
            // projects nobody touched for 30 days. The tool's manifest has to sit next to
            // the folder, and the project's own files decide its age.
            id: "stale-project-artifacts",
            displayName: "Build Folders of Old Projects",
            level: .deep,
            pathTemplates: StaleProjectScanner.scanRootTemplates,
            category: "Projects",
            comeback: .rebuild,
            usesDynamicPaths: true,
            requiresIndividualSelection: true
        ),
        CleanupTarget(
            // Each one is removed with `tmutil deletelocalsnapshots <date>`. These are
            // backups, so by hand only. Snapshots of macOS updates are never offered.
            id: "time-machine-snapshots",
            displayName: "Time Machine Local Snapshots",
            level: .deep,
            pathTemplates: [],
            category: "Snapshots",
            comeback: .never,
            action: .tmutilDeleteSnapshot,
            usesDynamicPaths: true,
            requiresIndividualSelection: true
        ),
    ]
}
