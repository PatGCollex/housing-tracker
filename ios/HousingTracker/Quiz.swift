import SwiftUI

// Quiz: learn and test who's who in the Georgia General Assembly, with leadership first.
// Built from the data the app already downloads (leadership.json and committees.json), so it stays
// current on its own: when leaders are confirmed or the 2027-2028 committees are posted, the cards change.

// MARK: - Cards

enum QuizTopic: String, CaseIterable, Identifiable {
    case leadership = "2027 leadership"
    case chairs = "Committee chairs"
    case senate = "Senate members"
    case house = "House members"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .leadership: return "star.circle.fill"
        case .chairs: return "person.3.fill"
        case .senate: return "building.columns.fill"
        case .house: return "house.fill"
        }
    }

    var blurb: String {
        switch self {
        case .leadership: return "Governor, Lt. Governor, Speaker, Pro Tem, leaders, whips and caucus officers"
        case .chairs: return "Who chairs each House and Senate committee"
        case .senate: return "Returning senators by name and district"
        case .house: return "Returning representatives by name and district"
        }
    }
}

struct QuizCard: Identifiable, Hashable {
    let id: String
    let topic: QuizTopic
    let question: String
    let answer: String
    let detail: String
    let party: String?
    /// Wrong answers in a test come from other cards in the same pool.
    let pool: String
}

@MainActor
enum QuizDeck {
    static func cards(_ topics: [QuizTopic], store: CommitteeStore) -> [QuizCard] {
        topics.flatMap { cards($0, store: store) }
    }

    static func cards(_ topic: QuizTopic, store: CommitteeStore) -> [QuizCard] {
        switch topic {
        case .leadership: return leadershipCards(store)
        case .chairs: return chairCards(store)
        case .senate: return memberCards("Senate", store)
        case .house: return memberCards("House", store)
        }
    }

    /// Which committee list the chair cards use: official 2027-2028 once posted, otherwise 2025-2026.
    static func chairSource(_ store: CommitteeStore) -> (label: String, house: [Committee], senate: [Committee]) {
        if let next = store.feed?.next, !(next.house ?? []).isEmpty || !(next.senate ?? []).isEmpty {
            return ("2027-28", next.house ?? [], next.senate ?? [])
        }
        return ("2025-26", store.feed?.house ?? [], store.feed?.senate ?? [])
    }

    static func partyName(_ p: String?) -> String? {
        switch p {
        case "R": return "Republican"
        case "D": return "Democrat"
        case "I": return "Independent"
        default: return nil
        }
    }

    static func title(_ chamber: String) -> String {
        chamber == "Senate" ? "Sen." : chamber == "House" ? "Rep." : ""
    }

    private static func leadershipCards(_ store: CommitteeStore) -> [QuizCard] {
        var out: [QuizCard] = []
        for l in store.leadership?.leaders ?? [] {
            let role = l.chamber == "Statewide" ? l.role : "\(l.chamber) \(l.role)"
            let who = [title(l.chamber), l.name].filter { !$0.isEmpty }.joined(separator: " ")
            let detail = [
                partyName(l.party),
                l.district.map { "\(l.chamber) District \($0)" },
                l.isConfirmed ? "Confirmed" : "Pending until the vote on Jan 11, 2027",
            ].compactMap { $0 }.joined(separator: " · ")
            out.append(QuizCard(id: "lead-who-\(l.id)", topic: .leadership,
                                question: "Who is the 2027 \(role)?",
                                answer: l.name, detail: detail, party: l.party, pool: "leader-name"))
            out.append(QuizCard(id: "lead-role-\(l.id)", topic: .leadership,
                                question: "What is \(who)'s 2027 leadership role?",
                                answer: role, detail: "\(l.name) · \(detail)", party: l.party, pool: "leader-role"))
        }
        return out
    }

