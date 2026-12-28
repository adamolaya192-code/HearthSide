import AppKit

/// Starts the game with a stand-in for Battle.net. Nothing is opened. Runs forty times faster than the clock.
@main
enum StartCheck {
    static let speed = 40.0

    /// Battle.net as its logs show it: commands before `ready` are lost, and the game takes `launch` to appear.
    final class Client {
        let began = Date(), ready: Double, launch: Double, openedBefore: Double
        var commands: [Double] = [], launched: Double?, launches = 0, closed: ClosedRange<Double>?
        var now: Double { Date().timeIntervalSince(began)*speed }
        init(ready: Double, launch: Double = 0.7, openedBefore: Double = 0) { (self.ready, self.launch, self.openedBefore) = (ready, launch, openedBefore) }
        var isOpen: Bool { closed?.contains(now) != true }
        var isGameThere: Bool { launched.map { now >= $0+launch } ?? false }
        func receive() {
            commands.append(now)
            if now+openedBefore >= ready { launches += 1; launched = launched ?? now }
        }
    }
    static func verify(_ ok: Bool, _ detail: String) {
        print(ok ? "OK" : "Failed:", detail)
        if !ok { exit(1) }
    }
    /// Runs until the game is there or the call gives up.
    static func run(_ client: Client, error: Error? = nil) -> (seconds: Double, failure: GameCall.Failure?) {
        var failure: GameCall.Failure?
        let call = GameCall(speed: speed, isOpen: { client.isOpen }, isGameThere: { client.isGameThere }) { quietly, done in
            verify(quietly == !client.commands.isEmpty, "only the first command brings Battle.net to the front")
            client.receive()
            DispatchQueue.main.async { done(error) }
        }
        call.start(age: client.openedBefore) { failure = $0 }
        while failure == nil && !client.isGameThere && client.now < 120 { RunLoop.main.run(until: .now.addingTimeInterval(0.002)) }
        let seconds = client.now, sent = client.commands.count
        // Whatever was planned must not reach a game that is running, even if nobody stops the call.
        RunLoop.main.run(until: .now.addingTimeInterval(12/speed))
        verify(client.commands.count == sent && client.launches <= 1, "\(sent) commands, none after the end")
        call.stop()
        return (seconds, failure)
    }
    static func main() {
        setbuf(stdout, nil)
        // The four starts in the logs of Battle.net. The third one took 27.4 seconds with 1.9.2.
        for ready in [15.1, 15.7, 15.8, 27.7] {
            let result = run(Client(ready: ready))
            verify(result.failure == nil && result.seconds < ready+0.7+2.4, String(format: "ready after %.1f, game after %.1f s", ready, result.seconds))
        }
        let quick = run(Client(ready: 4))
        verify(quick.failure == nil && quick.seconds < 11.5, "a quick Mac doesn't wait for the usual time")
        let open = Client(ready: 0, openedBefore: 600), there = run(open)
        verify(there.failure == nil && there.seconds < 1.5 && open.commands.count == 1, "one command is enough for an open Battle.net")
        let fresh = Client(ready: 15.5, openedBefore: 9), soon = run(fresh)
        verify(soon.failure == nil && soon.seconds < 15.5-9+0.7+2.4, "one that was opened a moment ago is asked again")
        let late = run(Client(ready: 48))
        verify(late.failure == nil && late.seconds < 48+0.7+5.4, "somebody signs in by hand")
        let slow = Client(ready: 15.8, launch: 1.8), slowly = run(slow)
        verify(slowly.failure == nil && slow.launches == 1, "a slow start isn't asked for twice")

        let never = Client(ready: 1000), end = run(never)
        if case .noGame? = end.failure { verify(end.seconds > 69 && end.seconds < 73, "gives up after \(Int(end.seconds)) s") } else { verify(false, "no reason given") }
        let quit = Client(ready: 1000)
        quit.closed = 13...1000
        _ = run(quit)
        verify(quit.commands.allSatisfy { $0 < 13 }, "Battle.net isn't opened again after somebody quit it")
        let update = Client(ready: 24)
        update.closed = 9...17
        verify(run(update).failure == nil && !update.commands.contains { (9...17).contains($0) }, "it can restart for its own update")
        if case .notOpened? = run(Client(ready: 1000), error: CocoaError(.fileNoSuchFile)).failure { verify(true, "an error is passed on") } else { verify(false, "error lost") }
        // The real look at the process list, without the game's help.
        verify(GameStart.isGameThere == !NSRunningApplication.runningApplications(withBundleIdentifier: Paths.gameID).isEmpty, "the game's process: \(GameStart.isGameThere)")
        print("OK start")
    }
}
