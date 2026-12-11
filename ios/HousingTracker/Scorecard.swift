import SwiftUI

// Vote tracking and legislator report cards.
//
// How scoring works (also shown in the app under "How scores work"):
// - Only bills you mark Support, Priority (support), Oppose or Priority (oppose) count.
// - Support: a Yes vote is with us. Oppose: a No vote is with us.
// - Priority bills count double.
// - Each bill counts once per legislator: their latest floor vote on it (final passage,
//   agreeing to the other chamber's version, conference reports, veto overrides).
//   Procedural votes (engrossing, reconsidering, tabling, amendments) are left out, and
//   you can switch any vote on or off from the bill page.
// - Missed votes (didn't vote, absent or excused) don't help or hurt the score; they're counted separately.
// - Score = points with us ÷ points possible. A 90+, B 80+, C 70+, D 60+, F below 60.

// MARK: - Where we stand on a bill

enum ScoreStance: String, CaseIterable, Identifiable {
    case none = "Not scored"
    case support = "Support"
    case prioritySupport = "Priority (support)"
    case oppose = "Oppose"
    case priorityOppose = "Priority (oppose)"

    var id: String { rawValue }

    /// Read from the bill's position (approved) and the high priority flag.
    init(_ work: BillWork) {
        guard work.positionApproved, let position = work.position else { self = .none; return }
        switch position {
        case .support: self = work.priority ? .prioritySupport : .support
        case .oppose: self = work.priority ? .priorityOppose : .oppose
        default: self = .none
        }
    }

    var isScored: Bool { self != .none }
    var wantsYes: Bool { self == .support || self == .prioritySupport }
    var isPriority: Bool { self == .prioritySupport || self == .priorityOppose }
    var weight: Int { isPriority ? 2 : 1 }

    var shortLabel: String {
        switch self {
        case .none: return "Not scored"
        case .support: return "Support"
        case .prioritySupport: return "Priority"
        case .oppose: return "Oppose"
        case .priorityOppose: return "Priority oppose"
        }
    }

    var color: Color {
        if self == .none { return .secondary }
        return wantsYes ? .green : .red
    }

    var explanation: String {
        switch self {
        case .none: return "This bill doesn't count toward report cards."
        case .support: return "A Yes vote is with us."
        case .prioritySupport: return "A Yes vote is with us. Counts double."
        case .oppose: return "A No vote is with us."
        case .priorityOppose: return "A No vote is with us. Counts double."
        }
    }
}

extension Workspace {
    func stance(_ bill: Bill) -> ScoreStance { ScoreStance(work(bill)) }

    /// Sets the bill's position (approved) and priority flag together.
    func setStance(_ bill: Bill, _ stance: ScoreStance) {
        update(bill) { w in
            switch stance {
            case .none:
                if w.position == .support || w.position == .oppose { w.position = nil; w.positionApproved = false }
            case .support, .prioritySupport, .oppose, .priorityOppose:
                w.position = stance.wantsYes ? .support : .oppose
                w.positionApproved = true
                w.priority = stance.isPriority
            }
        }
        log(stance == .none ? "Removed from report cards" : "Report card: \(stance.rawValue)", bill: bill)
    }

    /// Whether a roll call counts toward report cards (your choice, or the default rule).
    func counts(_ roll: VoteSummary) -> Bool { data.voteOverrides[roll.key] ?? roll.countsByDefault }

    func setCounts(_ roll: VoteSummary, _ on: Bool) {
        data.voteOverrides[roll.key] = on == roll.countsByDefault ? nil : on
    }
}

