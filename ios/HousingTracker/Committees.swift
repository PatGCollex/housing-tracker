import SwiftUI

// MARK: - Data

struct CommitteeMember: Codable, Hashable, Identifiable {
    let name: String
    let district: String
    let position: String
    let party: String?
    let personId: Int?
    let note: String?
    let leaving: Leaving?

    var id: String { "\(name)-\(district)" }
    var isLeader: Bool { ["Chairman", "Vice Chairman", "Secretary"].contains(position) }
}

struct Leaving: Codable, Hashable {
    let status: String?
    let label: String?
    let detail: String?
    let successor: String?
    let source: String?
    let sourceDate: String?

    /// Lost, retiring or gone for sure (red); still being decided (orange).
    var isFinal: Bool { !["undecided", "runoff"].contains(status ?? "") }
}

struct Committee: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let chamber: String?
    let url: String?
    let office: String?
    let phone: String?
    let chair: String?
    let viceChair: String?
    let secretary: String?
    let leavingCount: Int?
    let partyCount: [String: Int]?
    let members: [CommitteeMember]

    var leaders: [CommitteeMember] { members.filter(\.isLeader) }
    var others: [CommitteeMember] { members.filter { !$0.isLeader } }
}

struct Departure: Codable, Hashable, Identifiable {
    let chamber: String
    let district: String
    let name: String
    let party: String?
    let status: String
    let label: String
    let detail: String?
    let successor: String?
    let source: String?
    let sourceDate: String?

    var id: String { "\(chamber)-\(district)" }
}

struct NextSession: Codable, Hashable {
    let session: String?
    let checkedAt: String?
    let house: [Committee]?
    let senate: [Committee]?
}

struct CommitteesFeed: Codable {
    let generatedAt: String?
    let session: String?
    let source: String?
    let house: [Committee]
    let senate: [Committee]
    let departures: [Departure]
    let departuresUpdated: String?
    let next: NextSession?
}

struct Leader: Codable, Hashable, Identifiable {
    let chamber: String
    let role: String
    let name: String
    let party: String?
    let district: String?
    let status: String?
    let source: String?
    let sourceDate: String?
    let note: String?
    let confirmed: Bool?
    let confirmedSource: String?
    let confirmedDate: String?

    var id: String { "\(chamber)-\(role)" }
    var isConfirmed: Bool { confirmed == true }
}

struct Leadership2027: Codable, Hashable {
    let generatedAt: String?
    let updated: String?
    let sessionStarts: String?
    let summary: String?
    let leaders: [Leader]?
}

struct ReportSource: Codable, Hashable, Identifiable {
    let source: String?
    let url: String
    let title: String?
    let date: String?
    let quote: String?
    let level: String?

    var id: String { url }
}

struct AssignmentReport: Codable, Hashable, Identifiable {
    let chamber: String
    let committee: String
    let role: String
    let name: String
    let district: String?
    let party: String?
    let memberElect: Bool?
    let level: String
    let outlets: Int?
    let firstSeen: String?
    let lastSeen: String?
    let leaving: String?
    let sources: [ReportSource]

    var id: String { "\(chamber)|\(committee)|\(name)|\(role)" }
}

struct OutlookCommittee: Codable, Hashable, Identifiable {
    let chamber: String
    let name: String
    let reports: [AssignmentReport]

    var id: String { "\(chamber)|\(name)" }
}

struct Outlook2027: Codable {
    let generatedAt: String?
    let leadership: Leadership2027?
    let officialPosted: Bool?
    let committees: [OutlookCommittee]
    let how: String?
}

struct CapitolNewsItem: Codable, Hashable, Identifiable {
    let id: String
    let title: String
    let url: String
    let outlet: String
    let date: String
    let kinds: [String]
    let people: [String]?
    let assignments: Int?
    let snippet: String?
    let social: Bool?
}

struct CapitolNewsFeed: Codable {
    let generatedAt: String?
    let sourcesChecked: Int?
    let sourcesWorking: Int?
    let items: [CapitolNewsItem]
}

struct ProjectedPerson: Codable, Hashable {
    let name: String
    let party: String?
    let district: String?
    let since: Int?
    let personId: Int?
    let confidence: String
    let reasons: [String]
    let basis: String
}

struct ProjectedMember: Codable, Hashable, Identifiable {
    let name: String
    let party: String?
    let district: String
    let since: Int?
    let now: String
    let outlook: String
    let note: String?

