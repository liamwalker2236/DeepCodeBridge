import Foundation
import Observation

public enum MCPTrustBadge: String, Codable, Sendable, CaseIterable {
    case official = "Official"
    case highTrust = "High Trust"
    case community = "Community"
    case reviewRequired = "Review Required"

    public var symbol: String {
        switch self {
        case .official: "checkmark.seal.fill"
        case .highTrust: "star.circle.fill"
        case .community: "person.2.fill"
        case .reviewRequired: "exclamationmark.triangle.fill"
        }
    }
}

public struct MCPRegistryEnvField: Identifiable, Codable, Hashable, Sendable {
    public let key: String
    public let summary: String
    public let required: Bool
    public let secret: Bool
    public var id: String { key }

    public init(key: String, summary: String, required: Bool, secret: Bool) {
        self.key = key
        self.summary = summary
        self.required = required
        self.secret = secret
    }
}

public struct MCPRegistryPackage: Codable, Hashable, Sendable {
    public let registryType: String
    public let identifier: String
    public let version: String?
    public let runtimeHint: String?
    public let runtimeArguments: [String]
    public let environment: [MCPRegistryEnvField]

    public init(registryType: String, identifier: String, version: String?, runtimeHint: String?, runtimeArguments: [String], environment: [MCPRegistryEnvField]) {
        self.registryType = registryType
        self.identifier = identifier
        self.version = version
        self.runtimeHint = runtimeHint
        self.runtimeArguments = runtimeArguments
        self.environment = environment
    }
}

public struct MCPRegistryRemote: Codable, Hashable, Sendable {
    public let type: String
    public let url: String
    public let headers: [MCPRegistryEnvField]

    public init(type: String, url: String, headers: [MCPRegistryEnvField]) {
        self.type = type
        self.url = url
        self.headers = headers
    }
}

public struct MCPGitHubTrust: Codable, Hashable, Sendable {
    public let stars: Int
    public let pushedAt: Date?
    public let license: String?
    public let ownerType: String?
    public let archived: Bool

    public init(stars: Int, pushedAt: Date?, license: String?, ownerType: String?, archived: Bool) {
        self.stars = stars
        self.pushedAt = pushedAt
        self.license = license
        self.ownerType = ownerType
        self.archived = archived
    }
}

public struct MCPRegistryEntry: Identifiable, Hashable, Sendable {
    public let registryName: String
    public let title: String
    public let summary: String
    public let version: String
    public let repositoryURL: String?
    public let websiteURL: String?
    public let publishedAt: Date?
    public let updatedAt: Date?
    public let packages: [MCPRegistryPackage]
    public let remotes: [MCPRegistryRemote]
    public let categories: [String]
    public let capabilities: [String]
    public var github: MCPGitHubTrust?
    public var trust: MCPTrustBadge
    public var trustScore: Int

    public var id: String { registryName }

    public var displayName: String {
        if !title.isEmpty { return title }
        let tail = registryName.split(separator: "/").last.map(String.init) ?? registryName
        return tail.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
    }

    public var publisher: String {
        registryName.split(separator: "/").first.map(String.init) ?? registryName
    }

    public var usablePackage: MCPRegistryPackage? {
        packages.first(where: { package in
            let type = package.registryType.lowercased()
            return type == "npm" || type == "pypi" || type == "oci" || type == "docker"
        })
    }

    public var preferredRemote: MCPRegistryRemote? {
        remotes.first(where: { $0.type == "streamable-http" }) ?? remotes.first
    }

    public var installMedium: String {
        if let package = usablePackage {
            return "\(package.registryType) · \(package.identifier)"
        }
        if let remote = preferredRemote { return "remote · \(remote.url)" }
        return "No supported package or remote transport"
    }

    public var commandPreview: String {
        if let package = usablePackage { return Self.packageCommand(package).joined(separator: " ") }
        if let remote = preferredRemote { return remote.url }
        return "Unavailable"
    }

    public var canInstall: Bool { usablePackage != nil || preferredRemote != nil }

