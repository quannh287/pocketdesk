#if os(macOS)
import AppKit
import CoreImage.CIFilterBuiltins
import Observation
import PocketHostFFI

/// Mac side of the phone link: owns the Rust `HostEngine` and turns its questions into native dialogs.
@MainActor @Observable
final class HostModel {
    enum Prompt {
        case pair(id: UInt64, device: String, fp: String)
        case approve(id: UInt64, device: String, module: String, action: String)
    }

    private(set) var devices: [DeviceRecord] = []
    private(set) var connected: Set<String> = []
    private(set) var invite: String?
    private(set) var inviteExpires: Date?
    private(set) var error: String?

    var isConnected: Bool { !connected.isEmpty }

    private var host: PocketHost?
    private var prompts: [Prompt] = []
    private var showing = false

    init() {
        Task { await start() }
    }

    private func start() async {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("PocketDesk")
        // One reader keeps events in order; a Task per event could apply Disconnected before Connected.
        let (events, sink) = AsyncStream.makeStream(of: HostEvent.self)
        Task { [weak self] in
            for await e in events { self?.handle(e) }
        }
        do {
            let host = try await startHost(
                settings: HostSettings(dir: dir.path, androidUsbPort: 47870),
                listener: Bridge { sink.yield($0) }
            )
            self.host = host
            devices = host.devices()
        } catch {
            self.error = "Không khởi động được: \(error.localizedDescription)"
        }
    }

    func newInvite() {
        guard let host else { return }
        invite = host.createInvite()
        inviteExpires = Date().addingTimeInterval(120)
    }

    func forget(_ device: DeviceRecord) {
        Task {
            try? await host?.forgetDevice(fp: device.fp)
            devices = host?.devices() ?? []
        }
    }

    private func handle(_ e: HostEvent) {
        switch e {
        case .paired:
            devices = host?.devices() ?? []
            invite = nil
        case .connected(let fp): connected.insert(fp)
        case .disconnected(let fp): connected.remove(fp)
        case .error(let m):
            // Retry chatter from the supervisor is not worth a banner.
            if ["Ghép không", "Không lưu", "Lời mời", "Bạn đã từ chối"].contains(where: m.hasPrefix) { error = m }
        case .pairRequested(let id, let device, let fp): enqueue(.pair(id: id, device: device, fp: fp))
        case .approvalRequested(let id, let device, let module, let action): enqueue(.approve(id: id, device: device, module: module, action: action))
        }
    }

    private func enqueue(_ p: Prompt) {
        prompts.append(p)
        guard !showing else { return }
        showing = true
        Task { await drain() }
    }

    private func drain() async {
        while !prompts.isEmpty {
            let p = prompts.removeFirst()
            let (id, answer) = ask(p)
            host?.resolve(id: id, answer: answer)
            // Let the engine publish the outcome before the next dialog.
            await Task.yield()
        }
        showing = false
    }

    private func ask(_ p: Prompt) -> (UInt64, Bool) {
        let alert = NSAlert()
        let id: UInt64
        switch p {
        case .pair(let pid, let device, let fp):
            id = pid
            alert.messageText = "Ghép “\(device)” với Mac này?"
            alert.informativeText = "Chỉ ghép nếu chính bạn vừa quét lời mời trên điện thoại.\nVân tay: \(Self.groups(fp))"
            alert.addButton(withTitle: "Ghép")
            alert.addButton(withTitle: "Từ chối")
        case .approve(let pid, let device, let module, let action):
            id = pid
            alert.messageText = "\(device) muốn \(Self.describe(module, action))"
            alert.informativeText = "Lệnh này cần bạn đồng ý trên Mac. Tự hết hạn sau 30 giây."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Cho phép")
            alert.addButton(withTitle: "Từ chối")
        }
        alert.icon = NSApp.applicationIconImage
        NSApp.activate()
        return (id, alert.runModal() == .alertFirstButtonReturn)
    }

    static func describe(_ module: String, _ action: String) -> String {
        switch (module, action) {
        case ("focus", "deleteTask"): "xoá một task"
        default: "chạy \(module).\(action)"
        }
    }

    /// First 8 bytes of the fingerprint in groups of 4 hex characters.
    static func groups(_ fp: String) -> String {
        let head = Array(fp.prefix(16))
        return stride(from: 0, to: head.count, by: 4).map { String(head[$0..<min($0 + 4, head.count)]) }.joined(separator: " ")
    }

    /// QR with the app icon in the middle; level H survives the ~30% the logo covers.
    static func qr(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "H"
        guard let out = f.outputImage?.transformed(by: .init(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: out)
        let img = NSImage(size: rep.size)
        img.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .none
        rep.draw(in: NSRect(origin: .zero, size: rep.size))
        if let url = Bundle.module.url(forResource: "AppIcon", withExtension: "png", subdirectory: "Resources"), let logo = NSImage(contentsOf: url) {
            let side = rep.size.width * 0.22
            let box = NSRect(x: (rep.size.width - side) / 2, y: (rep.size.height - side) / 2, width: side, height: side)
            NSColor.white.setFill()
            NSBezierPath(roundedRect: box.insetBy(dx: -side * 0.08, dy: -side * 0.08), xRadius: side * 0.22, yRadius: side * 0.22).fill()
            NSGraphicsContext.current?.imageInterpolation = .high
            logo.draw(in: box)
        }
        img.unlockFocus()
        return img
    }
}

private final class Bridge: HostListener, @unchecked Sendable {
    let send: @Sendable (HostEvent) -> Void
    init(_ send: @escaping @Sendable (HostEvent) -> Void) { self.send = send }
    func onEvent(event: HostEvent) { send(event) }
}
#endif