    var id: String { "\(name)-\(district)" }
}

struct AlsoMentioned: Codable, Hashable {
    let name: String
    let role: String
    let level: String
    let source: String?
}

struct CommitteeProjection: Codable, Hashable, Identifiable {
    let chamber: String
    let name: String
    let size: Int
    let chair: ProjectedPerson?
    let viceChair: ProjectedPerson?
    let alsoMentioned: [AlsoMentioned]?
    let currentChair: String?
    let currentViceChair: String?
    let seats: [String: Int]
    let openSeats: [String: Int]
    let returning: [String: Int]
    let members: [ProjectedMember]

    var id: String { "\(chamber)|\(name)" }
}

struct ProjectionsFeed: Codable {
    let generatedAt: String?
    let house: [CommitteeProjection]
    let senate: [CommitteeProjection]
    let method: String?
}

// MARK: - Store

/// Committees now, the 2027 outlook and Capitol news. Committees update 4 times a day, news every hour.
@MainActor
final class CommitteeStore: ObservableObject {
    @Published private(set) var feed: CommitteesFeed?
    @Published private(set) var outlook: Outlook2027?
    @Published private(set) var news: [CapitolNewsItem] = []
    @Published private(set) var newsInfo: (updated: String?, working: Int?, checked: Int?) = (nil, nil, nil)
    @Published private(set) var projections: ProjectionsFeed?
    @Published private(set) var leadershipFeed: Leadership2027?

    /// 2027 leaders: the confirmed list from leadership.json, or the one inside the outlook.
    var leadership: Leadership2027? { leadershipFeed ?? outlook?.leadership }

    func projection(chamber: String, name: String) -> CommitteeProjection? {
        (chamber == "Senate" ? projections?.senate : projections?.house)?.first { $0.name == name }
    }

    private let dataURL: URL = {
        let base = Bundle.main.object(forInfoDictionaryKey: "DataURL") as? String ?? ""
        return URL(string: base)!
    }()

    private var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    init() {
        feed = load("committees.json")
        outlook = load("outlook2027.json")
        if let n: CapitolNewsFeed = load("capitol-news.json") {
            news = n.items
            newsInfo = (n.generatedAt, n.sourcesWorking, n.sourcesChecked)
        }
        projections = load("projections2027.json")
        leadershipFeed = load("leadership.json")
    }

    var allReports: [AssignmentReport] { outlook?.committees.flatMap(\.reports) ?? [] }

    func reports(for committee: Committee) -> [AssignmentReport] {
        let key = Self.key(committee.name)
        return allReports.filter { $0.chamber == committee.chamber && Self.key($0.committee) == key }
    }

    func committees(of person: Person) -> [(Committee, CommitteeMember)] {
        let list = person.chamber == "Senate" ? feed?.senate ?? [] : feed?.house ?? []
        return list.compactMap { c in
            c.members.first { $0.personId == person.id || ($0.district == person.district && person.displayName.contains($0.name.split(separator: " ").last.map(String.init) ?? "-")) }
                .map { (c, $0) }
        }
    }

    func refresh() async {
        if let f: CommitteesFeed = await fetch("committees.json") { feed = f }
        if let o: Outlook2027 = await fetch("outlook2027.json") { outlook = o }
        if let n: CapitolNewsFeed = await fetch("capitol-news.json") {
            news = n.items
            newsInfo = (n.generatedAt, n.sourcesWorking, n.sourcesChecked)
        }
        if let p: ProjectionsFeed = await fetch("projections2027.json") { projections = p }
        if let l: Leadership2027 = await fetch("leadership.json") { leadershipFeed = l }
        checkForAlerts()
    }

