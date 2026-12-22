#if os(macOS)
import Foundation
import Network
import PocketHostFFI
import Testing
@testable import FocusDesk

/// Real failures from the real Rust host, worded by the app's own `HostErrors`.
@Suite("Lỗi thật qua FFI", .serialized)
struct HostErrorsLiveTests {
    final class Events: HostListener, @unchecked Sendable {
        private let lock = NSLock()
        private var kinds: [HostErrorKind] = []
        func onEvent(event: HostEvent) {
            guard case .error(let kind, let detail) = event else { return }
            print("  event .error(\(kind)) detail=\(detail)")
            lock.withLock { kinds.append(kind) }
        }
        func wait(for kind: HostErrorKind) async -> Bool {
            for _ in 0..<50 {
                if lock.withLock({ kinds.contains(kind) }) { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return false
        }
    }

    private func start(_ prepare: (URL) throws -> Void = { _ in }) async throws -> (PocketHost, Events) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "pd-err-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try prepare(dir)
        let events = Events()
        let host = try await startHost(settings: HostSettings(dir: dir.path, useKeychain: false, androidUsbPort: 0, icloudDir: dir.appending(path: "no-icloud/Pocketdesk").path, deviceName: "test"), listener: events)
        return (host, events)
    }

    /// Runs `body`, expects a `HostFfiError`, prints what the person would read, and returns the code.
    private func failure(_ label: String, _ body: () async throws -> Void) async -> HostFfiError? {
        do {
            try await body()
            print("✗ \(label): no error")
            return nil
        } catch let e as HostFfiError {
            print("✓ \(label): \(e) → “\(HostErrors.text(e))”")
            return e
        } catch {
            print("✗ \(label): \(error)")
            return nil
        }
    }

    @Test func commandsFailWithAckCodes() async throws {
        let (host, _) = try await start()
        try await host.localCommand(module: "focus", action: "addTask", argsJson: #"{"title":"a"}"#)
        let cmd = { (action: String, args: String) in { try await host.localCommand(module: "focus", action: action, argsJson: args) } }

        #expect(await failure("unknown command", cmd("nope", "{}")) == .ack(code: .unknown))
        #expect(await failure("stale rev", cmd("editTask", #"{"taskId":1,"title":"x","rev":99}"#)) == .ack(code: .conflict))
        #expect(await failure("missing args", cmd("editTask", "{}")) == .ack(code: .badArgs))
        if case .badInput = await failure("args not JSON", cmd("addTask", "not json")) {} else { Issue.record("expected badInput") }
        if case .badInput = await failure("bad fingerprint", { try await host.forgetDevice(fp: "zz") }) {} else { Issue.record("expected badInput") }
    }

    @Test func adoFailuresKeepTheirKind() async throws {
        let (host, _) = try await start()
        #expect(adoKind(await failure("ADO not configured", { _ = try await host.adoSync() })) == .notConfigured)

        for (status, kind) in [(401, AdoErrorKind.unauthorized), (404, .http)] {
            let server = try await StatusServer(status: status)
            try host.setAdoConfig(config: AdoConfig(host: "http://127.0.0.1:\(server.port)", org: "o", project: "p", team: "", hasPat: false), pat: "x")
            #expect(adoKind(await failure("ADO answers \(status)", { _ = try await host.adoSync() })) == kind)
            server.stop()
        }

        // Port 9 (discard) is closed on a Mac, so the connection is refused after the client's retries.
        try host.setAdoConfig(config: AdoConfig(host: "http://127.0.0.1:9", org: "o", project: "p", team: "", hasPat: false), pat: "")
        #expect(adoKind(await failure("ADO unreachable", { _ = try await host.adoSync() })) == .network)
    }

    @Test func jiraFailuresKeepTheirKind() async throws {
        let (host, _) = try await start()
        #expect(jiraKind(await failure("Jira not configured", { _ = try await host.jiraPreview() })) == .notConfigured)

        for (status, kind) in [(401, JiraErrorKind.unauthorized), (404, .http)] {
            let server = try await StatusServer(status: status)
            try host.setJiraConfig(
                config: JiraConfig(
                    site: "http://127.0.0.1:\(server.port)", email: "me@x.com", hasToken: false,
                    extraJql: "", keyField: "Custom.JiraID", areaPath: "KAI", sprintRoot: "KAI",
                    anchorSprint: 1, anchorDate: "2026-01-01", syncComments: false
                ),
                token: "x"
            )
            #expect(jiraKind(await failure("Jira answers \(status)", { _ = try await host.jiraPreview() })) == kind)
            server.stop()
        }

        // Port 9 (discard) is closed on a Mac, so the connection is refused after the client's retries.
        try host.setJiraConfig(
            config: JiraConfig(
                site: "http://127.0.0.1:9", email: "me@x.com", hasToken: false,
                extraJql: "", keyField: "Custom.JiraID", areaPath: "KAI", sprintRoot: "KAI",
                anchorSprint: 1, anchorDate: "2026-01-01", syncComments: false
            ),
            token: ""
        )
        #expect(jiraKind(await failure("Jira unreachable", { _ = try await host.jiraPreview() })) == .network)
    }

    @Test func hostEventsBecomeBanners() async throws {
        // A directory where the agent socket goes, and one where focus.json goes: bind and save both fail.
        let (host, events) = try await start { dir in
            for name in ["agent.sock", "focus.json"] {
                try FileManager.default.createDirectory(at: dir.appending(path: "\(name)/keep"), withIntermediateDirectories: true)
            }
        }
        try await host.localCommand(module: "focus", action: "addTask", argsJson: #"{"title":"a"}"#)
        for kind in [HostErrorKind.agentFailed, .saveFailed] {
            #expect(await events.wait(for: kind))
            print("✓ event \(kind) → banner “\(HostErrors.banner(kind) ?? "(không hiện)")”")
        }
    }

    private func adoKind(_ e: HostFfiError?) -> AdoErrorKind? {
        if case .ado(let kind, _) = e { kind } else { nil }
    }

    private func jiraKind(_ e: HostFfiError?) -> JiraErrorKind? {
        if case .jira(let kind, _) = e { kind } else { nil }
    }
}

/// Answers every HTTP request with one status, like a real ADO that rejects the call.
private final class StatusServer: @unchecked Sendable {
    let listener: NWListener
    let port: UInt16

    init(status: Int) async throws {
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { c in
            c.start(queue: .global())
            c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { _, _, _, _ in
                let body = "{}"
                let reply = "HTTP/1.1 \(status) X\r\nContent-Type: application/json\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                c.send(content: Data(reply.utf8), completion: .contentProcessed { _ in c.cancel() })
            }
        }
        let ready = AsyncStream<UInt16> { cont in
            listener.stateUpdateHandler = { state in
                if case .ready = state { cont.yield(listener.port?.rawValue ?? 0); cont.finish() }
            }
        }
        listener.start(queue: .global())
        var it = ready.makeAsyncIterator()
        port = await it.next() ?? 0
    }

    func stop() { listener.cancel() }
}
#endif