    public var definition: MCPServerDefinition? {
        let symbol = categories.first == "Game Dev" ? "gamecontroller" : "puzzlepiece.extension"
        if let package = usablePackage {
            let invocation = Self.packageCommand(package)
            guard let command = invocation.first else { return nil }
            let fields = package.environment.map {
                MCPEnvField(key: $0.key, label: $0.summary.isEmpty ? $0.key : $0.summary, placeholder: "Required by \(displayName)", isSecret: $0.secret, required: $0.required)
            }
            return MCPServerDefinition(
                id: "registry-\(Self.slug(registryName))",
                name: displayName,
                summary: summary,
                symbol: symbol,
                category: categories.first ?? "Registry",
                transport: .stdio,
                command: command,
                args: Array(invocation.dropFirst()),
                envFields: fields,
                docsURL: repositoryURL ?? websiteURL,
                isCurated: false,
                note: "Official MCP Registry · \(registryName) · v\(version)"
            )
        }
        if let remote = preferredRemote {
            let fields = remote.headers.map {
                MCPEnvField(key: $0.key, label: $0.summary.isEmpty ? $0.key : $0.summary, placeholder: "HTTP header value", isSecret: $0.secret, required: $0.required)
            }
            return MCPServerDefinition(
                id: "registry-\(Self.slug(registryName))",
                name: displayName,
                summary: summary,
                symbol: "network",
                category: categories.first ?? "Registry",
                transport: .http,
                url: remote.url,
                envFields: fields,
                docsURL: repositoryURL ?? websiteURL,
                isCurated: false,
                note: "Official MCP Registry · \(registryName) · \(remote.type)"
            )
        }
        return nil
    }

    private static func packageCommand(_ package: MCPRegistryPackage) -> [String] {
        let type = package.registryType.lowercased()
        let hint = package.runtimeHint?.lowercased()
        let base: [String]
        switch type {
        case "npm":
            base = (hint == "npx" ? ["npx"] : ["npx"]) + ["-y", package.identifier]
        case "pypi":
            base = (hint == "uvx" ? ["uvx"] : ["uvx"]) + [package.identifier]
        case "oci", "docker":
            base = ["docker", "run", "-i", "--rm", package.identifier]
        default:
            base = [package.runtimeHint ?? package.identifier]
        }
        return base + package.runtimeArguments
    }

    private static func slug(_ value: String) -> String {
        let mapped = value.lowercased().map { character -> Character in
            character.isLetter || character.isNumber ? character : "-"
        }
        let collapsed = String(mapped)
            .replacingOccurrences(of: "-+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return String(collapsed.prefix(70))
    }
}

// MARK: - Wire models

private struct RegistryEnvelope: Decodable {
    let servers: [RegistryItem]
    let metadata: RegistryMetadata?
}

private struct RegistryMetadata: Decodable {
    let nextCursor: String?
    let count: Int?
}

private struct RegistryItem: Decodable {
    let server: RegistryServer
    let meta: RegistryItemMeta?

    enum CodingKeys: String, CodingKey {
        case server
        case meta = "_meta"
    }
}

private struct RegistryItemMeta: Decodable {
    let official: RegistryOfficial?
    enum CodingKeys: String, CodingKey { case official = "io.modelcontextprotocol.registry/official" }
}

private struct RegistryOfficial: Decodable {
    let status: String?
    let publishedAt: String?
    let updatedAt: String?
    let isLatest: Bool?
}

private struct RegistryServer: Decodable {
    let name: String
    let title: String?
    let description: String?
    let version: String?
    let websiteUrl: String?
    let repository: RegistryRepository?
    let packages: [RegistryPackage]?
    let remotes: [RegistryRemote]?
}

private struct RegistryRepository: Decodable {
    let url: String?
    let source: String?
}

private struct RegistryPackage: Decodable {
    let registryType: String?
    let identifier: String?
    let version: String?
    let runtimeHint: String?
    let runtimeArguments: [RegistryArgument]?
    let environmentVariables: [RegistryEnv]?
    let transport: RegistryTransport?
}

private struct RegistryArgument: Decodable {
    let value: String?
    let type: String?
}

private struct RegistryTransport: Decodable {
    let type: String?
}

private struct RegistryEnv: Decodable {
    let name: String?
    let description: String?
    let isRequired: Bool?
    let isSecret: Bool?
}

private struct RegistryRemote: Decodable {
    let type: String?
    let url: String?
    let headers: [RegistryHeader]?
}

private struct RegistryHeader: Decodable {
    let name: String?
    let description: String?
    let isRequired: Bool?
    let isSecret: Bool?
}

// MARK: - Service

/// Talks to the Official MCP Registry, derives capability/trust metadata, and
/// enriches servers with a one-hour GitHub reputation cache. The store below
/// consumes this actor; the legacy name remains as a source-compatible alias.
public actor MCPRegistryService {
    public static let endpoint = URL(string: "https://registry.modelcontextprotocol.io/v0/servers")!
    private var githubCache: [String: CachedGitHub]
    private let defaults: UserDefaults
    private var activeFetches: Set<String> = []

    private struct CachedGitHub: Codable, Sendable {
        let trust: MCPGitHubTrust?
        let fetchedAt: Date
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "DeepCodeBridge.registry.github.v1"),
           let decoded = try? JSONDecoder().decode([String: CachedGitHub].self, from: data) {
            self.githubCache = decoded
        } else {
            self.githubCache = [:]
        }
    }

