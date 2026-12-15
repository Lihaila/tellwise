import FreefallClient
import FreefallCore
import SwiftUI

/// Menu-bar popover: ask, pick a mode, watch the steps. Width 360.
struct PopoverView: View {
    @ObservedObject var state: AppState
    var openSettings: () -> Void = {}
    var openHistory: () -> Void = {}
    @FocusState var askFocused: Bool
    @State var confirmingDrive = false

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
            if let note = state.brainNote, state.status != .connected {
                brainProblem(note).padding(.horizontal, 14).padding(.bottom, 10)
            }
            if let err = state.lastError {
                errorBanner(err).padding(.horizontal, 14).padding(.bottom, 10)
            }
            askField.padding(.horizontal, 14)
            mode.padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 12)
            if let t = state.current {
                Divider().overlay(P.hairline)
                now(t).padding(14)
            }
            Divider().overlay(P.hairline)
            recent.padding(14)
            Divider().overlay(P.hairline)
            footer.padding(.horizontal, 14).padding(.vertical, 9)
        }
        .frame(width: 360)
        .background(P.surface.opacity(Theme.Accessibility.reduceTransparency ? 1 : 0))
    }

    var statusText: (String, Color) {
        switch state.status {
        case .off: return (L("Not connected"), P.ink3)
        case .connecting: return (L("Connecting"), P.hold)
        case .unreachable: return (L("Not reachable"), P.cutaway)
        case .connected:
            let s = state.label
            return s == .idle ? (L("Ready"), P.landed) : (s.word, s.dot)
        }
    }

    /// Why the brain is not there, in plain words, with a retry.
    func brainProblem(_ note: String) -> some View {
        let failed: Bool = { if case .unreachable = state.status { return true }; return false }()
        return HStack(alignment: .top, spacing: 8) {
            if failed {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(P.cutaway)
            } else {
                ProgressView().controlSize(.mini)
            }
            Text(note).font(T.callout).foregroundStyle(P.ink2).fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            if failed { Button("Retry") { state.connect() }.buttonStyle(LinkButton()) }
        }
        .accessibilityElement(children: .combine)
    }

    func errorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(P.cutaway)
                    .padding(.top, 1)
                Text(message)
                    .font(T.callout)
                    .foregroundStyle(P.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                Button {
                    state.lastError = nil
                    state.lastErrorAction = nil
                } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(P.ink3)
                        .frame(width: 16, height: 16)
                }
                .buttonStyle(.plain)
            }
            if let action = state.lastErrorAction {
                Button(action.title) { state.runErrorAction(action) }
                    .buttonStyle(LinkButton(color: P.canopy))
                    .padding(.leading, 18)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.cutaway.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.cutaway.opacity(0.28), lineWidth: 0.5))
    }

    var header: some View {
        HStack(spacing: 8) {
            DropMark(size: 16)
            Text("Tellwise").font(T.headline).foregroundStyle(P.ink)
            Button {
                state.settingsPane = .models
                openSettings()
            } label: {
                Text(L(dynamic: state.provider))
                    .font(T.caption)
                    .foregroundStyle(state.missingKey != nil ? P.hold : P.ink2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(P.surfaceSunken))
            }
            .buttonStyle(.plain)
            .help(state.providerSpec)
            Spacer()
            HStack(spacing: 5) {
                Circle().fill(statusText.1).frame(width: 6, height: 6)
                Text(statusText.0).font(T.caption).foregroundStyle(P.ink2)
            }
            .accessibilityElement(children: .combine)
            Button(action: openSettings) {
                Image(systemName: "gearshape").font(.system(size: 13)).foregroundStyle(P.ink2).frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
        }
    }

    var askField: some View {
        HStack(spacing: 8) {
            Button { state.listening ? state.stopListening() : state.startListening() } label: {
                ZStack {
                    Circle().fill(state.listening ? P.canopy : Color.clear)
                    Circle().stroke(state.listening ? Color.clear : P.canopy, lineWidth: 1.2)
                    Image(systemName: "mic.fill").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(state.listening ? .white : P.canopy)
                }
                .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.listening ? "Stop listening" : "Talk")
            TextField("Ask Tellwise to do something", text: $state.draft)
                .textFieldStyle(.plain)
                .font(T.body)
                .foregroundStyle(P.ink)
                .focused($askFocused)
                .onSubmit { state.ask(state.draft) }
            if !state.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button { state.ask(state.draft) } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(P.canopy)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
            } else if !state.talkKey.isDisabled {
                Keycap(text: state.talkKeyLabel)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.surfaceSunken))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(askFocused ? P.canopy.opacity(0.6) : P.hairline, lineWidth: askFocused ? 1.5 : 0.5))
    }

    /// Continuous voice (Live): hands-free always-on voice + screen session.
    var liveToggle: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { state.setLive(!state.live) } label: {
                    ZStack {
                        Circle().fill(state.live ? P.canopy : P.surfaceSunken)
                        Image(systemName: state.live ? "waveform" : "waveform")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(state.live ? .white : (state.liveError != nil ? P.cutaway : P.canopy))
                    }
                    .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Continuous voice")
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("Continuous voice").font(T.label).foregroundStyle(P.ink)
                        Text("Live")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(state.live ? .white : P.ink2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(state.live ? P.canopy : P.surfaceSunken))
                    }
                    Text(state.live ? (state.liveDetail ?? L("Listening and watching")) : L("Talk continuously without holding keys"))
                        .font(T.caption).foregroundStyle(P.ink2)
                        // Wraps rather than truncating (longer in German, French...).
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Toggle("", isOn: Binding(get: { state.live }, set: { state.setLive($0) }))
                    // The app's own switch: the system one draws grey in a panel
                    // that never becomes key, so "on" looked off.
                    .toggleStyle(CanopySwitch()).labelsHidden()
                    .accessibilityLabel("Continuous voice")
            }
            if let err = state.liveError, !state.live {
                HStack(spacing: 6) {
                    Text(err)
                        .font(T.caption)
                        .foregroundStyle(P.cutaway)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button { state.liveError = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(P.ink3)
                    }.buttonStyle(.plain)
                }
                .padding(.leading, 34)
            }
        }
    }

    var mode: some View {
        VStack(alignment: .leading, spacing: 7) {
            liveToggle.padding(.bottom, 3)
            ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent) {
                confirmingDrive = true
            }
            if confirmingDrive && !state.driveConsent {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Drive uses your real mouse and keyboard. Press Esc twice to stop.")
                        .font(T.caption).foregroundStyle(P.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Enable Drive") {
                            state.driveConsent = true
                            state.mode = .drive
                            confirmingDrive = false
                        }.buttonStyle(PrimaryButton())
                        Button("Cancel") { confirmingDrive = false }
                            .buttonStyle(SecondaryButton())
                    }
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(P.hold.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).stroke(P.hold.opacity(0.3), lineWidth: 0.5))
            } else {
                Text(BrainLaunch.provider(named: state.provider).scripted
                     ? L("The Demo model always runs as a dry run: it plans and clicks nothing.")
                     : state.mode.note).font(T.callout).foregroundStyle(P.ink2)
                    .animation(Theme.Motion.snappy, value: state.mode)
            }
        }
    }

    func now(_ t: TaskRecord) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(text: "Now")
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(t.title).font(T.headline).foregroundStyle(P.ink).lineLimit(1)
                        Spacer()
                        Text(elapsed(t.duration)).font(T.number).foregroundStyle(P.ink2)
                        Button { state.stop() } label: {
                            HStack(spacing: 4) {
                                RoundedRectangle(cornerRadius: 1.5).fill(P.cutaway).frame(width: 7, height: 7)
                                Text("Stop").font(T.label).foregroundStyle(P.ink)
                            }
                            .padding(.horizontal, 7).frame(height: 22)
                            .background(Capsule().fill(P.surface))
                            .overlay(Capsule().stroke(P.hairlineStrong, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Stop task")
                    }
                    .padding(.bottom, 8)
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(P.hairlineStrong).frame(width: 1).padding(.leading, 7.5).padding(.vertical, 8)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(t.steps) { s in
                                stepRow(s, time: ctx.date.timeIntervalSinceReferenceDate)
                                    .transition(.move(edge: .top).combined(with: .opacity))
                            }
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
                .animation(Theme.Motion.soft, value: t.steps)
            }
        }
    }

    func stepRow(_ s: Step, time: Double) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: s.status, time: time).background(Circle().fill(P.surfaceSunken))
            Text(s.text).font(s.status == .active || s.status == .waiting ? T.headline : T.body)
                .foregroundStyle(s.status == .todo ? P.ink3 : P.ink).lineLimit(1)
            Spacer()
            if s.status == .waiting {
                Text("in \(state.countdown) s").font(T.number).foregroundStyle(P.hold)
            } else if s.totalMs > 0 {
                Text(String(format: "%.1f s", s.totalMs / 1000)).font(T.number).foregroundStyle(P.ink3)
            }
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(s.status.rawValue), \(String(format: "%.1f", s.totalMs / 1000)) seconds")
    }

    var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(text: "Recent", trailing: AnyView(Button("See all", action: openHistory).buttonStyle(LinkButton())))
            if state.recent.isEmpty {
                Text("Nothing yet. Ask for something above.").font(T.callout).foregroundStyle(P.ink2).frame(height: 26)
            }
            ForEach(state.recent) { t in
                HStack(spacing: 8) {
                    StepGlyph(status: t.landed ? .done : .failed)
                    Text(t.title).font(T.body).foregroundStyle(P.ink).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(formatDuration(t.duration)).font(T.number).foregroundStyle(P.ink3)
                    Text(ago(t.started)).font(T.caption).foregroundStyle(P.ink3).frame(width: 34, alignment: .trailing)
                }
                .frame(height: 26)
                .accessibilityElement(children: .combine)
                .contextMenu {
                    Button(role: .destructive) { state.deleteTask(id: t.id) } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
    }

    var footer: some View {
        HStack(spacing: 14) {
            Button("History", action: openHistory).buttonStyle(LinkButton())
            Button("Settings", action: openSettings).buttonStyle(LinkButton())
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }.buttonStyle(LinkButton())
        }
    }

    func elapsed(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }

    func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 3600 { return "\(max(1, Int(s / 60))) m" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        let f = DateFormatter()
        f.dateFormat = "EEE"
        return f.string(from: d)
    }
}