    private static func chairCards(_ store: CommitteeStore) -> [QuizCard] {
        let source = chairSource(store)
        var out: [QuizCard] = []
        for (chamber, list) in [("House", source.house), ("Senate", source.senate)] {
            // How many committees each person chairs (the reverse card only works for one).
            var chairs: [String: Int] = [:]
            for c in list { if let ch = c.chair { chairs[ch, default: 0] += 1 } }
            for c in list {
                guard let chair = c.chair else { continue }
                let member = c.members.first { $0.position == "Chairman" }
                let party = member?.party
                var bits: [String] = []
                if let p = partyName(party) { bits.append(p) }
                if let d = member?.district { bits.append("District \(d)") }
                if let v = c.viceChair { bits.append("Vice chair: \(v)") }
                if let leaving = member?.leaving, leaving.isFinal, let label = leaving.label { bits.append("Leaving: \(label)") }
                let detail = bits.joined(separator: " · ")
                out.append(QuizCard(id: "chair-\(chamber)-\(c.id)", topic: .chairs,
                                    question: "Who chairs the \(chamber) \(c.name) Committee? (\(source.label))",
                                    answer: chair, detail: detail, party: party, pool: "chair-\(chamber)"))
                if chairs[chair] == 1 {
                    out.append(QuizCard(id: "chairof-\(chamber)-\(c.id)", topic: .chairs,
                                        question: "Which \(chamber) committee does \(title(chamber)) \(chair) chair? (\(source.label))",
                                        answer: c.name, detail: "\(chair) · \(detail)", party: party, pool: "committee-\(chamber)"))
                }
            }
        }
        return out
    }

    private static func memberCards(_ chamber: String, _ store: CommitteeStore) -> [QuizCard] {
        let list = chamber == "Senate" ? store.feed?.senate ?? [] : store.feed?.house ?? []
        var seen: [String: CommitteeMember] = [:]
        var chairOf: [String: [String]] = [:]
        for c in list {
            for m in c.members {
                seen[m.district] = seen[m.district] ?? m
                if m.position == "Chairman" { chairOf[m.district, default: []].append(c.name) }
            }
        }
        let leaders = Dictionary((store.leadership?.leaders ?? []).filter { $0.chamber == chamber }
            .compactMap { l in l.district.map { ($0, l.role) } }, uniquingKeysWith: { a, _ in a })
        var out: [QuizCard] = []
        let members = seen.values
            .filter { !($0.leaving?.isFinal ?? false) }   // only members coming back in 2027
            .sorted { (Int($0.district) ?? 0) < (Int($1.district) ?? 0) }
        for m in members {
            var bits: [String] = []
            if let p = partyName(m.party) { bits.append(p) }
            if let role = leaders[m.district] { bits.append("2027 \(role)") }
            if let ch = chairOf[m.district] { bits.append("Chairs \(ch.joined(separator: ", "))") }
            let detail = bits.joined(separator: " · ")
            out.append(QuizCard(id: "seat-\(chamber)-\(m.district)", topic: chamber == "Senate" ? .senate : .house,
                                question: "Who represents \(chamber) District \(m.district)?",
                                answer: m.name, detail: detail, party: m.party, pool: "member-\(chamber)"))
            out.append(QuizCard(id: "district-\(chamber)-\(m.district)", topic: chamber == "Senate" ? .senate : .house,
                                question: "Which district does \(title(chamber)) \(m.name) represent?",
                                answer: "District \(m.district)", detail: "\(m.name) · \(detail)", party: m.party,
                                pool: "district-\(chamber)"))
        }
        return out
    }

    /// Four answers: the right one plus three from the same pool, shuffled.
    static func choices(for card: QuizCard, from deck: [QuizCard]) -> [String] {
        let wrong = Array(Set(deck.filter { $0.pool == card.pool && $0.answer != card.answer }.map(\.answer)))
        return (Array(wrong.shuffled().prefix(3)) + [card.answer]).shuffled()
    }
}

// MARK: - Progress (saved on the phone)

enum QuizProgress {
    private static let knownKey = "quizKnown"

