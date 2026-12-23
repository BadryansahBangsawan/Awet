import Darwin
import Foundation

struct MacWatch: WatchSource {
    func stamp(_ folder: URL) async -> Date? {
        await Task.detached(priority: .utility) {
            var facts = stat()
            guard stat(folder.path, &facts) == 0, facts.st_mode & S_IFMT == S_IFDIR else { return nil }
            return Date(timeIntervalSince1970: Double(facts.st_mtimespec.tv_sec) + Double(facts.st_mtimespec.tv_nsec) / 1e9)
        }.value
    }

    /// Also tells when the folder itself is removed or renamed.
    func watch(_ folder: URL, _ changed: @escaping @Sendable () -> Void) -> AnyObject {
        FolderToken(folder, events: [.write, .delete, .rename], changed)
    }

    func processes(named name: String) async -> [Int32] {
        await Task.detached(priority: .utility) { Self.find(name) }.value
    }

    static func find(_ name: String) -> [Int32] {
        var wanted = name.lowercased()
        if wanted.hasSuffix(".app") { wanted.removeLast(4) }
        var ids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<Int32>.size))
        guard count > 0 else { return [] }
        if let id = Int32(wanted) { return ids.prefix(Int(count)).contains(id) ? [id] : [] }
        return ids.prefix(Int(count)).filter { id in
            var path = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            // The path has the whole name; the short one is cut at 32 letters.
            if proc_pidpath(id, &path, UInt32(path.count)) > 0 {
                return (String(cString: path) as NSString).lastPathComponent.lowercased() == wanted
            }
            return proc_name(id, &path, UInt32(path.count)) > 0 && String(cString: path).lowercased() == wanted
        }
    }

    func watch(_ processes: [Int32], _ ended: @escaping @Sendable () -> Void) -> AnyObject { ProcessToken(processes, ended) }

    func ask(_ page: URL) async -> WebAnswer {
        var request = URLRequest(url: page, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 10)
        request.setValue("Awet", forHTTPHeaderField: "User-Agent")
        do {
            // The answer is enough; the page itself is not fetched.
            let (bytes, response) = try await Self.session.bytes(for: request, delegate: StayHere())
            bytes.task.cancel()
            guard let code = (response as? HTTPURLResponse)?.statusCode else { return .down }
            // "Not allowed" is still an answer of a server that works.
            return code < 500 && code != 404 && code != 410 ? .up : .down
        } catch let error as URLError where [.notConnectedToInternet, .dataNotAllowed, .cancelled].contains(error.code) {
            return .offline
        } catch { return .down }
    }

    private static let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpCookieStorage = nil
        settings.urlCache = nil
        settings.waitsForConnectivity = false
        return URLSession(configuration: settings)
    }()

    /// Only the address the user typed is visited, never where it points to.
    private final class StayHere: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
        ) async -> URLRequest? { nil }
    }
}

/// The end of processes, as events, for as long as it lives.
private final class ProcessToken {
    private let sources: [any DispatchSourceProcess]

    init(_ ids: [Int32], _ ended: @escaping @Sendable () -> Void) {
        sources = ids.map { id in
            let source = DispatchSource.makeProcessSource(identifier: id, eventMask: .exit, queue: .global(qos: .utility))
            source.setEventHandler(handler: ended)
            source.resume()
            return source
        }
    }
    deinit { sources.forEach { $0.cancel() } }
}
