import Foundation

/// Docker's own command line tool, for the one target that goes through it.
enum DockerCLI {
    static func path(fileManager: FileManager = .default) -> String? {
        ["/opt/homebrew/bin/docker", "/usr/local/bin/docker"].first { fileManager.fileExists(atPath: $0) }
    }

    /// What `docker system prune` could give back. A hung daemon must not stall the
    /// scan; the short timeout just yields nothing.
    static func reclaimableBytes(_ docker: String) -> Int64 {
        guard let result = ProcessRunner.run(
            docker, arguments: ["system", "df", "--format", "{{.Type}}\t{{.Reclaimable}}"], timeout: 10
        ), result.status == 0 else { return 0 }
        return parseReclaimable(result.stdout)
    }

    /// Volumes are listed by `docker system df` but never pruned, so they do not count.
    static func parseReclaimable(_ output: String) -> Int64 {
        output.split(separator: "\n").reduce(0) { total, line in
            let columns = line.split(separator: "\t")
            guard columns.count == 2, !columns[0].contains("Volumes") else { return total }
            return total + (parseSize(String(columns[1])) ?? 0)
        }
    }

    static func parseReclaimed(_ output: String) -> Int64 {
        for line in output.split(separator: "\n") where line.contains("Total reclaimed space:") {
            return line.split(separator: ":", maxSplits: 1).last.flatMap { parseSize(String($0)) } ?? 0
        }
        return 0
    }

    /// Parse a docker CLI size like "591.7MB" or "1.082TB". `{{.Reclaimable}}` appends a
    /// percentage ("591.7MB (4%)"), so anything from the first parenthesis on is dropped.
    /// Docker prints decimal units (go-units): kB is 1000 bytes, GB is 10^9, up to PB.
    static func parseSize(_ text: String) -> Int64? {
        let trimmed = (text.split(separator: "(").first ?? "").trimmingCharacters(in: .whitespaces)
        if trimmed == "0" { return 0 }
        let units: [(String, Double)] = [
            ("PB", 1e15), ("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("kB", 1e3), ("B", 1)
        ]
        for (suffix, multiplier) in units where trimmed.hasSuffix(suffix) {
            let number = trimmed.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
            if let value = Double(number) { return Int64(value * multiplier) }
        }
        return nil
    }
}