    static var known: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: knownKey) ?? [])
    }

    static func mark(_ id: String, known isKnown: Bool) {
        var k = known
        if isKnown { k.insert(id) } else { k.remove(id) }
        UserDefaults.standard.set(Array(k), forKey: knownKey)
    }

    static func best(_ key: String) -> Int? {
        UserDefaults.standard.object(forKey: "quizBest-\(key)") as? Int
    }

    static func last(_ key: String) -> Int? {
        UserDefaults.standard.object(forKey: "quizLast-\(key)") as? Int
    }

    static func saveScore(_ percent: Int, key: String) {
        UserDefaults.standard.set(percent, forKey: "quizLast-\(key)")
        if percent > (best(key) ?? -1) { UserDefaults.standard.set(percent, forKey: "quizBest-\(key)") }
    }

    static func reset() {
        let d = UserDefaults.standard
        d.removeObject(forKey: knownKey)
        for key in QuizTopic.allCases.map(\.rawValue) + ["all"] {
            d.removeObject(forKey: "quizBest-\(key)")
            d.removeObject(forKey: "quizLast-\(key)")
        }
    }
}

// MARK: - Quiz home

struct QuizView: View {
    @EnvironmentObject var committees: CommitteeStore
    @State private var refresh = 0          // bumps when you come back, so progress updates
    @State private var confirmReset = false