extension VoteSummary {
    /// Final votes count: passage, agreeing to the other chamber's version, adopting a conference report or
    /// resolution, and veto overrides. Procedural votes don't.
    var countsByDefault: Bool {
        let d = (desc ?? "").lowercased()
        let procedural = ["disagree", "engross", "reconsider", "to table", "insist", "recede", "postpone", "recommit", "previous question"]
        if procedural.contains(where: { d.contains($0) }) { return false }
        if d.contains("amendment") && !d.contains("agree") { return false }
        if ["passage", "agree", "adopt", "override", "final"].contains(where: { d.contains($0) }) { return true }
        // Just "House Vote #123" with no motion named: almost always passage.
        return d.hasPrefix("house vote") || d.hasPrefix("senate vote") || d.isEmpty
    }

    /// "Passage By Substitute" from "Passage By Substitute: Senate Vote #859".
    var motion: String {
        let d = desc ?? "Vote"
        guard let r = d.range(of: ": House Vote") ?? d.range(of: ": Senate Vote") else { return d }
        return String(d[..<r.lowerBound])
    }
}

// MARK: - Report cards

struct CardEntry: Identifiable {
    let bill: Bill
    let stance: ScoreStance
    let roll: VoteSummary
    let letter: Character      // Y, N, X (didn't vote), A (absent or excused)

    var id: String { bill.id }
    var cast: Bool { letter == "Y" || letter == "N" }
    /// nil when they missed the vote.
    var withUs: Bool? { cast ? ((letter == "Y") == stance.wantsYes) : nil }
}

enum Grade: String {
    case a = "A", b = "B", c = "C", d = "D", f = "F"

    init(score: Int) {
        switch score {
        case 90...: self = .a
        case 80..<90: self = .b
        case 70..<80: self = .c
        case 60..<70: self = .d
        default: self = .f
        }
    }

    var label: String {
        switch self {
        case .a: return "Champion"
        case .b: return "Ally"
        case .c, .d: return "Mixed"
        case .f: return "Against us"
        }
    }

    var color: Color {
        switch self {
        case .a: return .green
        case .b: return .teal
        case .c: return .orange
        case .d: return .orange
        case .f: return .red
        }
    }
}

struct ReportCard: Identifiable {
    let person: Person
    let entries: [CardEntry]

    var id: Int { person.id }
    var earned: Int { entries.filter { $0.withUs == true }.reduce(0) { $0 + $1.stance.weight } }
    var possible: Int { entries.filter(\.cast).reduce(0) { $0 + $1.stance.weight } }
    var withUs: Int { entries.filter { $0.withUs == true }.count }
    var against: Int { entries.filter { $0.withUs == false }.count }
    var missed: Int { entries.filter { !$0.cast }.count }
    var score: Int? { possible > 0 ? Int((Double(earned) / Double(possible) * 100).rounded()) : nil }
    var grade: Grade? { score.map { Grade(score: $0) } }
    var summary: String { "\(withUs) with us · \(against) against · \(missed) missed" }
}

/// Filters shared by the leaderboard and each legislator's report card.
struct ScoreScope: Equatable {
    var year: String = ""          // "" = every year
    var folderId: UUID?            // nil = every scored bill
}

struct ScoredBill: Identifiable {
    let bill: Bill
    let stance: ScoreStance
    var id: String { bill.id }
}

@MainActor
enum Scorer {
    /// Bills that count, with where we stand.
    static func scoredBills(_ store: BillStore, _ workspace: Workspace, folderId: UUID? = nil) -> [ScoredBill] {
        let folderBills = folderId.flatMap { id in workspace.data.folders.first { $0.id == id } }.map { Set($0.billIds) }
        return workspace.data.bills.compactMap { id, work in
            let stance = ScoreStance(work)
            guard stance.isScored, folderBills?.contains(id) ?? true, let bill = store.bill(id: id) else { return nil }
            return ScoredBill(bill: bill, stance: stance)
        }
        .sorted { $0.bill.numberOrder < $1.bill.numberOrder }
    }

    /// Years that have counted votes on scored bills, newest first.
    static func years(_ store: BillStore, _ workspace: Workspace) -> [String] {
        let all = scoredBills(store, workspace).flatMap { $0.bill.allVotes }.filter { workspace.counts($0) }
        return Array(Set(all.compactMap { $0.date.map { String($0.prefix(4)) } })).sorted(by: >)
    }

