import Foundation
import Observation
import OpenIslandCore

/// Draws nothing and collects nothing: it reads the file the agent-desk
/// producer writes, re-reads it when the file changes, and asks the producer
/// to refresh it every 10 minutes.
@MainActor
@Observable
final class DeskStore {
    static let refreshInterval: TimeInterval = 600
    static let staleAfter: TimeInterval = 30 * 60

    private(set) var result: DeskLoadResult = .missing
    private(set) var isRefreshing = false
    private(set) var lastProducerError: String?

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let producerScript: URL
    @ObservationIgnored private var directoryWatcher: DispatchSourceFileSystemObject?
    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored private var isRunning = false

    init(
        fileURL: URL = DeskFileLoader.defaultURL,
        producerScript: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("dev/stackadapt/agent-desk/desk.py")
    ) {
        self.fileURL = fileURL
        self.producerScript = producerScript
    }

    var desk: DeskFile? {
        if case let .loaded(desk) = result { return desk }
        return nil
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        reload()
        watchDirectory()
        runProducer()
        let timer = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runProducer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    func stop() {
        isRunning = false
        refreshTimer?.invalidate()
        refreshTimer = nil
        directoryWatcher?.cancel()
        directoryWatcher = nil
    }

    func reload() {
        let url = fileURL
        Task.detached(priority: .utility) {
            let loaded = DeskFileLoader.load(from: url)
            await MainActor.run { [weak self] in
                guard let self, self.result != loaded else { return }
                self.result = loaded
                self.onChange?()
            }
        }
    }

    /// The producer replaces `desk.json` by renaming a temp file into the
    /// folder, so the folder is watched, not the file.
    private func watchDirectory() {
        directoryWatcher?.cancel()
        directoryWatcher = nil
        let directory = fileURL.deletingLastPathComponent()
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        directoryWatcher = source
    }

    func runProducer() {
        guard !isRefreshing else { return }
        guard FileManager.default.fileExists(atPath: producerScript.path) else {
            let error = "\(producerScript.path) not found"
            if lastProducerError != error {
                lastProducerError = error
                onChange?()
            }
            return
        }
        isRefreshing = true
        let script = producerScript.path
        let output = fileURL.path
        Task.detached(priority: .utility) {
            let error = Self.runProducerProcess(script: script, output: output)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isRefreshing = false
                if self.lastProducerError != error {
                    self.lastProducerError = error
                    self.onChange?()
                }
                if self.directoryWatcher == nil, self.isRunning { self.watchDirectory() }
                self.reload()
            }
        }
    }

    /// Returns nil on success, or a one-line reason. A GUI app starts with a
    /// bare PATH, so the user's usual tool folders are added for `python3`
    /// and the `gh` the producer calls.
    private nonisolated static func runProducerProcess(script: String, output: String) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        var environment = ProcessInfo.processInfo.environment
        let extraPath = [
            "\(home)/.local/share/mise/shims",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
        ]
        environment["PATH"] = (extraPath + [environment["PATH"] ?? ""]).joined(separator: ":")
        environment.removeValue(forKey: "DESK_OUT")

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", script, "--quiet", "--max-age", "540", "--out", output]
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        let stderr = Pipe()
        process.standardError = stderr
        do {
            try process.run()
        } catch {
            return "desk.py did not start: \(error.localizedDescription)"
        }
        let errorData = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return nil }
        let lastLine = String(decoding: errorData, as: UTF8.self)
            .split(separator: "\n").last.map(String.init) ?? ""
        return "desk.py exited \(process.terminationStatus)\(lastLine.isEmpty ? "" : ": \(lastLine)")"
    }
}