    public struct Page: Sendable {
        public let entries: [MCPRegistryEntry]
        public let nextCursor: String?
        public let total: Int
    }

    public func fetch(query: String, cursor: String?) async throws -> Page {
        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        var items = [URLQueryItem(name: "limit", value: "24")]
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "search", value: trimmed)) }
        if let cursor, !cursor.isEmpty { items.append(URLQueryItem(name: "cursor", value: cursor)) }
        components.queryItems = items
        guard let url = components.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("DeepCodeBridge/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw RegistryError.http(code)
        }
        let envelope = try JSONDecoder().decode(RegistryEnvelope.self, from: data)
        var entries: [MCPRegistryEntry] = envelope.servers.compactMap { item in
            let official = item.meta?.official
            if official?.isLatest == false { return nil }
            let server = item.server
            let packages = (server.packages ?? []).compactMap { raw -> MCPRegistryPackage? in
                guard let identifier = raw.identifier, !identifier.isEmpty else { return nil }
                return MCPRegistryPackage(
                    registryType: raw.registryType ?? "unknown",
                    identifier: identifier,
                    version: raw.version,
                    runtimeHint: raw.runtimeHint,
                    runtimeArguments: (raw.runtimeArguments ?? []).compactMap { $0.value },
                    environment: (raw.environmentVariables ?? []).compactMap { env in
                        guard let name = env.name, !name.isEmpty else { return nil }
                        return MCPRegistryEnvField(
                            key: name,
                            summary: env.description ?? "",
                            required: env.isRequired ?? false,
                            secret: env.isSecret ?? (env.isRequired ?? false)
                        )
                    }
                )
            }
            let remotes = (server.remotes ?? []).compactMap { remote -> MCPRegistryRemote? in
                guard let url = remote.url, !url.isEmpty else { return nil }
                return MCPRegistryRemote(
                    type: remote.type ?? "streamable-http",
                    url: url,
                    headers: (remote.headers ?? []).compactMap { header in
                        guard let name = header.name, !name.isEmpty else { return nil }
                        return MCPRegistryEnvField(
                            key: name,
                            summary: header.description ?? "",
                            required: header.isRequired ?? false,
                            secret: header.isSecret ?? true
                        )
                    }
                )
            }
            var entry = MCPRegistryEntry(
                registryName: server.name,
                title: server.title ?? "",
                summary: server.description ?? "No description supplied by the publisher.",
                version: server.version ?? "latest",
                repositoryURL: server.repository?.url,
                websiteURL: server.websiteUrl,
                publishedAt: Self.date(official?.publishedAt),
                updatedAt: Self.date(official?.updatedAt ?? official?.publishedAt),
                packages: packages,
                remotes: remotes,
                categories: Self.categories(for: server, packages: packages),
                capabilities: Self.capabilities(for: server, packages: packages, remotes: remotes),
                github: nil,
                trust: .community,
                trustScore: 0
            )
            entry.trust = MCPTrustScorer.trust(for: entry, officialStatus: official?.status)
            entry.trustScore = MCPTrustScorer.score(for: entry)
            return entry
        }

        // A page can contain historical versions despite the isLatest hint.
        var seen = Set<String>()
        entries = entries.filter { seen.insert($0.registryName).inserted }
        return Page(entries: entries, nextCursor: envelope.metadata?.nextCursor, total: envelope.metadata?.count ?? entries.count)
    }

    public func githubTrust(repositoryURL: String?) async -> MCPGitHubTrust? {
        guard let repo = Self.githubRepo(from: repositoryURL) else { return nil }
        if let cached = githubCache[repo], Date().timeIntervalSince(cached.fetchedAt) < 3_600 {
            return cached.trust
        }
        guard !activeFetches.contains(repo) else { return githubCache[repo]?.trust }
        activeFetches.insert(repo)
        defer { activeFetches.remove(repo) }

        var request = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)")!)
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("DeepCodeBridge/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let trust: MCPGitHubTrust?
        if let (data, response) = try? await URLSession.shared.data(for: request),
           let http = response as? HTTPURLResponse,
           (200..<300).contains(http.statusCode),
           let json = try? JSONValue.decode(data) {
            let formatter = ISO8601DateFormatter()
            trust = MCPGitHubTrust(
                stars: json["stargazers_count"]?.intValue ?? 0,
                pushedAt: json["pushed_at"]?.stringValue.flatMap(formatter.date(from:)),
                license: json["license"]?["spdx_id"]?.stringValue,
                ownerType: json["owner"]?["type"]?.stringValue,
                archived: json["archived"]?.boolValue ?? false
            )
        } else {
            trust = nil
        }
        githubCache[repo] = CachedGitHub(trust: trust, fetchedAt: Date())
        persistCache()
        return trust
    }

    public func trust(entry: MCPRegistryEntry, github: MCPGitHubTrust?) -> (MCPTrustBadge, Int) {
        var enriched = entry
        enriched.github = github
        let badge = MCPTrustScorer.trust(for: enriched, officialStatus: "active")
        return (badge, MCPTrustScorer.score(for: enriched))
    }

    private func persistCache() {
        let trimmed = githubCache.filter { Date().timeIntervalSince($0.value.fetchedAt) < 86_400 }
        if let data = try? JSONEncoder().encode(trimmed) {
            defaults.set(data, forKey: "DeepCodeBridge.registry.github.v1")
        }
    }

    // MARK: - Classification

    private static func date(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: raw) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    private static func categories(for server: RegistryServer, packages: [MCPRegistryPackage]) -> [String] {
        let haystack = [server.name, server.title ?? "", server.description ?? ""].joined(separator: " ").lowercased()
        var result: [String] = []
        func add(_ name: String, if keywords: [String]) {
            if keywords.contains(where: { haystack.contains($0) }) { result.append(name) }
        }
        add("Game Dev", if: ["unity", "unreal", "godot", "game engine", "game development", "blender", "3d asset"])
        add("Developer", if: ["github", "gitlab", "git ", "code", "debugger", "testing", "pull request", "repository"])
        add("Files & Data", if: ["filesystem", "file system", "files", "database", "postgres", "sqlite", "sql", "s3", "storage"])
        add("Web & Browser", if: ["browser", "playwright", "puppeteer", "chrome", "web ", "http", "crawl", "scrape"])
        add("Search", if: ["search", "exa", "brave", "tavily", "bing", "google search"])
        add("AI & Models", if: ["llm", "inference", "embedding", "vector", "rag", "model context", "ai "])
        add("Productivity", if: ["notion", "linear", "slack", "jira", "asana", "todo", "calendar", "email"])
        add("Cloud & Infra", if: ["kubernetes", "docker", "aws", "azure", "gcp", "cloud", "terraform", "deploy"])
        if result.isEmpty {
            result.append(packages.first?.registryType.lowercased() == "npm" ? "Developer" : "Tools")
        }
        return Array(result.prefix(2))
    }

    private static func capabilities(
        for server: RegistryServer,
        packages: [MCPRegistryPackage],
        remotes: [MCPRegistryRemote]
    ) -> [String] {
        var tags: [String] = []
        let haystack = [server.name, server.title ?? "", server.description ?? ""].joined(separator: " ").lowercased()
        if packages.contains(where: { !$0.environment.filter { $0.required }.isEmpty }) || remotes.contains(where: { !$0.headers.isEmpty }) {
            tags.append("Needs API Key")
        }
        let filesystem = haystack.contains("filesystem") || haystack.contains("file system") || haystack.contains("workspace")
        let shell = haystack.contains("shell") || haystack.contains("terminal") || haystack.contains("execute command")
        if filesystem { tags.append("Filesystem Access") }
        if shell { tags.append("Shell Execution") }
        if !filesystem, !shell, !haystack.contains("write"), !haystack.contains("delete") {
            tags.append("Read-Only")
        }
        if haystack.contains("database") || haystack.contains("sql") || haystack.contains("postgres") { tags.append("Database") }
        if haystack.contains("browser") || haystack.contains("playwright") || haystack.contains("chrome") { tags.append("Browser") }
        if haystack.contains("git") { tags.append("Git") }
        if haystack.contains("search") || haystack.contains("web") { tags.append("Web") }
        if haystack.contains("memory") || haystack.contains("vector") || haystack.contains("embedding") { tags.append("Memory") }
        if haystack.contains("unity") || haystack.contains("unreal") || haystack.contains("godot") { tags.append("Game engine") }
        if packages.contains(where: { $0.registryType.lowercased() == "npm" }) { tags.append("Node") }
        if packages.contains(where: { $0.registryType.lowercased() == "pypi" }) { tags.append("Python") }
        return Array(tags.prefix(4))
    }

    private static func githubRepo(from url: String?) -> String? {
        MCPTrustScorer.githubRepo(from: url)
    }
}

