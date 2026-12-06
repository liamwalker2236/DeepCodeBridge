import Foundation

/// Generates project-local agent context from the detected engine, version, and
/// on-disk project shape. Existing CLAUDE.md or AGENTS.md files are never
/// overwritten: this only fills the missing half of the pair.
public enum ProjectContextGenerator {
    public static func ensure(projectRoot: URL, session: EngineSession) throws -> [URL] {
        let content = markdown(projectRoot: projectRoot, session: session)
        var created: [URL] = []
        for name in ["CLAUDE.md", "AGENTS.md"] {
            let url = projectRoot.appendingPathComponent(name)
            guard !FileManager.default.fileExists(atPath: url.path) else { continue }
            try ConfigFile.writeText(content, to: url)
            created.append(url)
        }
        return created
    }

    public static func markdown(projectRoot: URL, session: EngineSession) -> String {
        let fileManager = FileManager.default
        let version = session.rawVersion.isEmpty ? session.engine.displayName : session.rawVersion
        let detection = detectStack(projectRoot: projectRoot, session: session)
        let scripts = scriptDirectories(projectRoot: projectRoot, engine: session.engine, fileManager: fileManager)
        let scriptsLine = scripts.isEmpty
            ? "- No conventional script directory was detected; follow the existing project layout."
            : scripts.map { "- \($0)" }.joined(separator: "\n")

        return """
        # \(session.projectName)

        \(session.engine.displayName) project · \(version)
        Project root: "." (the directory containing this file)

        DeepCodeBridge configured the \(session.engine.displayName) MCP bridge for this workspace. Use it to inspect live editor state instead of guessing.

        ## Architecture and source map

        - Engine: \(session.engine.displayName)
        - Detected stack: \(detection.joined(separator: ", "))
        - Project file: \(projectFileDescription(projectRoot: projectRoot, engine: session.engine))

        Source and configuration locations:
        \(scriptsLine)

        ## Agent workflow

        - Read the relevant project files before editing. Prefer existing patterns, names, and folder structure.
        - Use the connected \(session.engine.displayName) MCP tools for scene hierarchy, assets, console output, and editor state. Never invent scene or asset contents.
        - After changing a scene, node, actor, blueprint, or asset, verify the change through MCP and check the editor console for errors.
        - Keep MCP payloads scoped to the objects needed for the current task. Do not dump the entire hierarchy when a narrow query will do.
        - Prefer small reversible edits. Re-read the affected object after each change before making the next one.
        - Do not hand-edit generated or imported engine folders; change source assets instead.

        ## Verification

        \(engineVerification(session.engine, projectRoot: projectRoot))

        - After script or configuration changes, re-check the editor console or output log for compile and runtime errors.
        - Report the exact verification performed. If the editor cannot be reached, say so rather than claiming success.

        ## Guardrails

        - Keep generated engine caches, intermediate directories, and build products out of commits.
        - Never embed credentials, local absolute paths, or machine identifiers in project files.
        - Preserve existing CLAUDE.md or AGENTS.md custom instructions when extending this context.
        """
    }

    private static func detectStack(projectRoot: URL, session: EngineSession) -> [String] {
        let fm = FileManager.default
        var values = [session.engine.displayName]
        switch session.engine {
        case .unity:
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("Assets").path) { values.append("C# assets") }
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("Packages/manifest.json").path) { values.append("UPM packages") }
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("Assets/Tests").path)
                || fm.fileExists(atPath: projectRoot.appendingPathComponent("Assets/Editor").path) {
                values.append("editor tooling")
            }
        case .unreal:
            values.append("C++ / Blueprint")
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("Source").path) { values.append("C++ modules") }
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("Config").path) { values.append("config ini") }
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("Plugins").path) { values.append("plugins") }
        case .godot:
            values.append("GDScript / scene tree")
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("addons").path) { values.append("addons") }
            if fm.fileExists(atPath: projectRoot.appendingPathComponent("tests").path)
                || fm.fileExists(atPath: projectRoot.appendingPathComponent("addons/gut").path) {
                values.append("test suite")
            }
        }
        return values
    }

    private static func scriptDirectories(projectRoot: URL, engine: EngineType, fileManager: FileManager) -> [String] {
        let candidates: [String]
        switch engine {
        case .unity: candidates = ["Assets/Scripts", "Assets", "Packages"]
        case .unreal: candidates = ["Source", "Config", "Plugins"]
        case .godot: candidates = ["scripts", "scenes", "addons", "tests"]
        }
        return candidates.filter {
            fileManager.fileExists(atPath: projectRoot.appendingPathComponent($0).path)
        }.map { "\"\($0)/\"" }
    }

    private static func projectFileDescription(projectRoot: URL, engine: EngineType) -> String {
        switch engine {
        case .unity: "ProjectSettings/ProjectVersion.txt, Packages/manifest.json"
        case .unreal: "\(projectRoot.lastPathComponent).uproject"
        case .godot: "project.godot"
        }
    }

    private static func engineVerification(_ engine: EngineType, projectRoot: URL) -> String {
        switch engine {
        case .unity:
            return """
            - Open the project in the matching Unity version and wait for script compilation to finish.
            - Confirm no Console errors, then verify the changed object or scene through MCP.
            """
        case .unreal:
            return """
            - Build the relevant target from the editor or with the project's normal Unreal build command.
            - Check the Output Log for compile errors, then verify actors or blueprints through MCP.
            """
        case .godot:
            let hasGut = FileManager.default.fileExists(atPath: projectRoot.appendingPathComponent("addons/gut").path)
            let testLine = hasGut
                ? "- Run the GUT suite headlessly when tests exist: godot --headless -s addons/gut/gut_cmdln.gd."
                : "- Open the project headlessly with godot --headless --path . --quit to catch parse errors when appropriate."
            return """
            \(testLine)
            - Reopen the changed scene through MCP and confirm it loads without errors.
            """
        }
    }
}