    private static func key(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "&", with: "and").filter { $0.isLetter }
    }

    private func fetch<T: Decodable>(_ name: String) async -> T? {
        var req = URLRequest(url: dataURL.appendingPathComponent(name))
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let value = try? JSONDecoder().decode(T.self, from: data) else { return nil }
        try? data.write(to: cacheDir.appendingPathComponent(name))
        return value
    }

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: cacheDir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Alerts for new 2027 assignment reports and new staff or leadership news. The first load only remembers.
    private func checkForAlerts() {
        guard BillStore.setting("alertCommittees") else { return }
        let defaults = UserDefaults.standard
        let firstTime = defaults.object(forKey: "seenReports") == nil
        var seenReports = Set(defaults.stringArray(forKey: "seenReports") ?? [])
        var seenNews = Set(defaults.stringArray(forKey: "seenNews") ?? [])
        var alerts: [(String, String)] = []

        for r in allReports where !seenReports.contains(r.id) {
            seenReports.insert(r.id)
            let who = "\(r.chamber == "Senate" ? "Sen." : "Rep.") \(r.name)"
            alerts.append(("2027 \(r.level): \(r.committee)", "\(who) reported as \(r.role). Source: \(r.sources.first?.source ?? "news")"))
        }
        for n in news where !seenNews.contains(n.id) {
            seenNews.insert(n.id)
            if n.kinds.contains("staff") {
                alerts.append(("Capitol staff news", "\(n.title) (\(n.outlet))"))
            } else if n.kinds.contains("leadership") && !n.kinds.contains("assignment") {
                alerts.append(("Leadership news", "\(n.title) (\(n.outlet))"))
            }
        }
        var confirmed = Set(defaults.stringArray(forKey: "seenConfirmed") ?? [])
        for l in leadership?.leaders ?? [] where l.isConfirmed && !confirmed.contains(l.id) {
            confirmed.insert(l.id)
            alerts.append(("Confirmed: \(l.role)", "\(l.name) is confirmed as \(l.chamber == "Statewide" ? "" : l.chamber + " ")\(l.role)."))
        }
        defaults.set(Array(confirmed), forKey: "seenConfirmed")
        defaults.set(Array(seenReports), forKey: "seenReports")
        defaults.set(Array(Array(seenNews).suffix(2000)), forKey: "seenNews")
        guard !firstTime else { return }
        for a in alerts.prefix(5) {
            Notifier.send(id: "committees", title: a.0, body: a.1, urgent: a.0.hasPrefix("2027 Official") || a.0.hasPrefix("2027 Announced"))
        }
        if alerts.count > 5 {
            Notifier.send(id: "committees", title: "\(alerts.count - 5) more committee and staff updates",
                          body: "Open the News tab to see them.", urgent: false)
        }
    }
}

// MARK: - Main screen

struct CommitteesView: View {
    @EnvironmentObject var committees: CommitteeStore
    @AppStorage("committeesTab") private var tab = "Now"

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $tab) {
                Text("Now").tag("Now")
                Text("2027").tag("2027")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.bottom, 6)
            switch tab {
            case "2027": OutlookView()
            default: CurrentCommitteesView()
            }
        }
        .navigationTitle("Committees")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await committees.refresh() }
    }
}

// MARK: - Now

struct CurrentCommitteesView: View {
    @EnvironmentObject var committees: CommitteeStore
    @AppStorage("committeeChamber") private var chamber = "House"
    @State private var query = ""

    private var list: [Committee] {
        let all = chamber == "Senate" ? committees.feed?.senate ?? [] : committees.feed?.house ?? []
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { c in
            c.name.lowercased().contains(q) || c.members.contains { $0.name.lowercased().contains(q) || $0.district == q }
        }
    }

    private var leaving: [Departure] {
        (committees.feed?.departures ?? []).filter { $0.chamber == chamber }
    }

