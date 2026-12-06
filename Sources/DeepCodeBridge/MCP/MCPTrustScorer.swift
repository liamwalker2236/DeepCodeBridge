import Foundation

/// Deterministic trust classification for registry entries. Kept separate from
/// the network client so the exact policy is testable and displayed consistently
/// in discovery, installation, and audit views.
public enum MCPTrustScorer {
    public static func trust(for entry: MCPRegistryEntry, officialStatus: String?) -> MCPTrustBadge {
        if officialStatus == "deleted" || officialStatus == "deprecated" { return .reviewRequired }
        if isOfficial(entry) { return .official }
        guard let github = entry.github else {
            if entry.repositoryURL == nil, entry.usablePackage != nil { return .community }
            return .reviewRequired
        }
        if github.archived { return .reviewRequired }
        let approved = isApprovedLicense(github.license)
        let recent = github.pushedAt.map { Date().timeIntervalSince($0) < 400 * 86_400 } ?? false
        if github.stars >= 300, approved, recent { return .highTrust }
        if github.stars < 3 || !approved || !recent { return .reviewRequired }
        return .community
    }

    public static func score(for entry: MCPRegistryEntry) -> Int {
        var score = 0
        switch trust(for: entry, officialStatus: "active") {
        case .official: score += 55
        case .highTrust: score += 45
        case .community: score += 24
        case .reviewRequired: score += 4
        }
        if let github = entry.github {
            score += min(20, Int(Double(github.stars).squareRoot()))
            if let pushed = github.pushedAt, Date().timeIntervalSince(pushed) < 180 * 86_400 { score += 12 }
            if isApprovedLicense(github.license) { score += 8 }
            if github.archived { score -= 25 }
        }
        if entry.usablePackage != nil { score += 5 }
        if entry.remotes.isEmpty { score += 3 }
        return max(0, min(100, score))
    }

    public static func isOfficial(_ entry: MCPRegistryEntry) -> Bool {
        let lower = entry.registryName.lowercased()
        let officialPrefixes = [
            "io.modelcontextprotocol/", "io.github.modelcontextprotocol/",
            "com.anthropic/", "com.openai/", "dev.openai/", "com.github/", "io.github.github/",
            "com.microsoft/", "dev.azure/", "com.google/", "com.cloudflare/", "com.stripe/",
            "com.notion/", "app.linear/", "com.linear/", "com.supabase/", "com.mongodb/",
            "com.datadog/", "com.twilio/", "com.slack/", "com.figma/", "com.vercel/",
            "io.github.vercel/", "com.sentry/", "io.sentry/", "ai.exa/"
        ]
        if officialPrefixes.contains(where: { lower.hasPrefix($0) }) { return true }
        guard let repo = githubRepo(from: entry.repositoryURL) else { return false }
        let owner = repo.split(separator: "/").first.map { String($0).lowercased() } ?? ""
        return ["modelcontextprotocol", "anthropics", "openai", "github", "microsoft", "google", "cloudflare", "stripe", "notion", "figma", "vercel", "sentry", "supabase"].contains(owner)
    }

    public static func isApprovedLicense(_ license: String?) -> Bool {
        guard let license, !license.isEmpty else { return false }
        let normalized = license.uppercased()
        if normalized == "NOASSERTION" || normalized == "NONE" { return false }
        return normalized.contains("MIT") || normalized.contains("APACHE") || normalized.contains("BSD")
            || normalized.contains("ISC") || normalized.contains("MPL") || normalized.contains("GPL")
            || normalized.contains("UNLICENSE") || normalized.contains("CC0") || normalized.contains("Zlib")
    }

    public static func githubRepo(from url: String?) -> String? {
        guard let url, !url.isEmpty else { return nil }
        let pattern = #"github.com[/:]([^/]+)/([^/#?]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: url, options: [], range: NSRange(url.startIndex..<url.endIndex, in: url)),
              match.numberOfRanges >= 3 else { return nil }
        let ns = url as NSString
        let owner = ns.substring(with: match.range(at: 1))
        var repo = ns.substring(with: match.range(at: 2))
        if repo.hasSuffix(".git") { repo.removeLast(4) }
        return owner + "/" + repo
    }
}
