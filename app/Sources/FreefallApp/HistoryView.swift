import FreefallCore
import FreefallClient
import SwiftUI

/// History: tasks by day, each action with its six clocks
/// (See, Send, Think, Act, App, Check). 780 x 520.
struct HistoryView: View {
    @ObservedObject var state: AppState
    @State var selection: String?
    @State var query = ""
    @State var confirmClear = false

    var filtered: [TaskRecord] {
        query.isEmpty ? state.tasks : state.tasks.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }

    var groups: [(String, [TaskRecord])] {
        let cal = Calendar.current
        var today: [TaskRecord] = [], yesterday: [TaskRecord] = [], earlier: [TaskRecord] = []
        for t in filtered {
            if cal.isDateInToday(t.started) { today.append(t) } else if cal.isDateInYesterday(t.started) { yesterday.append(t) } else { earlier.append(t) }
        }
        return [(L("Today"), today), (L("Yesterday"), yesterday), (L("Earlier"), earlier)].filter { !$0.1.isEmpty }
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(groups, id: \.0) { g in
                    Section(g.0) {
                        ForEach(g.1) { t in
                            row(t)
                                .tag(t.id)
                                .contextMenu {
                                    if t.state != "active" {
                                        Button(role: .destructive) { removeTask(t.id) } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                }
            }
            .onDeleteCommand {
                if let id = selection, state.tasks.first(where: { $0.id == id })?.state != "active" {
                    removeTask(id)
                }
            }
            // A row of its own under the list, not an inset over it: rows
            // scrolled behind an inset showed through the sidebar glass.
            if state.tasks.contains(where: { $0.state != "active" }) {
                Button { confirmClear = true } label: {
                    Label("Clear history", systemImage: "trash").font(T.caption)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(P.ink2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "Search tasks")
            .navigationSplitViewColumnWidth(230)
        } detail: {
            if let t = state.tasks.first(where: { $0.id == selection }) ?? state.tasks.first(where: { $0.state != "active" }) ?? state.tasks.first {
                detail(t)
            } else {
                Text("No tasks yet").font(T.body).foregroundStyle(P.ink2)
            }
        }
        .tint(P.canopy)
        .frame(minWidth: 780, idealWidth: 780, maxWidth: .infinity, minHeight: 520, idealHeight: 520, maxHeight: .infinity)
        .alert("Clear task history?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive) {
                state.clearHistory()
                selection = state.tasks.first?.id
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all finished tasks from History on this Mac.")
        }
        .onAppear {
            if selection == nil { selection = (state.tasks.first { $0.state != "active" } ?? state.tasks.first)?.id }
        }
    }

    private func removeTask(_ id: String) {
        state.deleteTask(id: id)
        if selection == id {
            selection = (state.tasks.first { $0.state != "active" } ?? state.tasks.first)?.id
        }
    }

    func row(_ t: TaskRecord) -> some View {
        HStack(spacing: 8) {
            StepGlyph(status: t.state == "active" ? .active : t.landed ? .done : .failed)
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).font(T.body).lineLimit(1)
                // Hierarchical styles, not fixed greys: they stay readable on the selection.
                Text(t.started.formatted(date: .omitted, time: .shortened)).font(T.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(formatDuration(t.duration)).font(T.number).foregroundStyle(.secondary)
        }
        .frame(height: 34)
        .accessibilityElement(children: .combine)
    }

    func detail(_ t: TaskRecord) -> some View {
        let scale = max(1, t.steps.map(\.totalMs).max() ?? 1)
        let waited = t.steps.compactMap(\.waitedMs).reduce(0, +)
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title).font(T.title).foregroundStyle(P.ink)
                    Text(meta(t, waited: waited)).font(T.caption).foregroundStyle(P.ink2)
                }
                if !t.notes.isEmpty {
                    Text(t.notes.joined(separator: " ")).font(T.body).foregroundStyle(P.ink2)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.card).fill(P.surfaceSunken))
                }
                legend
                VStack(spacing: 0) {
                    ForEach(Array(t.steps.enumerated()), id: \.1.id) { i, s in
                        actionRow(i + 1, s, scale: scale)
                        if i < t.steps.count - 1 { Divider().overlay(P.hairline) }
                    }
                }
                HStack(spacing: 8) {
                    Button("Replay in Dry-run") {
                        state.mode = .dryRun
                        state.ask(t.title)
                    }.buttonStyle(SecondaryButton())
                    Button("Copy log") {
                        let log = t.steps.map { "\($0.line)\t\(String(format: "%.2f s", $0.totalMs / 1000))" }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(log, forType: .string)
                    }.buttonStyle(SecondaryButton())
                    Spacer()
                    if t.state != "active" {
                        Button(role: .destructive) { removeTask(t.id) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .buttonStyle(SecondaryButton())
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(P.surface)
    }

    func meta(_ t: TaskRecord, waited: Double) -> String {
        let cal = Calendar.current
        let day = cal.isDateInToday(t.started) ? L("Today") : cal.isDateInYesterday(t.started) ? L("Yesterday")
            : t.started.formatted(.dateTime.day().month(.abbreviated))
        let when = t.started.formatted(date: .omitted, time: .shortened)
        let secs = String(format: "%.1f", t.duration)
        var s = "\(day) \(when) · \(L(dynamic: t.mode.capitalized)) · " + L("\(t.steps.count) actions") + " · " + L("\(secs) s")
        if waited > 0 { let w = String(format: "%.1f", waited / 1000); s += L(", \(w) s of it waiting for you") }
        return s
    }

    static let clockNames = [L("See"), L("Send"), L("Think"), L("Act"), L("App"), L("Check")]
    static let clockColors: [Color] = [P.ink3, P.ink3.opacity(0.5), P.canopy, P.canopyHi.opacity(0.6), P.sky, P.sky.opacity(0.45)]

    var legend: some View {
        HStack(spacing: 12) {
            ForEach(0..<6) { i in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.clockColors[i]).frame(width: 8, height: 8)
                    Text(Self.clockNames[i]).font(T.caption).foregroundStyle(P.ink2)
                }
            }
            HStack(spacing: 4) {
                Hatch().frame(width: 8, height: 8).clipShape(RoundedRectangle(cornerRadius: 2))
                Text("Waited for you").font(T.caption).foregroundStyle(P.ink2)
            }
        }
        .accessibilityHidden(true)
    }

    func actionRow(_ n: Int, _ s: Step, scale: Double) -> some View {
        let values = [s.see, s.send, s.think, s.act, s.app, s.check].map { $0 ?? 0 }
        let width: Double = 180
        return HStack(spacing: 10) {
            Text("\(n)").font(T.number).foregroundStyle(P.ink3).frame(width: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(s.line).font(T.mono).foregroundStyle(P.ink).lineLimit(1)
                Text(s.text).font(T.caption).foregroundStyle(P.ink3).lineLimit(1)
            }
            .frame(minWidth: 130, maxWidth: .infinity, alignment: .leading)
            Image(systemName: s.ok ? "checkmark" : "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(s.ok ? P.canopy : P.cutaway)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 1) {
                    ForEach(0..<6) { i in
                        let w = max(0, values[i] / scale * width)
                        if w > 0 {
                            if i == 3, let waited = s.waitedMs, waited > 0 {
                                let ww = min(w, waited / scale * width)
                                HStack(spacing: 0) {
                                    RoundedRectangle(cornerRadius: 2).fill(Self.clockColors[3]).frame(width: max(1, w - ww))
                                    Hatch().frame(width: ww).clipShape(RoundedRectangle(cornerRadius: 2))
                                }
                            } else {
                                RoundedRectangle(cornerRadius: 2).fill(Self.clockColors[i]).frame(width: max(1.5, w))
                            }
                        }
                    }
                }
                .frame(width: width, height: 10, alignment: .leading)
                if let waited = s.waitedMs, waited > 0 {
                    Text(L("waited \(String(format: "%.1f", waited / 1000)) s for you")).font(.system(size: 9.5)).foregroundStyle(P.hold)
                }
            }
            .help(zip(Self.clockNames, values).map { "\($0) \(Int($1)) ms" }.joined(separator: "  "))
            Spacer()
            Text(String(format: "%.2f s", s.totalMs / 1000)).font(T.numberStrong).foregroundStyle(P.ink)
                .fixedSize().frame(width: 52, alignment: .trailing)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Action \(n), \(s.text), \(String(format: "%.1f", s.totalMs / 1000)) seconds: think \(Int(s.think ?? 0)) milliseconds, act \(Int(s.act ?? 0))")
    }
}

/// Amber diagonal stripes for time spent waiting on a confirmation.
struct Hatch: View {
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(P.hold.opacity(0.25)))
            var x: CGFloat = -size.height
            while x < size.width {
                var p = Path()
                p.move(to: CGPoint(x: x, y: size.height))
                p.addLine(to: CGPoint(x: x + size.height, y: 0))
                ctx.stroke(p, with: .color(P.hold), lineWidth: 1.6)
                x += 4
            }
        }
    }
}
