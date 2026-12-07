#if os(iOS)
import SwiftUI

struct PocketFocusView: View {
    @Environment(PocketModel.self) private var model
    @State private var shift = CGSize.zero

    var body: some View {
        Group {
            if model.focus.isFocusing { session } else { setup }
        }
        .background(model.focus.isFocusing ? Color.ink : Color.graphite)
        .opacity(model.link == .lost ? 0.5 : 1)
        .disabled(!model.canSend && model.link != .lost)
        .onChange(of: model.focus.isFocusing && model.focus.isRunning, initial: true) { _, keepAwake in
            UIApplication.shared.isIdleTimerDisabled = keepAwake
        }
    }

    // MARK: Before a session

    private var setup: some View {
        let groups = model.focusGroups
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Phiên tới").font(.app(11)).tracking(1.2).textCase(.uppercase).foregroundStyle(Color.fg2)
                Text("Focus").font(.app(28, .semibold)).foregroundStyle(Color.fg)
            }
            PocketModeTabs()
            Text(model.focus.isPomodoro ? "25 phút focus · 5 nghỉ ngắn · 15 nghỉ dài" : "Đếm lên, dừng khi bạn muốn")
                .font(.app(11.5)).foregroundStyle(Color.fg2)

            if groups.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checklist").font(.system(size: 34, weight: .light)).foregroundStyle(Color.fg3)
                    Text("Chưa chọn task nào").font(.app(14, .medium)).foregroundStyle(Color.fg2)
                    Text("Mở tab Todo và chọn task để đưa vào phiên focus.").font(.app(12)).foregroundStyle(Color.fg3)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(groups) { g in
                            VStack(alignment: .leading, spacing: 6) {
                                if let p = g.parent { Text(p.title).font(.app(11.5)).foregroundStyle(Color.fg2).lineLimit(1) }
                                ForEach(g.items) { t in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Text(verbatim: g.parent == nil ? "·" : (t.id == g.items.last?.id ? "└─" : "├─")).foregroundStyle(Color.fg3)
                                        Text(t.title).foregroundStyle(Color.fg).lineLimit(2)
                                        Spacer(minLength: 0)
                                        Text(verbatim: "#\(t.id)").foregroundStyle(Color.fg3)
                                    }
                                    .font(.app(13))
                                }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }

            Button { model.send("startFocus") } label: {
                HStack {
                    Text(groups.isEmpty ? "Chọn ít nhất 1 task" : "Bắt đầu focus").fontWeight(.semibold)
                    Spacer()
                    if !groups.isEmpty {
                        Text(verbatim: "\(model.focusTasks.count) task · \(model.focus.isPomodoro ? "25:00" : "00:00 ↑")")
                            .font(.app(12)).opacity(0.65)
                    }
                }
                .padding(.vertical, 6).padding(.horizontal, 4).frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true).tint(.white).foregroundStyle(.black)
            .controlSize(.extraLarge)
            .disabled(groups.isEmpty)
        }
        .padding(20)
    }

    // MARK: During a session (true black for OLED)

    private var session: some View {
        GeometryReader { geo in
            let u = min(geo.size.width, geo.size.height * 0.62) / 100
            VStack(spacing: 0) {
                VStack(spacing: 3 * u) {
                    Text(modeLabel).font(.app(max(10, 3.4 * u))).tracking(1.6).textCase(.uppercase).foregroundStyle(Color.fg)
                    Ring(u: u)
                    if model.focus.isPomodoro { PocketRoundDots(u: u) }
                    currentTask(u)
                    controls(u)
                }
                // Slow drift so the big static clock does not burn into the OLED.
                .offset(shift)
                .padding(.top, 4 * u)
                Divider().overlay(Color.white.opacity(0.07)).padding(.top, 4 * u)
                taskList(u)
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                withAnimation(.easeInOut(duration: 3)) { shift = CGSize(width: .random(in: -5...5), height: .random(in: -5...5)) }
            }
        }
    }

    private var modeLabel: String {
        switch (model.focus.isPomodoro, model.focus.phase) {
        case (false, _): "Timer · đếm lên"
        case (_, "shortBreak"): "Nghỉ ngắn"
        case (_, "longBreak"): "Nghỉ dài"
        default: "Pomodoro · vòng \(model.focus.round)/4"
        }
    }

    private func currentTask(_ u: CGFloat) -> some View {
        HStack(spacing: 2 * u) {
            if let t = model.current {
                Text(verbatim: "#\(t.id)").foregroundStyle(Color.fg3)
                Text(t.title).foregroundStyle(Color.fg2).lineLimit(1)
                Button { model.send("taskDone", ["taskId": t.id]) } label: {
                    Label("Xong", systemImage: "checkmark").font(.app(max(11, 3.2 * u), .semibold))
                        .padding(.horizontal, 2.4 * u).padding(.vertical, 1.1 * u)
                        .background(Color.sage, in: .capsule).foregroundStyle(Color.ink)
                }
                .buttonStyle(.plain)
            } else {
                Text("Hết task trong phiên này").foregroundStyle(Color.fg3)
            }
        }
        .font(.app(max(11, 3.6 * u)))
        .padding(.horizontal, 5 * u)
    }

    private func controls(_ u: CGFloat) -> some View {
        GlassGroup {
            HStack(spacing: 2 * u) {
                Button(model.focus.isRunning ? "Tạm dừng" : "Tiếp tục") { model.send(model.focus.isRunning ? "pause" : "resume") }
                Button("Dừng") { model.send("stopFocus") }
            }
            .font(.app(max(13, 3.4 * u), .medium))
            .glassButton()
            .controlSize(.large)
        }
    }

    private func taskList(_ u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2 * u) {
            let list = model.focusTasks
            Text(verbatim: "Đang focus · \(list.count(where: { !model.focus.done.contains($0.id) }))/\(list.count)")
                .font(.app(max(10, 3 * u))).tracking(1.4).textCase(.uppercase).foregroundStyle(Color.fg3)
            ScrollView {
                VStack(alignment: .leading, spacing: 1.2 * u) {
                    ForEach(model.focusGroups) { g in
                        if let p = g.parent {
                            Text(p.title).font(.app(max(10, 3 * u))).foregroundStyle(Color.fg2).lineLimit(1).padding(.top, 1.5 * u)
                        }
                        ForEach(g.items) { t in
                            let isCurrent = t.id == model.focus.currentId
                            let isDone = model.focus.done.contains(t.id)
                            Button { model.send("selectTask", ["taskId": t.id]) } label: {
                                HStack(spacing: 2 * u) {
                                    Check(value: isDone ? .on : .off, size: max(14, 3.4 * u))
                                    Text(t.title).strikethrough(isDone).lineLimit(2)
                                    Spacer(minLength: 0)
                                    Text(verbatim: "#\(t.id)").foregroundStyle(Color.fg3)
                                }
                                .font(.app(max(12, 4 * u), .medium))
                                .foregroundStyle(isCurrent ? Color.fg : isDone ? Color.fg3.opacity(0.6) : Color.fg2)
                                .padding(.vertical, 1.4 * u)
                                .padding(.leading, g.parent == nil ? 0 : 3 * u)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.horizontal, 6 * u).padding(.top, 3 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Clock with a progress ring; tap pauses or resumes. Reads the host clock estimate, not the phone's.
struct Ring: View {
    @Environment(PocketModel.self) private var model
    let u: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25)) { ctx in
            let f = model.focus
            let ms = f.isPomodoro ? model.remainingMs(at: ctx.date) : model.elapsedMs(at: ctx.date)
            let total = Double(f.totalMs)
            let progress = f.isPomodoro && total > 0 ? 1 - Double(ms) / total : Double(ms % 3_600_000) / 3_600_000
            let size = 62 * u
            ZStack {
                Circle().stroke(Color.fg3.opacity(0.35), lineWidth: max(2, 0.7 * u))
                Circle().trim(from: 0, to: max(0.001, min(1, progress)))
                    .stroke(Color.amber, style: StrokeStyle(lineWidth: max(2, 0.7 * u), lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(verbatim: PocketFormat.clock(ms, countingDown: f.isPomodoro))
                    .font(.app(15 * u, .ultraLight)).monospacedDigit()
                    .foregroundStyle(f.isRunning ? Color.fg.opacity(0.92) : Color.fg3)
            }
            .frame(width: size, height: size)
            .contentShape(.circle)
            .onTapGesture { model.send(f.isRunning ? "pause" : "resume") }
        }
    }
}

struct PocketRoundDots: View {
    @Environment(PocketModel.self) private var model
    let u: CGFloat

    var body: some View {
        let size = max(10, 3 * u)
        HStack(spacing: 2.4 * u) {
            ForEach(1...4, id: \.self) { i in
                let finished = i < model.focus.round
                let current = i == model.focus.round
                ZStack {
                    Circle().strokeBorder(Color.fg3, lineWidth: max(1, 0.35 * u))
                    Circle().fill(Color.fg).scaleEffect(finished ? 1 : 0.001)
                    if current { Circle().fill(Color.amber).frame(width: size * 0.34, height: size * 0.34) }
                }
                .frame(width: size, height: size)
                .scaleEffect(current ? 1.25 : 1)
            }
        }
    }
}

struct PocketModeTabs: View {
    @Environment(PocketModel.self) private var model
    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach([("pomodoro", "Pomodoro", "timer"), ("timer", "Timer", "stopwatch")], id: \.0) { id, title, icon in
                let on = model.focus.mode == id
                Button {
                    withAnimation(.bouncy(duration: 0.4, extraBounce: 0.1)) { model.send("selectMode", ["mode": id]) }
                } label: {
                    Label(title, systemImage: icon)
                        .font(.app(13, .semibold)).foregroundStyle(on ? Color.ink : Color.fg2)
                        .padding(.vertical, 9).frame(maxWidth: .infinity)
                        .background { if on { Capsule().fill(Color.amber).matchedGeometryEffect(id: "thumb", in: thumb) } }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .glassCapsule()
    }
}
#endif