    var body: some View {
        let _ = refresh
        let known = QuizProgress.known
        List {
            Section {
                Text("Learn who leads the General Assembly with flashcards, then test yourself. Start with 2027 leadership.")
                    .font(.callout)
            }
            Section("Learn with flashcards") {
                ForEach(QuizTopic.allCases) { topic in
                    let deck = QuizDeck.cards(topic, store: committees)
                    NavigationLink { FlashcardsView(topic: topic) } label: {
                        QuizTopicRow(topic: topic,
                                     status: deck.isEmpty ? "Loads after the next update"
                                         : "\(deck.filter { known.contains($0.id) }.count) of \(deck.count) cards known",
                                     highlight: topic == .leadership)
                    }
                    .disabled(deck.isEmpty)
                }
            }
            Section("Test yourself") {
                ForEach(QuizTopic.allCases) { topic in
                    NavigationLink { QuizTestView(topics: [topic], key: topic.rawValue, title: topic.rawValue) } label: {
                        QuizTopicRow(topic: topic, status: scoreText(topic.rawValue), highlight: topic == .leadership)
                    }
                    .disabled(QuizDeck.cards(topic, store: committees).isEmpty)
                }
                NavigationLink { QuizTestView(topics: QuizTopic.allCases, key: "all", title: "Everything") } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "shuffle.circle.fill").font(.title2).foregroundStyle(.indigo)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Everything, mixed").font(.subheadline.weight(.semibold))
                            Text(scoreText("all")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                Button("Reset my quiz progress", role: .destructive) { confirmReset = true }
            } footer: {
                Text("Committee chairs are from the \(QuizDeck.chairSource(committees).label) session lists on legis.ga.gov and switch to 2027-28 when the legislature posts them. Member cards leave out members who are not returning in 2027. 2027 leaders marked Pending become Confirmed after the Jan 11 votes.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Quiz")
        .onAppear { refresh += 1 }
        .confirmationDialog("Clear known cards and scores?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { QuizProgress.reset(); refresh += 1 }
        }
    }

    private func scoreText(_ key: String) -> String {
        guard let best = QuizProgress.best(key) else { return "Not taken yet" }
        return "Best \(best)%" + (QuizProgress.last(key).map { " · Last \($0)%" } ?? "")
    }
}

struct QuizTopicRow: View {
    let topic: QuizTopic
    let status: String
    var highlight = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: topic.icon).font(.title2).foregroundStyle(highlight ? Color.orange : Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(topic.rawValue).font(.subheadline.weight(.semibold))
                    if highlight { ColorTag(text: "Start here", color: .orange) }
                }
                Text(topic.blurb).font(.caption).foregroundStyle(.secondary)
                Text(status).font(.caption.weight(.medium))
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Flashcards

struct FlashcardsView: View {
    @EnvironmentObject var committees: CommitteeStore
    let topic: QuizTopic

    @State private var deck: [QuizCard] = []
    @State private var index = 0
    @State private var flipped = false
    @State private var knownCount = 0

    var body: some View {
        VStack(spacing: 16) {
            if deck.isEmpty {
                EmptyMessage(text: "No cards yet. They load after the next update.")
            } else if index >= deck.count {
                Spacer()
                Image(systemName: "checkmark.seal.fill").font(.system(size: 56)).foregroundStyle(.green)
                Text("Done with the deck").font(.title2.weight(.semibold))
                Text("You know \(knownCount) of \(deck.count) cards.").foregroundStyle(.secondary)
                Button("Go again") { start() }.buttonStyle(.borderedProminent)
                Spacer()
            } else {
                let card = deck[index]
                Text("Card \(index + 1) of \(deck.count) · \(knownCount) known")
                    .font(.caption).foregroundStyle(.secondary)
                ProgressView(value: Double(index), total: Double(deck.count))
                Button { withAnimation(.easeInOut(duration: 0.2)) { flipped.toggle() } } label: {
                    VStack(spacing: 14) {
                        Text(card.question).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                        if flipped {
                            Divider()
                            HStack(spacing: 8) {
                                PartyDot(party: card.party)
                                Text(card.answer).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                            }
                            if !card.detail.isEmpty {
                                Text(card.detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }
                        } else {
                            Text("Tap to see the answer").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, minHeight: 260)
                    .background(RoundedRectangle(cornerRadius: 18).fill(Color(.secondarySystemGroupedBackground)))
                }
                .buttonStyle(.plain)

                HStack(spacing: 12) {
                    Button { answer(known: false) } label: {
                        Label("Still learning", systemImage: "arrow.counterclockwise").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.orange)
                    Button { answer(known: true) } label: {
                        Label("Got it", systemImage: "checkmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.green)
                }
                .controlSize(.large)
                Text("Cards you already know go to the end of the deck.")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding()
        .background(Color(.systemGroupedBackground))
        .navigationTitle(topic.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if deck.isEmpty { start() } }
    }

    private func start() {
        let known = QuizProgress.known
        let all = QuizDeck.cards(topic, store: committees)
        deck = all.filter { !known.contains($0.id) }.shuffled() + all.filter { known.contains($0.id) }.shuffled()
        knownCount = all.filter { known.contains($0.id) }.count
        index = 0
        flipped = false
    }

    private func answer(known: Bool) {
        let card = deck[index]
        let wasKnown = QuizProgress.known.contains(card.id)
        QuizProgress.mark(card.id, known: known)
        if known && !wasKnown { knownCount += 1 }
        if !known && wasKnown { knownCount -= 1 }
        flipped = false
        index += 1
    }
}

// MARK: - Test

struct QuizTestView: View {
    @EnvironmentObject var committees: CommitteeStore
    let topics: [QuizTopic]
    let key: String
    let title: String

    @AppStorage("quizLength") private var length = 10
    @State private var questions: [QuizCard] = []
    @State private var choices: [String] = []
    @State private var index = 0
    @State private var picked: String?
    @State private var missed: [QuizCard] = []
    @State private var started = false

    private var finished: Bool { started && index >= questions.count }

    var body: some View {
        Group {
            if !started {
                setup
            } else if finished {
                results
            } else {
                question
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    // Pick how many questions.
    private var setup: some View {
        let deck = QuizDeck.cards(topics, store: committees)
        return List {
            Section {
                Picker("Questions", selection: $length) {
                    Text("10").tag(10)
                    Text("25").tag(25)
                    Text("50").tag(50)
                }
                .pickerStyle(.segmented)
            } header: {
                Text("How many questions?")
            } footer: {
                Text("Multiple choice, four answers each. \(deck.count) possible questions. Anything you miss goes back into your flashcards.")
            }
            Section {
                Button { begin(with: Array(deck.shuffled().prefix(length))) } label: {
                    Text("Start test").font(.headline).frame(maxWidth: .infinity)
                }
                .disabled(deck.isEmpty)
            }
            if let best = QuizProgress.best(key) {
                Section { Text("Best \(best)%" + (QuizProgress.last(key).map { " · Last \($0)%" } ?? "")) }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var question: some View {
        let card = questions[index]
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Question \(index + 1) of \(questions.count)")
                    Spacer()
                    Text("\(index - missed.count) right so far")
                }
                .font(.caption).foregroundStyle(.secondary)
                ProgressView(value: Double(index), total: Double(questions.count))
                Text(card.question).font(.title3.weight(.semibold)).padding(.vertical, 6)
                ForEach(choices, id: \.self) { choice in
                    Button { choose(choice, for: card) } label: {
                        HStack {
                            Text(choice).multilineTextAlignment(.leading)
                            Spacer()
                            if picked != nil && choice == card.answer {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            } else if picked == choice {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                            }
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(fill(choice, card)))
                    }
                    .buttonStyle(.plain)
                    .disabled(picked != nil)
                }
                if let picked {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(picked == card.answer ? "Right!" : "The answer is \(card.answer).")
                            .font(.headline).foregroundStyle(picked == card.answer ? Color.green : Color.red)
                        if !card.detail.isEmpty { Text(card.detail).font(.callout).foregroundStyle(.secondary) }
                    }
                    .padding(.top, 4)
                    Button { next() } label: {
                        Text(index + 1 < questions.count ? "Next question" : "See my score")
                            .font(.headline).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 6)
                }
            }
            .padding()
        }
    }

    private var results: some View {
        let right = questions.count - missed.count
        let percent = questions.isEmpty ? 0 : Int((Double(right) / Double(questions.count) * 100).rounded())
        return List {
            Section {
                VStack(spacing: 6) {
                    Text("\(percent)%").font(.system(size: 52, weight: .bold))
                        .foregroundStyle(percent >= 80 ? Color.green : percent >= 60 ? Color.orange : Color.red)
                    Text("\(right) of \(questions.count) right").font(.headline)
                    if let best = QuizProgress.best(key) { Text("Your best: \(best)%").font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            if !missed.isEmpty {
                Section("Review what you missed") {
                    ForEach(missed) { card in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(card.question).font(.subheadline)
                            HStack(spacing: 6) {
                                PartyDot(party: card.party)
                                Text(card.answer).font(.subheadline.weight(.semibold))
                            }
                            if !card.detail.isEmpty { Text(card.detail).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            Section {
                if !missed.isEmpty {
                    Button("Retest just the ones I missed") { begin(with: missed.shuffled(), save: false) }
                }
                Button("New test") { begin(with: Array(QuizDeck.cards(topics, store: committees).shuffled().prefix(length))) }
            }
        }
        .listStyle(.insetGrouped)
    }

    @State private var saveThisTest = true

    private func begin(with cards: [QuizCard], save: Bool = true) {
        questions = cards
        missed = []
        index = 0
        picked = nil
        saveThisTest = save
        started = true
        loadChoices()
    }

    private func loadChoices() {
        guard index < questions.count else { return }
        let deck = QuizDeck.cards(topics, store: committees)
        choices = QuizDeck.choices(for: questions[index], from: deck)
    }

    private func choose(_ choice: String, for card: QuizCard) {
        picked = choice
        if choice != card.answer {
            missed.append(card)
            QuizProgress.mark(card.id, known: false)
        }
    }

    private func next() {
        picked = nil
        index += 1
        if index >= questions.count {
            let right = questions.count - missed.count
            if saveThisTest && !questions.isEmpty {
                QuizProgress.saveScore(Int((Double(right) / Double(questions.count) * 100).rounded()), key: key)
            }
        } else {
            loadChoices()
        }
    }

    private func fill(_ choice: String, _ card: QuizCard) -> Color {
        guard picked != nil else { return Color(.secondarySystemGroupedBackground) }
        if choice == card.answer { return Color.green.opacity(0.18) }
        if choice == picked { return Color.red.opacity(0.18) }
        return Color(.secondarySystemGroupedBackground)
    }
}
