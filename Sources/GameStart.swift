import AppKit
import SwiftUI

/// Starts Hearthstone the way Battle.net's own shortcuts do. The game can't sign in
/// by itself, so opening it directly leads nowhere.
enum GameStart {
    static let clientID = "net.battle.app"
    /// WTCG is Battle.net's name for Hearthstone.
    static let arguments = ["--exec=launch WTCG"]

    static var client: URL? {
        [URL(fileURLWithPath: "/Applications/Battle.net.app"), NSWorkspace.shared.urlForApplication(withBundleIdentifier: clientID)]
            .compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }
    private static var open: [NSRunningApplication] { NSRunningApplication.runningApplications(withBundleIdentifier: clientID) }
    static var isOpen: Bool { !open.isEmpty }
    /// Seconds since Battle.net was opened, 0 if it isn't open.
    static var age: Double {
        let open = open
        return open.isEmpty ? 0 : -(open.compactMap(\.launchDate).min() ?? .distantPast).timeIntervalSinceNow
    }
    /// The process itself. It is there up to a second before the system lists the app.
    static var isGameThere: Bool {
        var ids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0)))+64)
        let n = Int(proc_listallpids(&ids, Int32(ids.count*MemoryLayout<pid_t>.size)))
        var name = [CChar](repeating: 0, count: 64)
        return ids.prefix(max(0, n)).contains { proc_name($0, &name, UInt32(name.count)) > 0 && strcmp(name, "Hearthstone") == 0 }
    }

    /// A second instance hands its command to the one that is already open, and quits.
    static func send(to client: URL, quietly: Bool, done: @escaping (Error?) -> Void) {
        let options = NSWorkspace.OpenConfiguration()
        options.arguments = arguments
        options.createsNewApplicationInstance = true
        options.activates = !quietly
        NSWorkspace.shared.openApplication(at: client, configuration: options) { _, error in
            DispatchQueue.main.async { done(error) }
        }
    }
}

/// Asks Battle.net for the game until it is there. Battle.net drops every command that arrives
/// before it has signed in and found the game account. In four logged starts, that took 15 to
/// 28 seconds after it was opened, and the game followed 0.7 seconds after the next command.
final class GameCall {
    enum Failure { case notOpened(Error), noGame }
    /// Seconds since Battle.net was opened. Later, somebody probably has to sign in by hand.
    static let times = Array(stride(from: 10.0, to: 30, by: 2))+Array(stride(from: 30.0, through: 60, by: 5))

    private let send: (_ quietly: Bool, _ done: @escaping (Error?) -> Void) -> Void
    private let isOpen: () -> Bool, isGameThere: () -> Bool
    private let speed: Double // for checks
    private var isActive = false

    init(speed: Double = 1, isOpen: @escaping () -> Bool = { GameStart.isOpen }, isGameThere: @escaping () -> Bool = { GameStart.isGameThere },
         send: @escaping (Bool, @escaping (Error?) -> Void) -> Void) {
        self.speed = speed
        self.isOpen = isOpen
        self.isGameThere = isGameThere
        self.send = send
    }
    /// `age` is that of Battle.net. One that has been open for a while takes the first command.
    func start(age: Double, failed: @escaping (Failure) -> Void) {
        isActive = true
        let begin = Date()
        send(false) { [self] error in
            guard isActive else { return }
            if let error { stop(); failed(.notOpened(error)); return }
            let left = Self.times.map { $0-age }.filter { $0 > 1 }
            wait(left[...], since: begin, end: left.last.map { $0+10 } ?? 25, failed)
        }
    }
    /// As soon as the game is there.
    func stop() { isActive = false }

    private func wait(_ left: ArraySlice<Double>, since begin: Date, end: Double, _ failed: @escaping (Failure) -> Void) {
        let due = begin.addingTimeInterval((left.first ?? end)/speed)
        DispatchQueue.main.asyncAfter(deadline: .now()+max(0, due.timeIntervalSinceNow)) { [self] in
            guard isActive else { return }
            // A second command could disturb a game that is just starting.
            let there = isGameThere()
            guard !left.isEmpty else { stop(); if !there { failed(.noGame) }; return }
            // It is closed for a moment when it updates itself. Don't open it again for somebody who quit it.
            if !there, isOpen() { send(true) { _ in } }
            wait(left.dropFirst(), since: begin, end: end, failed)
        }
    }
}

/// Starts the game, or goes back to it.
struct GameButton: View {
    @ObservedObject var app: AppState
    var compact = false
    private var title: String { app.running ? "回到炉石" : app.starting ? "正在启动…" : "启动炉石" }
    var body: some View {
        Button { app.startGame() } label: {
            let icon = app.running ? "arrow.right.circle" : app.starting ? "hourglass" : "play.fill"
            if compact { Image(systemName: icon) } else { Label(title, systemImage: icon) }
        }.buttonStyle(ToolButton(strong: !app.running)).fixedSize().disabled(app.starting)
            .help(app.running ? "切换到正在运行的炉石传说" : "通过战网启动炉石传说").accessibilityLabel(title)
    }
}
