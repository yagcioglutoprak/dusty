import Foundation

/// Which folders in a shared cache folder Dusty recognizes.
///
/// Apps and tools are supposed to keep only throwaway data in there. Not all of them do,
/// and some people keep their own things there too. So a folder Dusty does not recognize
/// is listed, but never ticked and never part of a plan: somebody has to look at it.
enum KnownCaches {
    static func recognizes(_ name: String, in target: CleanupTarget) -> Bool {
        switch target.id {
        case "user-caches":
            // `com.spotify.client`: the folder macOS hands to an app for its cache.
            return name.split(separator: ".").count >= 3 || appCaches.contains(name.lowercased())
                || toolCaches.contains(name.lowercased())
        case "xdg-cache":
            return toolCaches.contains(name.lowercased())
        default:
            return true
        }
    }

    /// Plain-named folders of macOS and well-known apps in ~/Library/Caches.
    private static let appCaches: Set<String> = [
        "geoservices", "passkit", "familycircle", "gamekit", "mozilla", "opera software", "vivaldi", "chromium",
        "spotify", "discord", "slack", "steam", "webkit", "appstore", "desktop pictures",
    ]

    /// Command line tools that fill their folder again without a word.
    private static let toolCaches: Set<String> = [
        "act", "actcache", "bazel", "bazelisk", "black", "bower", "cabal", "ccache", "checkov", "codex-runtimes",
        "corepack", "dotslash", "electron", "electron-builder", "esbuild", "fontconfig", "gh", "ghostty", "go-build",
        "gofumpt", "golangci-lint", "gopls", "helm", "jedi", "matplotlib", "mesa_shader_cache", "mesa_shader_cache_db",
        "mypy", "node", "node-gyp", "nvim", "oh-my-posh", "osv-scalibr", "pip", "pip-tools", "pnpm", "pre-commit",
        "prisma", "prisma-nodejs", "puccinialin", "pylint", "pyright-python", "rod", "ruff", "sccache", "selenium",
        "starship", "staticcheck", "tealdeer", "thumbnails", "tldr", "trivy", "ts-node", "turbo", "typescript",
        "virtualenv", "vscode-ripgrep", "yarn", "yt-dlp", "zig",
    ]
}
