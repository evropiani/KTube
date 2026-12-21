import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/**
 * A request that is sent again, over connections of its own, when the first
 * hasn't answered after a moment; whichever answers first is used and the
 * other is called off.
 *
 * Playback logs from December 2026 showed requests to YouTube hanging for
 * about 8 seconds before answering (the player's answer, the video files'
 * indexes), and some giving up after 24, while others to the same server came
 * back in a fraction of a second.
 */
public enum Hedged {
    public struct Answer: Sendable {
        public let data: Data
        public let response: URLResponse
        /** The answer came to the request sent again. */
        public let second: Bool
    }

    public static func data(for request: URLRequest, first: URLSession, second: URLSession, after delay: TimeInterval) async throws -> Answer {
        try await withThrowingTaskGroup(of: Answer.self) { group in
            group.addTask {
                let (data, response) = try await first.data(for: request)
                return Answer(data: data, response: response, second: false)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                let (data, response) = try await second.data(for: request)
                return Answer(data: data, response: response, second: true)
            }
            var failure: Error?
            while !group.isEmpty {
                do {
                    if let answer = try await group.next() {
                        group.cancelAll()
                        return answer
                    }
                } catch {
                    // One failed: the other may still answer.
                    if failure == nil || !(error is CancellationError) { failure = error }
                }
            }
            throw failure ?? URLError(.unknown)
        }
    }
}
