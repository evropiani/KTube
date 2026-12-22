import Foundation

/**
 * The pieces of a download that iOS fetches while KTube is in the background,
 * even once it has put the app to sleep. Each goes straight into the
 * download's folder, where PartFile picks it up.
 */
final class BackgroundPieces: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let identifier = "app.ktube.ios.downloads"

    /** Told of every piece that ended, whether it came or not: the download's run, and the leaving of KTube it was asked for at. */
    @MainActor var done: ((String, String) -> Void)?

    /** Asking for pieces and calling them off happens here, one after the other. */
    private let queue = DispatchQueue(label: "app.ktube.downloads")

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.httpMaximumConnectionsPerHost = 4
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        // YouTube's links last about six hours.
        config.timeoutIntervalForResource = 5 * 3600
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /** Opens the session, so what came while KTube was closed is handed over. */
    func start() { queue.async { _ = self.session } }

    struct Piece {
        var range: ClosedRange<Int64>
        var url: URL
        var userAgent: String
        /** The folder of the file it belongs to, in the download's own. */
        var folder: String
    }

    /** What a task is for, kept in its description: it outlives the app. */
    private struct Ticket {
        var run: String
        var folder: String
        var range: ClosedRange<Int64>
        var leave: String

        var text: String { [run, folder, PartFile.pieceName(range), leave].joined(separator: "\n") }

        init(run: String, folder: String, range: ClosedRange<Int64>, leave: String) {
            self.run = run
            self.folder = folder
            self.range = range
            self.leave = leave
        }

        init?(_ task: URLSessionTask) {
            let parts = (task.taskDescription ?? "").split(separator: "\n").map(String.init)
            guard parts.count == 4, let range = PartFile.range(ofPiece: parts[2]) else { return nil }
            self.init(run: parts[0], folder: parts[1], range: range, leave: parts[3])
        }
    }

    func fetch(_ wanted: [Piece], run: String, leave: String) {
        queue.async {
            for piece in wanted {
                var request = URLRequest(url: piece.url)
                request.setValue(piece.userAgent, forHTTPHeaderField: "User-Agent")
                request.setValue("bytes=\(piece.range.lowerBound)-\(piece.range.upperBound)", forHTTPHeaderField: "Range")
                let task = self.session.downloadTask(with: request)
                task.taskDescription = Ticket(run: run, folder: piece.folder, range: piece.range, leave: leave).text
                task.countOfBytesClientExpectsToReceive = piece.range.upperBound - piece.range.lowerBound + 1
                task.resume()
            }
        }
    }

    /** Calls off everything asked for until now. */
    func cancelAll() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                self.session.getAllTasks { tasks in
                    for task in tasks { task.cancel() }
                    done.resume()
                }
            }
        }
    }

    func cancel(run: String) {
        queue.async {
            self.session.getAllTasks { tasks in
                for task in tasks where Ticket(task)?.run == run { task.cancel() }
            }
        }
    }

    // ---------------------------------------------------------- from iOS --

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file is gone once this returns, so it's moved now, on this thread.
        guard let ticket = Ticket(downloadTask), let http = downloadTask.response as? HTTPURLResponse, http.statusCode == 206,
              PartFile.size(location) == ticket.range.upperBound - ticket.range.lowerBound + 1 else { return }
        let folder = DownloadManager.unfinished.appendingPathComponent(ticket.run, isDirectory: true).appendingPathComponent(ticket.folder, isDirectory: true)
        // Cancelled meanwhile: no folder, nothing to keep.
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        let target = folder.appendingPathComponent(PartFile.pieceName(ticket.range))
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: location, to: target)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let ticket = Ticket(task) else { return }
        Task { @MainActor in done?(ticket.run, ticket.leave) }
    }
}
