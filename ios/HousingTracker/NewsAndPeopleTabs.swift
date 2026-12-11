import SwiftUI

// Two tabs that put the most-used Capitol information one tap away:
//   News         every story and press release the hourly job finds, newest first, grouped by day
//   Legislators  who's coming and going, 2027 leaders, every member, and the quiz

// MARK: - News tab

struct NewsTab: View {
    @EnvironmentObject var committees: CommitteeStore
    @AppStorage("newsKind") private var kind = "all"
    @State private var query = ""

    private var items: [CapitolNewsItem] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        return committees.news.filter { n in
            (kind == "all" || n.kinds.contains(kind)) &&
            (q.isEmpty || n.title.lowercased().contains(q) || n.outlet.lowercased().contains(q)
             || (n.snippet ?? "").lowercased().contains(q) || (n.people ?? []).contains { $0.lowercased().contains(q) })
        }
    }

    /// Today, Yesterday, This week, Earlier.
    private var groups: [(String, [CapitolNewsItem])] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var buckets: [String: [CapitolNewsItem]] = [:]
        for n in items {
            let d = ISO8601DateFormatter().date(from: n.date) ?? DateText.date(n.date) ?? .distantPast
            let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: today).day ?? 99
            let label = days <= 0 ? "Today" : days == 1 ? "Yesterday" : days < 7 ? "This week" : "Earlier"
            buckets[label, default: []].append(n)
        }
        return ["Today", "Yesterday", "This week", "Earlier"].compactMap { l in
            buckets[l].map { (l, $0.sorted { $0.date > $1.date }) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Show", selection: $kind) {
                        Text("All").tag("all")
                        Text("Committees").tag("assignment")
                        Text("Staff").tag("staff")
                        Text("Leaders").tag("leadership")
                    }
                    .pickerStyle(.segmented)
                    NavigationLink { OutlookView().navigationTitle("2027 committees") } label: {
                        Label("Who's getting which committee in 2027 (\(committees.allReports.count) reports)",
                              systemImage: "person.3.sequence")
                    }
                } footer: {
                    if let w = committees.newsInfo.working, let c = committees.newsInfo.checked {
                        Text("Checked every hour. Last check \(CapitolNewsView.when(committees.newsInfo.updated)): \(w) of \(c) sources answered. Tap a story to read it.")
                    } else {
                        Text("Checked every hour from press offices, caucuses, statewide offices, Georgia news outlets, news searches, Reddit and Bluesky. Tap a story to read it.")
                    }
                }
                ForEach(groups, id: \.0) { group in
                    Section("\(group.0) (\(group.1.count))") {
                        ForEach(group.1) { n in
                            if let url = URL(string: n.url) {
                                Link(destination: url) { NewsRow(item: n) }
                                    .foregroundStyle(.primary)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "Search news: name, outlet or topic")
            .navigationTitle("News")
            .refreshable { await committees.refresh() }
            .overlay {
                EmptyMessage(text: items.isEmpty
                             ? (query.isEmpty ? "Nothing yet. New stories show up here after each hourly check." : "No stories match.")
                             : nil)
            }
        }
    }
}

// MARK: - Legislators tab

struct LegislatorsTab: View {
    @EnvironmentObject var committees: CommitteeStore
    @EnvironmentObject var store: BillStore
    @AppStorage("legislatorsView") private var view = "Coming & going"

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("View", selection: $view) {
                    Text("Scores").tag("Scores")
                    Text("Coming & going").tag("Coming & going")
                    Text("Leaders").tag("Leaders")
                    Text("Everyone").tag("Everyone")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal).padding(.bottom, 6)
                switch view {
                case "Scores": ScoresView()
                case "Leaders": LeadersList()
                case "Everyone": LegislatorsView(meetingMode: false)
                default: ComingGoingView()
                }
            }
            .navigationTitle("Legislators")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink { QuizView() } label: { Label("Quiz", systemImage: "graduationcap") }
                }
            }
            .appDestinations()
            .refreshable { await store.refresh(); await committees.refresh() }
        }
    }
}