    /// "latest" becomes the newest year with votes.
    static func resolveYear(_ saved: String, _ store: BillStore, _ workspace: Workspace) -> String {
        saved == "latest" ? (years(store, workspace).first ?? "") : saved
    }

    /// A report card for everyone with at least one counted vote on a scored bill.
    static func cards(_ store: BillStore, _ workspace: Workspace, scope: ScoreScope) -> [ReportCard] {
        let people = store.allPeople
        var byPerson: [Int: [CardEntry]] = [:]
        for item in scoredBills(store, workspace, folderId: scope.folderId) {
            let bill = item.bill, stance = item.stance
            let rolls = bill.allVotes
                .filter { workspace.counts($0) && store.hasDetail($0) && (scope.year.isEmpty || ($0.date ?? "").hasPrefix(scope.year)) }
                .sorted { ($0.date ?? "", $0.id ?? 0) < ($1.date ?? "", $1.id ?? 0) }
            // Each legislator's latest vote on the bill; a cast vote beats a later missed one.
            var latest: [Int: CardEntry] = [:]
            for roll in rolls {
                for p in people {
                    guard let letter = store.voteLetter(of: p.id, on: roll.key) else { continue }
                    let entry = CardEntry(bill: bill, stance: stance, roll: roll, letter: letter)
                    if let old = latest[p.id], old.cast && !entry.cast { continue }
                    latest[p.id] = entry
                }
            }
            for (pid, entry) in latest { byPerson[pid, default: []].append(entry) }
        }
        let lookup = Dictionary(people.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return byPerson.compactMap { pid, entries in
            lookup[pid].map { ReportCard(person: $0, entries: entries.sorted { $0.bill.numberOrder < $1.bill.numberOrder }) }
        }
    }

    /// Best first: score, then more points with us, then name.
    static func ranked(_ cards: [ReportCard]) -> [ReportCard] {
        cards.sorted {
            let a = ($0.score ?? -1, $0.earned), b = ($1.score ?? -1, $1.earned)
            if a != b { return a > b }
            return ($0.person.last ?? $0.person.displayName) < ($1.person.last ?? $1.person.displayName)
        }
    }
}

// MARK: - Leaderboard

struct ScoresView: View {
    @EnvironmentObject var store: BillStore
    @EnvironmentObject var workspace: Workspace
    @AppStorage("scoreYear") private var savedYear = "latest"
    @AppStorage("scoreChamber") private var chamber = "Both"
    @AppStorage("scoreParty") private var party = "All"
    @State private var folderId: UUID?
    @State private var query = ""

