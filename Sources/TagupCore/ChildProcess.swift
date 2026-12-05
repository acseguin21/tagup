import Foundation

/// Runs a helper program (`security`, `claude --version`) with a time limit.
enum ChildProcess {
    /// The exit status and standard output, or nil if the program couldn't start
    /// or ran longer than `timeout` (it's stopped then). `input` goes to stdin.
    static func run(_ path: String, _ args: [String], input: String? = nil,
                    timeout: TimeInterval) -> (status: Int32, output: String)? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let out = Pipe()
        let stdin = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = input == nil ? FileHandle.nullDevice : stdin
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        do { try p.run() } catch { return nil }
        if let input {
            stdin.fileHandleForWriting.write(Data(input.utf8))
            try? stdin.fileHandleForWriting.close()
        }
        // Read on another queue, so a full pipe can't stall the program.
        final class Box: @unchecked Sendable { var data = Data() }
        let box = Box()
        let read = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            box.data = out.fileHandleForReading.readDataToEndOfFile()
            read.signal()
        }
        if exited.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            return nil
        }
        _ = read.wait(timeout: .now() + 1)
        return (p.terminationStatus, String(decoding: box.data, as: UTF8.self))
    }
}