public typealias MCPRegistryClient = MCPRegistryService

public enum RegistryError: Error, LocalizedError, Sendable {
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .http(let code):
            "The Official MCP Registry returned HTTP \(code). Check the connection and retry."
        }
    }
}

// MARK: - Observable store

@MainActor
@Observable
public final class MCPRegistryStore {
    public private(set) var entries: [MCPRegistryEntry] = []
    public private(set) var isSearching = false
    public private(set) var isLoadingMore = false
    public private(set) var hasLoaded = false
    public private(set) var hasMore = false
    public private(set) var total = 0
    public var query = ""
    public var category = "All"
    public var error: String?
    public private(set) var lastQuery = ""

    private let client: MCPRegistryService
    private var nextCursor: String?
    private var generation = 0

    public init(client: MCPRegistryService = MCPRegistryService()) {
        self.client = client
    }

    public var categories: [String] {
        let preferred = ["All", "Developer", "Files & Data", "Web & Browser", "Game Dev", "Search", "AI & Models", "Productivity", "Cloud & Infra", "Tools"]
        let present = Set(entries.flatMap { $0.categories })
        return preferred.filter { $0 == "All" || present.contains($0) }
    }

    public var filtered: [MCPRegistryEntry] {
        guard category != "All" else { return entries }
        return entries.filter { $0.categories.contains(category) }
    }