    var body: some View {
        List {
            Section {
                Picker("Chamber", selection: $chamber) {
                    Text("House").tag("House")
                    Text("Senate").tag("Senate")
                }
                .pickerStyle(.segmented)
                NavigationLink {
                    DeparturesView(chamber: chamber)
                } label: {
                    Label("Leaving after 2026 (\(leaving.count))", systemImage: "door.left.hand.open")
                        .foregroundStyle(.red)
                }
            } footer: {
                if let f = committees.feed {
                    Text("\(f.session ?? "Current session") · from \(f.source ?? "legis.ga.gov") · updated \(DateText.pretty(f.generatedAt))")
                }
            }
            ForEach(list) { c in
                NavigationLink { CommitteeDetailView(committee: c) } label: { CommitteeRow(committee: c) }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "Committee, member or district")
        .overlay { EmptyMessage(text: committees.feed == nil ? "Committees load after the next update. Pull down to try." : nil) }
    }
}

struct CommitteeRow: View {
    let committee: Committee

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(committee.name).font(.subheadline.weight(.semibold))
            Text([committee.chair.map { "Chair: \($0)" }, committee.viceChair.map { "Vice: \($0)" }]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Text("\(committee.members.count) members").font(.caption2).foregroundStyle(.secondary)
                if let pc = committee.partyCount {
                    Text("R \(pc["R"] ?? 0) · D \(pc["D"] ?? 0)").font(.caption2).foregroundStyle(.secondary)
                }
                if let n = committee.leavingCount, n > 0 {
                    ColorTag(text: "\(n) leaving", color: .red)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct CommitteeDetailView: View {
    @EnvironmentObject var committees: CommitteeStore
    @EnvironmentObject var store: BillStore
    let committee: Committee

    var body: some View {
        let reports = committees.reports(for: committee)
        List {
            Section("Leadership") {
                ForEach(committee.leaders) { MemberRow(member: $0, showPosition: true) }
            }
            if !reports.isEmpty {
                Section("Reported for 2027") {
                    ForEach(reports) { r in NavigationLink { ReportDetailView(report: r) } label: { ReportRow(report: r) } }
                }
            }
            Section("Members (\(committee.others.count))") {
                ForEach(committee.others) { m in
                    if let p = store.person(id: m.personId) {
                        NavigationLink(value: p) { MemberRow(member: m, showPosition: m.position != "Member") }
                    } else {
                        MemberRow(member: m, showPosition: m.position != "Member")
                    }
                }
            }
            Section {
                if let pc = committee.partyCount {
                    LabeledContent("Party split", value: "\(pc["R"] ?? 0) Republicans · \(pc["D"] ?? 0) Democrats")
                }
                if let office = committee.office { LabeledContent("Office", value: office) }
                if let phone = committee.phone, let url = URL(string: "tel:\(phone.filter(\.isNumber))") {
                    Link(destination: url) { Label(phone, systemImage: "phone") }
                }
                if let s = committee.url, let url = URL(string: s) {
                    Link(destination: url) { Label("Committee page on legis.ga.gov", systemImage: "safari") }
                }
            }
        }
        .navigationTitle(committee.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MemberRow: View {
    let member: CommitteeMember
    var showPosition = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            PartyDot(party: member.party)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(member.name).font(.subheadline.weight(member.isLeader ? .semibold : .regular))
                    if let l = member.leaving, let label = l.label {
                        ColorTag(text: label, color: l.isFinal ? .red : .orange)
                    }
                }
                Text([showPosition ? member.position : nil, "District \(member.district)", member.note]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let l = member.leaving {
                    Text([l.detail, l.successor.map { "Next: \($0)" }].compactMap { $0 }.joined(separator: " "))
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

struct PartyDot: View {
    let party: String?

    var body: some View {
        Text(party ?? "?")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(party == "R" ? Color.red : party == "D" ? Color.blue : Color.gray, in: Circle())
    }
}

struct ColorTag: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

struct DeparturesView: View {
    @EnvironmentObject var committees: CommitteeStore
    let chamber: String

    private var groups: [(String, [Departure])] {
        let list = (committees.feed?.departures ?? []).filter { $0.chamber == chamber }
        let order = ["Lost Nov 3", "Lost primary", "Race undecided", "In Dec 1 runoff", "Retiring",
                     "Elected to other office", "Ran for other office"]
        return order.compactMap { label in
            let l = list.filter { $0.label == label }.sorted { (Int($0.district) ?? 0) < (Int($1.district) ?? 0) }
            return l.isEmpty ? nil : (label, l)
        }
    }

    var body: some View {
        List {
            ForEach(groups, id: \.0) { group in
                Section("\(group.0) (\(group.1.count))") {
                    ForEach(group.1) { d in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                PartyDot(party: d.party)
                                Text(d.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("District \(d.district)").font(.caption).foregroundStyle(.secondary)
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
            }
            Section {
                Text("Checked by hand from election results and news, last on \(DateText.pretty(committees.feed?.departuresUpdated)). Results are certified Nov 20; close races can still change.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("\(chamber): leaving")
    }
}

// MARK: - 2027

struct OutlookView: View {
    @EnvironmentObject var committees: CommitteeStore
    @AppStorage("outlookChamber") private var chamber = "House"
    @State private var query = ""

    private var list: [CommitteeProjection] {
        let all = chamber == "Senate" ? committees.projections?.senate ?? [] : committees.projections?.house ?? []
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return all }
        return all.filter { p in
            p.name.lowercased().contains(q) || (p.chair?.name.lowercased().contains(q) ?? false)
                || p.members.contains { $0.name.lowercased().contains(q) }
        }
    }

    private var reportCount: Int { committees.allReports.filter { $0.chamber == chamber }.count }

    var body: some View {
        List {
            Section {
                Picker("Chamber", selection: $chamber) {
                    Text("House").tag("House")
                    Text("Senate").tag("Senate")
                }
                .pickerStyle(.segmented)
                if let summary = committees.leadership?.summary {
                    Text(summary).font(.callout)
                }
                if committees.outlook?.officialPosted == true {
                    Label("Official 2027 committee lists are posted on legis.ga.gov", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(.green)
                }
                Text(reportCount == 0
                     ? "No 2027 assignments reported yet, so everything below is a projection. Reports and official lists replace projections as they come in."
                     : "\(reportCount) reported 2027 assignment\(reportCount == 1 ? "" : "s") so far. They replace the projections below.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Every \(chamber) committee, 2027") {
                ForEach(list) { p in
                    NavigationLink { ProjectionDetailView(projection: p) } label: { ProjectionRow(projection: p) }
                }
            }

            if let method = committees.projections?.method {
                Section {
                    Text(method).font(.caption).foregroundStyle(.secondary)
                    if let how = committees.outlook?.how { Text(how).font(.caption).foregroundStyle(.secondary) }
                } header: {
                    Text("How projections work")
                } footer: {
                    Text("Updated \(DateText.pretty(committees.projections?.generatedAt))")
                }
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: "Committee or member")
        .overlay { EmptyMessage(text: committees.projections == nil ? "Projections load after the next update. Pull down to try." : nil) }
    }
}

struct BasisTag: View {
    let basis: String
    let confidence: String?

    var body: some View {
        if basis == "Projection" {
            ColorTag(text: "Projection\(confidence.map { " · \($0)" } ?? "")", color: .gray)
        } else {
            ColorTag(text: basis, color: LevelColor.of(basis))
        }
    }
}

struct ProjectionRow: View {
    let projection: CommitteeProjection

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(projection.name).font(.subheadline.weight(.semibold))
            if let c = projection.chair {
                HStack(spacing: 6) {
                    PartyDot(party: c.party)
                    Text("Chair: \(c.name)").font(.caption)
                    BasisTag(basis: c.basis, confidence: c.confidence)
                }
            } else {
                Text("Chair: no clear pick yet, likely a new member").font(.caption).foregroundStyle(.secondary)
            }
            if let v = projection.viceChair {
                HStack(spacing: 6) {
                    PartyDot(party: v.party)
                    Text("Vice: \(v.name)").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct ProjectedPersonView: View {
    let title: String
    let person: ProjectedPerson?

    var body: some View {
        if let p = person {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    PartyDot(party: p.party)
                    Text(p.name).font(.headline)
                    BasisTag(basis: p.basis, confidence: p.confidence)
                }
                Text([p.district.map { "District \($0)" }, p.since.map { "serving since \($0)" }]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                ForEach(p.reasons, id: \.self) { r in
                    Label(r, systemImage: "checkmark.circle").font(.caption)
                }
            }
            .padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text("No clear pick yet. Every likely candidate is leaving or projected elsewhere, so this may go to a new member.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

struct ProjectionDetailView: View {
    @EnvironmentObject var committees: CommitteeStore
    let projection: CommitteeProjection

    private var current: Committee? {
        let list = projection.chamber == "Senate" ? committees.feed?.senate : committees.feed?.house
        return list?.first { $0.name == projection.name }
    }

    var body: some View {
        let reports = current.map { committees.reports(for: $0) } ?? []
        List {
            Section {
                ProjectedPersonView(title: "Chair, 2027", person: projection.chair)
                ProjectedPersonView(title: "Vice chair, 2027", person: projection.viceChair)
            } footer: {
                Text("Now: chair \(projection.currentChair ?? "none"), vice chair \(projection.currentViceChair ?? "none").")
            }

            if let also = projection.alsoMentioned, !also.isEmpty {
                Section("Also mentioned") {
                    ForEach(also, id: \.self) { a in
                        Text("\(a.name) for \(a.role) (\(a.level)\(a.source.map { ", \($0)" } ?? ""))").font(.callout)
                    }
                }
            }

            if !reports.isEmpty {
                Section("Reported for 2027") {
                    ForEach(reports) { r in NavigationLink { ReportDetailView(report: r) } label: { ReportRow(report: r) } }
                }
            }

            Section {
                ForEach(projection.seats.keys.sorted(), id: \.self) { party in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(seatTitle(party)).font(.subheadline.weight(.semibold))
                        Text(seatDetail(party)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Likely party split")
            } footer: {
                Text("Seats are split to match each party's share of the \(projection.chamber).")
            }

            Section("Members today and their outlook") {
                ForEach(projection.members) { m in
                    HStack(alignment: .top, spacing: 10) {
                        PartyDot(party: m.party)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(m.name).font(.subheadline)
                                ColorTag(text: m.outlook, color: m.outlook == "Likely stays" ? .green
                                         : m.outlook == "Leaving" ? .red : .orange)
                            }
                            Text(["District \(m.district)", m.now == "Member" ? nil : m.now, m.since.map { "since \($0)" }]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                            if let n = m.note { Text(n).font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                }
            }

            Section {
                Text("A projection is a best guess from seniority, current seats and the new majority, made by fixed rules. It is not a report. Reported and official picks replace it automatically.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(projection.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func seatTitle(_ party: String) -> String {
        let name = party == "D" ? "Democrats" : "Republicans"
        return "\(name): about \(projection.seats[party] ?? 0) of \(projection.size) seats"
    }

    private func seatDetail(_ party: String) -> String {
        let back = projection.returning[party] ?? 0
        let open = projection.openSeats[party] ?? 0
        let target = projection.seats[party] ?? 0
        if open > 0 { return "\(back) coming back, about \(open) seat\(open == 1 ? "" : "s") to fill" }
        if back > target { return "\(back) coming back, about \(back - target) may lose their seat" }
        return "\(back) coming back"
    }
}

// MARK: - Leaders tab

/// 2027 leaders and likely committee chairs. Shown in the Legislators tab.
struct LeadersList: View {
    @EnvironmentObject var committees: CommitteeStore
    @EnvironmentObject var store: BillStore

    private func leaders(_ chamber: String) -> [Leader] {
        (committees.leadership?.leaders ?? []).filter { $0.chamber == chamber }
    }

    private var confirmedCount: Int { (committees.leadership?.leaders ?? []).filter(\.isConfirmed).count }
    private var total: Int { committees.leadership?.leaders?.count ?? 0 }

    var body: some View {
            List {
                Section {
                    NavigationLink { QuizView() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "graduationcap.fill").font(.title2).foregroundStyle(Color.orange)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Quiz: who's who at the Capitol").font(.headline)
                                Text("Flashcards and tests on leaders, committee chairs and every member")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
                Section {
                    if let summary = committees.leadership?.summary { Text(summary).font(.callout) }
                    Text("\(confirmedCount) of \(total) confirmed. Roles turn green as votes happen; the House and Senate vote on Jan 11, 2027.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(["Statewide", "House", "Senate"], id: \.self) { chamber in
                    let list = leaders(chamber)
                    if !list.isEmpty {
                        Section(chamber == "Statewide" ? "Statewide" : "\(chamber) leadership") {
                            ForEach(list) { LeaderRow(leader: $0) }
                        }
                    }
                }
                ForEach(["House", "Senate"], id: \.self) { chamber in
                    let list = chamber == "Senate" ? committees.projections?.senate ?? [] : committees.projections?.house ?? []
                    if !list.isEmpty {
                        Section("\(chamber) committee chairs, 2027") {
                            ForEach(list) { p in
                                NavigationLink { ProjectionDetailView(projection: p) } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(p.name).font(.caption).foregroundStyle(.secondary)
                                        HStack(spacing: 6) {
                                            PartyDot(party: p.chair?.party)
                                            Text(p.chair?.name ?? "No clear pick yet").font(.subheadline.weight(.semibold))
                                            if let c = p.chair { BasisTag(basis: c.basis, confidence: c.confidence) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay { EmptyMessage(text: committees.leadership == nil ? "Leaders load after the next update. Pull down to try." : nil) }
    }
}

struct LeaderRow: View {
    let leader: Leader

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(leader.role).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                PartyDot(party: leader.party)
                Text(leader.name).font(.subheadline.weight(.semibold))
                if let d = leader.district { Text("District \(d)").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                ColorTag(text: leader.isConfirmed ? "Confirmed" : "Pending", color: leader.isConfirmed ? .green : .orange)
            }
            if leader.isConfirmed, let d = leader.confirmedDate {
                Text("Confirmed \(DateText.pretty(d))").font(.caption)
            } else if let s = leader.status {
                Text(s).font(.caption)
            }
            if let n = leader.note { Text(n).font(.caption).foregroundStyle(.secondary) }
            if let src = leader.confirmedSource ?? leader.source, let url = URL(string: src) {
                Link("Source (\(DateText.pretty(leader.confirmedDate ?? leader.sourceDate)))", destination: url).font(.caption)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ReportRow: View {
    let report: AssignmentReport

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            PartyDot(party: report.party)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(report.role): \(report.name)").font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    ColorTag(text: report.level, color: LevelColor.of(report.level))
                    Text("\(report.outlets ?? report.sources.count) source\((report.outlets ?? report.sources.count) == 1 ? "" : "s")")
                        .font(.caption2).foregroundStyle(.secondary)
                    if report.memberElect == true { ColorTag(text: "Member-elect", color: .purple) }
                    if let l = report.leaving { ColorTag(text: l, color: .red) }
                }
                Text("Latest: \(report.sources.first?.source ?? "") · \(DateText.pretty(report.lastSeen))")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

enum LevelColor {
    static func of(_ level: String) -> Color {
        switch level {
        case "Official": return .green
        case "Announced": return .blue
        case "Reported": return .teal
        case "Speculation": return .orange
        default: return .gray
        }
    }
}

struct ReportDetailView: View {
    let report: AssignmentReport

    var body: some View {
        List {
            Section {
                Text("\(report.chamber) \(report.committee)").font(.headline)
                Text("\(report.role): \(report.name)\(report.district.map { ", District \($0)" } ?? "")")
                ColorTag(text: report.level, color: LevelColor.of(report.level))
            }
            Section("Sources (\(report.sources.count))") {
                ForEach(report.sources) { s in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(s.source ?? "") · \(DateText.pretty(s.date))").font(.caption).foregroundStyle(.secondary)
                        if let t = s.title { Text(t).font(.subheadline.weight(.semibold)) }
                        if let q = s.quote { Text("“\(q)”").font(.callout).italic() }
                        if let url = URL(string: s.url) { Link("Open source", destination: url).font(.caption) }
                    }
                    .padding(.vertical, 2)
                }
            }
            Section {
                Text("Found automatically by word rules, not by a person. Open the source before relying on it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("2027 report")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - News

struct CapitolNewsView: View {
    @EnvironmentObject var committees: CommitteeStore
    @AppStorage("newsKind") private var kind = "all"

    private var items: [CapitolNewsItem] {
        kind == "all" ? committees.news : committees.news.filter { $0.kinds.contains(kind) }
    }

    /// "Dec 2, 2026 at 3:15 PM" in the phone's time zone.
    static func when(_ s: String?) -> String {
        guard let s, let d = ISO8601DateFormatter().date(from: s) else { return DateText.pretty(s) }
        return d.formatted(date: .abbreviated, time: .shortened)
    }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $kind) {
                    Text("All").tag("all")
                    Text("Committees").tag("assignment")
                    Text("Staff").tag("staff")
                    Text("Leaders").tag("leadership")
                }
                .pickerStyle(.segmented)
            } footer: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checked every hour: House and Senate press offices, all four caucuses, the Governor, Lt. Governor, Attorney General and Secretary of State, about 70 Georgia news outlets, Google, Bing and Yahoo News, Reddit and Bluesky.")
                    if let w = committees.newsInfo.working, let c = committees.newsInfo.checked {
                        Text("Last check: \(Self.when(committees.newsInfo.updated)) · \(w) of \(c) sources and searches answered.")
                    }
                }
            }
            ForEach(items) { n in
                if let url = URL(string: n.url) {
                    Link(destination: url) { NewsRow(item: n) }
                        .foregroundStyle(.primary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay { EmptyMessage(text: items.isEmpty ? "Nothing yet. New stories show up here after each update." : nil) }
    }
}

struct NewsRow: View {
    let item: CapitolNewsItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("\(item.outlet) · \(DateText.pretty(item.date))").font(.caption).foregroundStyle(.secondary)
                if item.social == true { ColorTag(text: "Social", color: .gray) }
                if item.kinds.contains("staff") { ColorTag(text: "Staff", color: .purple) }
                if (item.assignments ?? 0) > 0 { ColorTag(text: "Assignment", color: .teal) }
            }
            Text(item.title).font(.subheadline.weight(.semibold))
            if let s = item.snippet, !s.isEmpty {
                Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .padding(.vertical, 2)
    }
}
