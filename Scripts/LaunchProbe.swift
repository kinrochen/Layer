import AppKit
import Foundation

/// Observe only our own signed, temporary copy. No system input or screen capture.
@main
struct LaunchProbe {
    enum Failure: Error {
        case unexpectedApplication
        case failedToLaunch
        case didNotTerminate
    }

    @MainActor
    static func main() {
        do {
            try checkLaunch()
        } catch {
            FileHandle.standardError.write(Data("Launch check failed \(error)\n".utf8))
            exit(1)
        }
    }

    @MainActor
    static func checkLaunch() throws {
        guard CommandLine.arguments.count == 2 else { throw Failure.unexpectedApplication }
        let path = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true).resolvingSymlinksInPath()
        guard path.lastPathComponent == "Layer.app",
            path.deletingLastPathComponent().lastPathComponent.hasPrefix("Launch."),
            let bundle = Bundle(url: path), let identifier = bundle.bundleIdentifier,
            identifier.hasPrefix("cn.chenstudio.Layer.launchcheck."), let exe = bundle.executableURL
        else { throw Failure.unexpectedApplication }
        for attempt in 1...2 {
            let child = Process()
            child.executableURL = exe
            let start = ProcessInfo.processInfo.systemUptime
            try child.run()
            defer { if child.isRunning { child.terminate() } }
            var registered: NSRunningApplication?
            while child.isRunning && ProcessInfo.processInfo.systemUptime - start < 30 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
                guard let app = NSRunningApplication(processIdentifier: child.processIdentifier),
                    app.isFinishedLaunching
                else { continue }
                guard app.bundleIdentifier == identifier, app.bundleURL?.resolvingSymlinksInPath().path == path.path else {
                    throw Failure.unexpectedApplication
                }
                registered = app
                break
            }
            guard let registered else { throw Failure.failedToLaunch }
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 1.25))
            guard child.isRunning, !registered.isTerminated, registered.activationPolicy == .accessory else {
                throw Failure.failedToLaunch
            }
            guard registered.terminate() else { throw Failure.didNotTerminate }
            let stop = ProcessInfo.processInfo.systemUptime
            while child.isRunning && ProcessInfo.processInfo.systemUptime - stop < 8 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            }
            guard !child.isRunning, child.terminationReason == .exit, child.terminationStatus == 0 else {
                throw Failure.didNotTerminate
            }
            print("LAUNCH attempt=\(attempt) registered=\(Int(elapsed.rounded()))ms policy=accessory exit=0")
        }
    }
}