    var body: some View {
        let year = Scorer.resolveYear(savedYear, store, workspace)
        let scope = ScoreScope(year: year, folderId: folderId)
        let scored = Scorer.scoredBills(store, workspace, folderId: folderId)
        let all = Scorer.ranked(Scorer.cards(store, workspace, scope: scope).filter { $0.score != nil || !$0.entries.isEmpty })
        let inChamber = all.filter { (chamber == "Both" || $0.person.chamber == chamber) && (party == "All" || $0.person.party == party) }
        let q = query.lowercased().trimmingCharacters(in: .whitespaces)
        let shown = inChamber.filter { q.isEmpty || $0.person.displayName.lowercased().contains(q) || $0.person.district == q }
        let ranks = Dictionary(inChamber.enumerated().map { ($1.id, $0 + 1) }, uniquingKeysWith: { a, _ in a })

        List {
            Section {
                Picker("Chamber", selection: $chamber) {
                    Text("Both").tag("Both")
                    Text("House").tag("House")
                    Text("Senate").tag("Senate")
                }
                .pickerStyle(.segmented)
                HStack {
                    Menu {
                        Picker("Year", selection: $savedYear) {
                            Text("Latest session").tag("latest")
                            Text("Every year").tag("")
                            ForEach(Scorer.years(store, workspace), id: \.self) { Text($0).tag($0) }
                        }
                    } label: { FilterChip(text: year.isEmpty ? "Every year" : year) }
                    Menu {
                        Picker("Issue", selection: $folderId) {
                            Text("All scored bills").tag(UUID?.none)
                            ForEach(workspace.data.folders) { f in Text(f.name).tag(Optional(f.id)) }
                        }
                    } label: { FilterChip(text: workspace.data.folders.first { $0.id == folderId }?.name ?? "All issues") }
                    Menu {
                        Picker("Party", selection: $party) {
                            Text("Both parties").tag("All")
                            Text("Democrats").tag("D")
                            Text("Republicans").tag("R")
                        }
                    } label: { FilterChip(text: party == "All" ? "Both parties" : party == "D" ? "Democrats" : "Republicans") }
                    Spacer()
                }
                if !inChamber.isEmpty {
                    HStack {
                        Stat(value: inChamber.filter { $0.grade == .a }.count, label: "Champions (A)", tint: .green)
                        Stat(value: inChamber.filter { $0.grade == .b }.count, label: "Allies (B)", tint: .teal)
                        Stat(value: inChamber.filter { $0.grade == .c || $0.grade == .d }.count, label: "Mixed (C-D)", tint: .orange)
                        Stat(value: inChamber.filter { $0.grade == .f }.count, label: "Against us (F)", tint: .red)
                    }
                }
            } footer: {
                Text(footer(scored: scored))
            }

            if scored.isEmpty {
                Section {
                    Text("No bills are scored yet. Open a bill and set **Report card** (in Our work) to Support, Priority or Oppose. Scores fill in as the House and Senate vote.")
                        .foregroundStyle(.secondary)
                }
            } else if store.votes == nil {
                Section { HStack { ProgressView(); Text("Loading votes…").foregroundStyle(.secondary) } }
            } else if inChamber.isEmpty {
                Section {
                    Text("No floor votes yet on the scored bills\(year.isEmpty ? "" : " in \(year)"). Scores fill in after the first vote.")
                        .foregroundStyle(.secondary)
                }
            }

            if !shown.isEmpty {
                Section("Leaderboard (\(inChamber.count))") {
                    ForEach(shown) { card in
                        NavigationLink(value: card.person) {
                            LeaderRow(rank: ranks[card.id] ?? 0, card: card, isFormer: !store.people.contains { $0.id == card.id })
                        }
                    }
                }
            }

            Section {
                NavigationLink { ScoredBillsView() } label: {
                    Label("Bills we score (\(Scorer.scoredBills(store, workspace).count))", systemImage: "checklist.checked")
                }
                DisclosureGroup("How scores work") { HowScoresWork() }
            }
        }
        .searchable(text: $query, prompt: "Name or district number")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                ShareLink(item: shareText(ranked: inChamber, year: year)) { Image(systemName: "square.and.arrow.up") }
            }
        }
        .task { await store.loadVotes() }
        .refreshable { await store.refresh(); await store.loadVotes() }
    }

    private func footer(scored: [ScoredBill]) -> String {
        let support = scored.filter { $0.stance.wantsYes }.count
        let priority = scored.filter { $0.stance.isPriority }.count
        return "Scored on \(scored.count) bills: \(support) we support, \(scored.count - support) we oppose, \(priority) priority (count double). House and Senate floor votes."
    }

    private func shareText(ranked: [ReportCard], year: String) -> String {
        var lines = ["Legislator report cards\(year.isEmpty ? "" : ", \(year)") (\(chamber == "Both" ? "House and Senate" : chamber))", ""]
        lines.append("Rank, Name, Chamber, District, Party, Score, Grade, With us, Against, Missed")
        for (i, c) in ranked.enumerated() {
            let p = c.person
            lines.append("\(i + 1), \(p.displayName), \(p.chamber ?? ""), \(p.district ?? ""), \(p.party ?? ""), \(c.score.map { "\($0)%" } ?? "n/a"), \(c.grade?.rawValue ?? "-"), \(c.withUs), \(c.against), \(c.missed)")
        }
        return lines.joined(separator: "\n")
    }
}

