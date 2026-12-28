import AppKit

/// A sandboxed launcher cannot pass arguments. Only process IDs and a short-lived
/// nonce cross this boundary. The replacement never opens the library while the
/// old process still owns its writer lock.
@MainActor
final class LayerRelaunch {
    private struct Ticket: Codable {
        var id = UUID()
        var owner = getpid()
        var successor: pid_t?
        var expires = Date().addingTimeInterval(30)
        var ready = false
        var committed = false
    }

    private struct Failed: LocalizedError {
        var errorDescription: String? { "未能启动新的 Layer，当前应用已保留。请稍后再试。" }
    }

    private static var url: URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent((Bundle.main.bundleIdentifier ?? "Layer") + ".relaunch")
    }

    private static func read() -> Ticket? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListDecoder().decode(Ticket.self, from: data)
    }

    private static func save(_ ticket: Ticket) throws {
        try PropertyListEncoder().encode(ticket).write(to: url, options: .atomic)
    }

    private static func matches(_ app: NSRunningApplication) -> Bool {
        app.processIdentifier != getpid() && !app.isTerminated
            && NSRunningApplication(processIdentifier: app.processIdentifier) == app
            && app.bundleIdentifier == Bundle.main.bundleIdentifier
            && app.bundleURL?.resolvingSymlinksInPath().path == Bundle.main.bundleURL.resolvingSymlinksInPath().path
    }

    private let ticket = Ticket()
    private var successor: NSRunningApplication?
    private var launchError: Error?
    private init() {}

    static func request() async throws -> LayerRelaunch {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { throw Failed() }
        let request = LayerRelaunch()
        if let active = read(), active.owner == getpid(), active.expires > Date() { throw Failed() }
        try save(request.ticket)
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = true
        options.activates = false
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: options) { app, error in
            Task { @MainActor in
                request.successor = app
                request.launchError = error
            }
        }
        do {
            while let current = read(), current.id == request.ticket.id, current.expires > Date() {
                try Task.checkCancellation()
                if let error = request.launchError { throw error }
                if let app = request.successor {
                    guard matches(app) else { throw Failed() }
                    if current.successor == nil {
                        var assigned = current
                        assigned.successor = app.processIdentifier
                        try save(assigned)
                    } else if current.ready && current.successor == app.processIdentifier {
                        return request
                    }
                }
                try await Task.sleep(for: .milliseconds(75))
            }
            throw Failed()
        } catch {
            request.cancel()
            throw error
        }
    }

    func commit() throws {
        guard var current = Self.read(), current.id == ticket.id, current.ready, !current.committed,
            current.expires.timeIntervalSinceNow > 1, let successor, Self.matches(successor),
            current.successor == successor.processIdentifier
        else { throw Failed() }
        current.committed = true
        current.expires = Date().addingTimeInterval(60)
        try Self.save(current)
    }

    func cancel() {
        if Self.read()?.id == ticket.id { try? FileManager.default.removeItem(at: Self.url) }
    }

    /// Return promptly so Launch Services can finish launching the new process.
    static func waitIfNeeded(completion: @escaping (Bool) -> Void) -> Bool {
        guard let ticket = read(), ticket.expires > Date(), let owner = NSRunningApplication(processIdentifier: ticket.owner),
            matches(owner)
        else { return false }
        Task { @MainActor in
            while var current = read(), current.id == ticket.id, current.expires > Date() {
                if let pid = current.successor {
                    guard pid == getpid() else { break }
                    if !current.ready {
                        current.ready = true
                        do { try save(current) } catch { break }
                    }
                    if current.committed && NSRunningApplication(processIdentifier: current.owner) == nil {
                        try? FileManager.default.removeItem(at: url)
                        completion(true)
                        return
                    }
                }
                if !current.committed && !matches(owner) { break }
                try? await Task.sleep(for: .milliseconds(75))
            }
            completion(false)
        }
        return true
    }
}