/// Everyone leaving after 2026 and the new members replacing them, on one screen.
struct ComingGoingView: View {
    @EnvironmentObject var committees: CommitteeStore
    @EnvironmentObject var store: BillStore
    @AppStorage("comingGoingChamber") private var chamber = "Both"
    @State private var query = ""

    private var list: [Departure] {
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        return (committees.feed?.departures ?? []).filter { d in
            (chamber == "Both" || d.chamber == chamber) &&
            (q.isEmpty || d.name.lowercased().contains(q) || (d.successor ?? "").lowercased().contains(q)
             || d.district == q || "district \(d.district)" == q)
        }
        .sorted { ($0.chamber, Int($0.district) ?? 0) < ($1.chamber, Int($1.district) ?? 0) }
    }

    /// Seats where the next member is known (or close to it).
    private var incoming: [Departure] { list.filter { $0.successor != nil } }
    private var unsettled: Set<String> { ["undecided", "runoff"] }

    private var outgoing: [(String, [Departure])] {
        let order = ["Lost Nov 3", "Lost primary", "Retiring", "Elected to other office", "Ran for other office",
                     "Race undecided", "In Dec 1 runoff"]
        let labels = order + Array(Set(list.map(\.label)).subtracting(order)).sorted()
        return labels.compactMap { label in
            let l = list.filter { $0.label == label }
            return l.isEmpty ? nil : (label, l)
        }
    }

    private func person(_ d: Departure) -> Person? {
        store.people.first { $0.chamber == d.chamber && $0.district == d.district }
    }

    private static func party(of text: String) -> String? {
        if text.contains("(D") { return "D" }
        if text.contains("(R") { return "R" }
        return nil
    }

    var body: some View {
        List {
            Section {
                Picker("Chamber", selection: $chamber) {
                    Text("Both").tag("Both")
                    Text("House").tag("House")
                    Text("Senate").tag("Senate")
                }
                .pickerStyle(.segmented)
                HStack {
                    Stat(value: list.count, label: "Leaving", tint: .red)
                    Stat(value: incoming.count, label: "New members known", tint: .green)
                }
            } footer: {
                Text("Checked by hand from election results and news, last on \(DateText.pretty(committees.feed?.departuresUpdated)). Tap a departing member for their committees and bills.")
            }

            if !incoming.isEmpty {
                Section("Coming in (\(incoming.count))") {
                    ForEach(incoming) { d in
                        let s = d.successor ?? ""
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                PartyDot(party: Self.party(of: s))
                                Text(s).font(.subheadline.weight(.semibold))
                                Spacer()
                                if unsettled.contains(d.status) { ColorTag(text: "Not settled", color: .orange) }
                            }
                            Text("\(d.chamber) District \(d.district) · replaces \(d.name)\(d.party.map { " (\($0))" } ?? "")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            ForEach(outgoing, id: \.0) { group in
                Section("Leaving: \(group.0) (\(group.1.count))") {
                    ForEach(group.1) { d in
                        let row = DepartureRow(departure: d)
                        if let p = person(d) {
                            NavigationLink(value: p) { row }
                        } else {
                            row
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "Name or district number")
        .overlay {
            EmptyMessage(text: committees.feed == nil ? "Loads after the next update. Pull down to try."
                         : list.isEmpty && !query.isEmpty ? "No one matches." : nil)
        }
    }
}

struct DepartureRow: View {
    let departure: Departure

    var body: some View {
        let d = departure
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                PartyDot(party: d.party)
                Text("\(d.chamber == "Senate" ? "Sen." : "Rep.") \(d.name)").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(d.chamber) \(d.district)").font(.caption).foregroundStyle(.secondary)
            }
            if let detail = d.detail { Text(detail).font(.caption) }
            if let s = d.successor { Text("Next: \(s)").font(.caption).foregroundStyle(.secondary) }
            if let src = d.source, let url = URL(string: src) {
                Link("Source (\(DateText.pretty(d.sourceDate)))", destination: url).font(.caption)
            }
        }
        .padding(.vertical, 2)
    }
}