    public func refresh() async {
        query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        lastQuery = query
        generation += 1
        let token = generation
        isSearching = true
        error = nil
        nextCursor = nil
        hasMore = false
        do {
            let page = try await client.fetch(query: query, cursor: nil)
            guard token == generation else { return }
            entries = page.entries
            nextCursor = page.nextCursor
            hasMore = page.nextCursor?.isEmpty == false
            total = page.total
            hasLoaded = true
            isSearching = false
            await enrich(page.entries)
        } catch {
            guard token == generation else { return }
            self.error = error.localizedDescription
            isSearching = false
            hasLoaded = true
        }
    }

    public func loadMore() async {
        guard !isLoadingMore, !isSearching, hasMore, let cursor = nextCursor else { return }
        isLoadingMore = true
        let token = generation
        do {
            let page = try await client.fetch(query: lastQuery, cursor: cursor)
            guard token == generation else { return }
            let existing = Set(entries.map { $0.registryName })
            let newEntries = page.entries.filter { !existing.contains($0.registryName) }
            entries.append(contentsOf: newEntries)
            nextCursor = page.nextCursor
            hasMore = page.nextCursor?.isEmpty == false
            total = page.total
            isLoadingMore = false
            await enrich(newEntries)
        } catch {
            guard token == generation else { return }
            self.error = error.localizedDescription
            isLoadingMore = false
        }
    }

    public func setCategory(_ value: String) {
        category = value
    }

    private func enrich(_ newEntries: [MCPRegistryEntry]) async {
        let client = self.client
        await withTaskGroup(of: (String, MCPGitHubTrust?, MCPTrustBadge, Int).self) { group in
            var iterator = newEntries.makeIterator()
            for _ in 0..<min(6, newEntries.count) {
                if let entry = iterator.next() { addGitHubTask(entry, client: client, group: &group) }
            }
            while let enriched = await group.next() {
                if let index = entries.firstIndex(where: { $0.registryName == enriched.0 }) {
                    entries[index].github = enriched.1
                    entries[index].trust = enriched.2
                    entries[index].trustScore = enriched.3
                }
                if let entry = iterator.next() { addGitHubTask(entry, client: client, group: &group) }
            }
        }
    }

    private func addGitHubTask(
        _ entry: MCPRegistryEntry,
        client: MCPRegistryService,
        group: inout TaskGroup<(String, MCPGitHubTrust?, MCPTrustBadge, Int)>
    ) {
        group.addTask {
            let github = await client.githubTrust(repositoryURL: entry.repositoryURL)
            let trust = await client.trust(entry: entry, github: github)
            return (entry.registryName, github, trust.0, trust.1)
        }
    }
}
