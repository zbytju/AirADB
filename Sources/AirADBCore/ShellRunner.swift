import Foundation

public struct CommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let timedOut: Bool

    public var combined: String {
        [stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    public init(exitCode: Int32, stdout: String, stderr: String, timedOut: Bool = false) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.timedOut = timedOut
    }
}

public enum ShellRunner {
    public static func run(
        executable: String,
        arguments: [String] = [],
        timeout: TimeInterval = 8.0,
        environment: [String: String]? = nil
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        let extraPaths = [
            "\(NSHomeDirectory())/Library/Android/sdk/platform-tools",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/sbin",
            "/sbin",
            "/usr/bin",
            "/bin"
        ]
        let existingPath = env["PATH"] ?? ""
        env["PATH"] = (extraPaths + [existingPath]).filter { !$0.isEmpty }.joined(separator: ":")
        if let environment {
            for (k, v) in environment {
                env[k] = v
            }
        }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        final class Box: @unchecked Sendable {
            var outData = Data()
            var errData = Data()
        }
        let box = Box()
        let readGroup = DispatchGroup()

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            box.outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            box.errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        let finishSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            finishSem.signal()
        }

        do {
            try process.run()
        } catch {
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            return CommandResult(exitCode: -1, stdout: "", stderr: error.localizedDescription, timedOut: false)
        }

        let waitResult = finishSem.wait(timeout: .now() + timeout)
        var didTimeout = false
        if waitResult == .timedOut {
            didTimeout = true
            if process.isRunning {
                process.terminate()
                _ = finishSem.wait(timeout: .now() + 0.5)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
        }

        _ = readGroup.wait(timeout: .now() + 1.0)
        let stdout = String(data: box.outData, encoding: .utf8) ?? ""
        let stderr = String(data: box.errData, encoding: .utf8) ?? ""
        let code: Int32 = didTimeout ? 124 : process.terminationStatus
        return CommandResult(exitCode: code, stdout: stdout, stderr: stderr, timedOut: didTimeout)
    }

    public static func locateAdb() -> String? {
        let fm = FileManager.default
        let candidates = [
            "\(NSHomeDirectory())/Library/Android/sdk/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "/usr/bin/adb"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        let res = run(executable: "/usr/bin/which", arguments: ["adb"], timeout: 3.0)
        let found = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if res.exitCode == 0 && !found.isEmpty && fm.isExecutableFile(atPath: found) {
            return found
        }
        return nil
    }

    public static func isTcpPortOpen(host: String, port: Int, timeoutSeconds: Int = 1) -> Bool {
        let res = run(
            executable: "/usr/bin/nc",
            arguments: ["-z", "-G", String(max(1, timeoutSeconds)), host, String(port)],
            timeout: Double(max(2, timeoutSeconds + 1))
        )
        return res.exitCode == 0 && !res.timedOut
    }
}
