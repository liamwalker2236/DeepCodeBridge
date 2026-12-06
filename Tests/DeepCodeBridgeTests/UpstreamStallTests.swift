import Foundation
import XCTest
@testable import DeepCodeBridge

final class UpstreamStallTests: XCTestCase {
    func testFirstEventTimeoutFailsOverPromptly() async {
        let source = AsyncThrowingStream<Data, any Error> { continuation in
            let task = Task {
                try? await Task.sleep(for: .seconds(5))
                continuation.yield(Data("late".utf8))
                continuation.finish()
            }
            continuation.onTermination = { termination in
                if case .cancelled = termination { task.cancel() }
            }
        }

        let started = Date()
        do {
            _ = try await UpstreamClient.prefetchFirstEvent(source, timeoutSeconds: 0.15)
            XCTFail("An inactive upstream stream should time out.")
        } catch let failure as UpstreamTransportFailure {
            XCTAssertTrue(failure.message.contains("stalled"))
            XCTAssertTrue(failure.isStreamStall)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testFirstEventIsReplayedBeforeRemainder() async throws {
        let source = AsyncThrowingStream<Data, any Error> { continuation in
            continuation.yield(Data("first".utf8))
            continuation.yield(Data("second".utf8))
            continuation.finish()
        }

        let guarded = try await UpstreamClient.prefetchFirstEvent(source, timeoutSeconds: 1)
        var lines: [String] = []
        for try await line in guarded {
            lines.append(String(decoding: line, as: UTF8.self))
        }
        XCTAssertEqual(lines, ["first", "second"])
    }
}
