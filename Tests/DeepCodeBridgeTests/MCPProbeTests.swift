import Foundation
import XCTest
@testable import DeepCodeBridge

final class MCPProbeTests: XCTestCase {
    func testStdioDryRunReportsExactToolInventory() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DeepCodeBridgeMCP-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let server = root.appendingPathComponent("fake-server.py")
        try Self.serverSource.write(to: server, atomically: true, encoding: .utf8)

        let definition = MCPServerDefinition(
            id: "test-fake",
            name: "Fake MCP",
            summary: "Test server",
            transport: .stdio,
            command: "/usr/bin/python3",
            args: [server.path],
            isCurated: false
        )
        let result = try await MCPDryRun.run(definition: definition, environment: [:])
        XCTAssertTrue(result.isSuccess)
        XCTAssertEqual(result.toolCount, 2)
        XCTAssertEqual(result.tools.map(\.name), ["alpha_tool", "beta_tool"])
        XCTAssertGreaterThan(result.estimatedTokens, 0)
        XCTAssertGreaterThan(result.encodedBytes, 0)
        XCTAssertEqual(result.transport, .stdio)
    }

    private static let serverSource = #"""
    #!/usr/bin/env python3
    import json
    import sys

    for line in sys.stdin:
        try:
            request = json.loads(line)
        except Exception:
            continue
        request_id = request.get("id")
        if request_id is None:
            continue
        method = request.get("method")
        if method == "initialize":
            result = {
                "protocolVersion": "2024-11-05",
                "capabilities": {"tools": {}},
                "serverInfo": {"name": "fake", "version": "1.0"}
            }
            response = {"jsonrpc": "2.0", "id": request_id, "result": result}
        elif method == "tools/list":
            tools = [
                {
                    "name": "alpha_tool",
                    "description": "Inspects a repository.",
                    "inputSchema": {
                        "type": "object",
                        "properties": {"path": {"type": "string"}},
                        "required": ["path"]
                    }
                },
                {
                    "name": "beta_tool",
                    "description": "Lists recent compiler errors.",
                    "inputSchema": {"type": "object", "properties": {}}
                }
            ]
            response = {"jsonrpc": "2.0", "id": request_id, "result": {"tools": tools}}
        else:
            response = {"jsonrpc": "2.0", "id": request_id, "result": {}}
        sys.stdout.write(json.dumps(response) + "\n")
        sys.stdout.flush()
    """#
}