struct FilterChip: View {
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            Text(text)
            Image(systemName: "chevron.down").font(.caption2)
        }
        .font(.caption.weight(.medium))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.secondary.opacity(0.15), in: Capsule())
    }
}

struct LeaderRow: View {
    let rank: Int
    let card: ReportCard
    var isFormer = false

    var body: some View {
        let p = card.person
        HStack(spacing: 10) {
            Text("\(rank)").font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary)
                .frame(minWidth: 26, alignment: .trailing)
            PartyDot(party: p.party)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(p.title) \(p.displayName)").font(.subheadline.weight(.semibold))
                Text("\(p.chamber ?? "") \(p.district ?? "")\(isFormer ? " · former member" : "") · \(card.summary)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let score = card.score, let grade = card.grade {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(score)%").font(.headline.monospacedDigit())
                    ColorTag(text: "\(grade.rawValue) · \(grade.label)", color: grade.color)
                }
            } else {
                Text("Missed all").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct HowScoresWork: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("• Only bills you mark Support, Priority or Oppose count. Set it on the bill page under Our work.")
            Text("• Support: a Yes vote is with us. Oppose: a No vote is with us. Priority bills count double.")
            Text("• Each bill counts once per legislator, using their latest floor vote on it (passage, agreeing to the other chamber's version, conference reports, veto overrides).")
            Text("• Procedural votes (engrossing, reconsidering, tabling, amendments) are left out. You can switch any vote on or off on the bill page.")
            Text("• Missed votes (didn't vote, absent or excused) don't raise or lower the score. They're counted separately.")
            Text("• Score = points with us ÷ points possible. A 90 and up (Champion), B 80 (Ally), C 70 and D 60 (Mixed), F under 60 (Against us).")
            Text("• Georgia doesn't publish committee roll calls, so scores use House and Senate floor votes.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// Every bill that counts, grouped by where we stand, with a quick way to change it.
struct ScoredBillsView: View {
    @EnvironmentObject var store: BillStore
    @EnvironmentObject var workspace: Workspace

    var body: some View {
        let scored = Scorer.scoredBills(store, workspace)
        List {
            ForEach([ScoreStance.prioritySupport, .support, .priorityOppose, .oppose], id: \.self) { stance in
                let list = scored.filter { $0.stance == stance }
                if !list.isEmpty {
                    Section("\(stance.rawValue) (\(list.count))") {
                        ForEach(list) { item in
                            NavigationLink(value: item.bill) { BillRow(bill: item.bill) }
                        }
                    }
                }
            }
        }
        .overlay { EmptyMessage(text: scored.isEmpty ? "No bills scored yet. Open a bill and set Report card under Our work." : nil) }
        .navigationTitle("Bills we score")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - One legislator

/// The report card at the top of a legislator's page.
struct ReportCardSection: View {
    @EnvironmentObject var store: BillStore
    @EnvironmentObject var workspace: Workspace
    @AppStorage("scoreYear") private var savedYear = "latest"
    let person: Person

    var body: some View {
        let year = Scorer.resolveYear(savedYear, store, workspace)
        let cards = Scorer.cards(store, workspace, scope: ScoreScope(year: year))
        let card = cards.first { $0.id == person.id }
        let sameChamber = Scorer.ranked(cards.filter { $0.person.chamber == person.chamber && $0.score != nil })
        let rank = sameChamber.firstIndex { $0.id == person.id }.map { $0 + 1 }

        Section {
            if let card, let score = card.score, let grade = card.grade {
                HStack(spacing: 14) {
                    Text(grade.rawValue)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 60, height: 60)
                        .background(grade.color, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(score)% · \(grade.label)").font(.title3.weight(.semibold))
                        if let rank {
                            Text("#\(rank) of \(sameChamber.count) in the \(person.chamber ?? "chamber")\(year.isEmpty ? "" : ", \(year)")")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
                HStack {
                    Stat(value: card.withUs, label: "With us", tint: .green)
                    Stat(value: card.against, label: "Against us", tint: .red)
                    Stat(value: card.missed, label: "Missed", tint: .secondary)
                }
                NavigationLink { ScoredVotesView(person: person, entries: card.entries) } label: {
                    Label("Votes on bills we score (\(card.entries.count))", systemImage: "checklist.checked")
                }
            } else if let card, !card.entries.isEmpty {
                Text("Missed every scored vote so far (\(card.missed)).").foregroundStyle(.secondary)
                NavigationLink { ScoredVotesView(person: person, entries: card.entries) } label: {
                    Label("Votes on bills we score (\(card.entries.count))", systemImage: "checklist.checked")
                }
            } else {
                Text(store.votes == nil ? "Loading votes…" : "No votes yet on bills we score\(year.isEmpty ? "" : " in \(year)").")
                    .foregroundStyle(.secondary)
            }
            NavigationLink { VoteHistoryView(person: person) } label: {
                Label("Full vote history (search by bill)", systemImage: "magnifyingglass")
            }
        } header: {
            Text("Report card")
        }
    }
}

/// Each scored bill and how they voted, with us or against us.
struct ScoredVotesView: View {
    let person: Person
    let entries: [CardEntry]

    var body: some View {
        List {
            ForEach([true, false], id: \.self) { isWith in
                let list = entries.filter { $0.withUs == isWith }
                if !list.isEmpty {
                    Section(isWith ? "With us (\(list.count))" : "Against us (\(list.count))") {
                        ForEach(list) { e in NavigationLink(value: e.bill) { ScoredVoteRow(entry: e) } }
                    }
                }
            }
            let missed = entries.filter { $0.withUs == nil }
            if !missed.isEmpty {
                Section("Missed (\(missed.count))") {
                    ForEach(missed) { e in NavigationLink(value: e.bill) { ScoredVoteRow(entry: e) } }
                }
            }
        }
        .navigationTitle(person.displayName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ScoredVoteRow: View {
    let entry: CardEntry

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.bill.displayNumber).font(.subheadline.weight(.semibold))
                    ColorTag(text: entry.stance.shortLabel, color: entry.stance.color)
                }
                Text(entry.bill.displayHeadline).font(.caption).lineLimit(2)
                Text("\(entry.roll.motion) · \(DateText.pretty(entry.roll.date))").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            VoteBadge(letter: entry.letter, withUs: entry.withUs)
        }
    }
}

/// "Yes"/"No"/"Missed", green when with us and red when against.
struct VoteBadge: View {
    let letter: Character
    var withUs: Bool?
    var scored = true

    var body: some View {
        let text = letter == "Y" ? "Yes" : letter == "N" ? "No" : letter == "A" ? "Absent" : "No vote"
        let cast = letter == "Y" || letter == "N"
        let color: Color = withUs == true ? .green : withUs == false ? .red : cast ? .primary : .secondary
        VStack(alignment: .trailing, spacing: 1) {
            Text(text).font(.subheadline.weight(.bold)).foregroundStyle(color)
            if let withUs { Text(withUs ? "✓ with us" : "✗ against").font(.caption2).foregroundStyle(color) }
        }
    }
}

/// Every floor vote a legislator cast, searchable by bill number or words.
struct VoteHistoryView: View {
    @EnvironmentObject var store: BillStore
    @EnvironmentObject var workspace: Workspace
    let person: Person
    @State private var query = ""
    @State private var onlyScored = false

    private struct Item: Identifiable {
        let bill: Bill
        let roll: VoteSummary
        let letter: Character
        var id: String { "\(bill.id)-\(roll.key)" }
    }

    private func historyItems() -> [Item] {
        let bills = store.search(query, notes: workspace.notes)
        var items: [Item] = []
        for bill in bills where !bill.allVotes.isEmpty {
            if onlyScored && !workspace.stance(bill).isScored { continue }
            for roll in bill.allVotes {
                if let letter = store.voteLetter(of: person.id, on: roll.key) {
                    items.append(Item(bill: bill, roll: roll, letter: letter))
                }
            }
        }
        return items.sorted { ($0.roll.date ?? "", $0.roll.id ?? 0) > ($1.roll.date ?? "", $1.roll.id ?? 0) }
    }

    var body: some View {
        let items = historyItems()
        let yes = items.filter { $0.letter == "Y" }.count, no = items.filter { $0.letter == "N" }.count

        List {
            Section {
                Picker("Show", selection: $onlyScored) {
                    Text("Every bill").tag(false)
                    Text("Bills we score").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("\(items.count) votes · \(yes) Yes · \(no) No · \(items.count - yes - no) missed. Search \"HB 31\" or words like \"property tax\".")
            }
            ForEach(items) { item in
                let stance = workspace.stance(item.bill)
                let counted = stance.isScored && workspace.counts(item.roll)
                let withUs: Bool? = counted && (item.letter == "Y" || item.letter == "N") ? ((item.letter == "Y") == stance.wantsYes) : nil
                NavigationLink(value: item.bill) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(item.bill.displayNumber).font(.subheadline.weight(.semibold))
                                if stance.isScored { ColorTag(text: stance.shortLabel, color: stance.color) }
                            }
                            Text(item.bill.displayHeadline).font(.caption).lineLimit(2)
                            Text("\(item.roll.motion) · \(DateText.pretty(item.roll.date))\((item.roll.passed ?? false) ? " · passed" : " · failed")")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VoteBadge(letter: item.letter, withUs: withUs, scored: counted)
                    }
                }
            }
        }
        .overlay {
            EmptyMessage(text: store.votes == nil ? "Loading votes…"
                         : items.isEmpty ? (query.isEmpty ? "No recorded votes yet." : "No votes on bills that match.") : nil)
        }
        .searchable(text: $query, prompt: "Bill number or words")
        .navigationTitle("\(person.title) \(person.displayName)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadVotes() }
    }
}

// MARK: - On the bill page

/// "Report card" picker for Our work, plus which votes count.
struct BillScoringRows: View {
    @EnvironmentObject var workspace: Workspace
    @EnvironmentObject var store: BillStore
    let bill: Bill

    var body: some View {
        let stance = workspace.stance(bill)
        Picker(selection: Binding(get: { stance }, set: { workspace.setStance(bill, $0); if $0.isScored { store.star(bill) } })) {
            ForEach(ScoreStance.allCases) { Text($0.rawValue).tag($0) }
        } label: {
            Label("Report card", systemImage: "graduationcap")
        }
        .pickerStyle(.menu)
        .tint(stance.color)
        if stance.isScored {
            Text(stance.explanation).font(.caption).foregroundStyle(.secondary)
            if !bill.allVotes.isEmpty {
                DisclosureGroup("Which votes count (\(bill.allVotes.filter { workspace.counts($0) }.count) of \(bill.allVotes.count))") {
                    ForEach(bill.allVotes) { roll in
                        Toggle(isOn: Binding(get: { workspace.counts(roll) }, set: { workspace.setCounts(roll, $0) })) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(roll.motion).font(.subheadline)
                                Text("\(roll.chamber ?? "") · \(DateText.pretty(roll.date))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        } else if let p = workspace.work(bill).position, !workspace.work(bill).positionApproved, p == .support || p == .oppose {
            Text("Approve the \(p.rawValue.lowercased()) position to count this bill on report cards.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
