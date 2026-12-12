import Foundation

@main enum GlobalBypassTests {
    static func main() throws {
        let args = CommandLine.arguments
        if args.count == 3 {
            let writer = GlobalBypass(name: args[1]) {}
            precondition(args[2] == "toggle" ? writer.toggle() : writer.set(true))
            return
        }
        let name = "user.uid.\(getuid()).local.vsr.test.\(UUID().uuidString)"
        var first = 0, second = 0
        let a = GlobalBypass(name: name) { first += 1 }
        let b = GlobalBypass(name: name) { second += 1 }
        precondition(!a.enabled && !b.enabled)
        for value in [true, true, false] {
            let before = (first, second)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: args[0])
            process.arguments = [name, value == a.enabled ? "on" : "toggle"]
            try process.run()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            let deadline = Date().addingTimeInterval(2)
            while (first == before.0 || second == before.1) && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            precondition(first > before.0 && second > before.1)
            let late = GlobalBypass(name: name) {}
            precondition(a.enabled == value && b.enabled == value && late.enabled == value)
            for local in [true, false] {
                let mode = FramePlan.Mode(global: a.enabled, local: local)
                precondition(FramePlan(mode: mode).inputCount == (value || local ? 1 : 3))
                precondition(mode == (value ? .globalBypass : local ? .localBypass : .render))
            }
        }
        print("Passed cross-process commands, repeat refresh, live and late listeners, local restoration")
    }
}
