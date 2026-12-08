"""2027 projections for every committee: likely chair, vice chair and members. Rules only, no AI.

How a projection is made (each one lists its reasons in the app):
  1. Official (legis.ga.gov 2027-2028 roster) beats everything. Then a chair or vice chair reported by
     news or a press release (Announced / Reported) is used as the projection.
  2. House (Democrats take the majority): the chair goes to the returning Democrat on that committee with the
     most House service, with extra weight for anyone who is already an officer of that committee. The Speaker,
     Speaker Pro Tem, Majority Leader and Majority Whip are left out, and nobody gets two chairs.
  3. Senate (Republicans keep the majority): a returning chair keeps the gavel. If the chair is leaving, the
     returning vice chair moves up; otherwise the most senior returning member of the chair's party.
  4. Members: returning members usually keep their seats. Seats are split to match each party's share of the
     chamber, so the app shows how many seats each party gains or loses, and which minority members (least
     senior first) are most likely to lose a seat.
Seniority comes from pipeline/seniority.json (first regular session each member appears in on legis.ga.gov).
"""
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent

# Bigger, busier committees are filled first, so their likely chairs aren't used up elsewhere.
PRIORITY = ["Rules", "Appropriations", "Ways & Means", "Finance", "Judiciary", "Judiciary Non-Civil",
            "Regulated Industries", "Regulated Industries and Utilities", "Health", "Health and Human Services",
            "Education", "Education and Youth", "Transportation", "Banks & Banking",
            "Banking and Financial Institutions", "Insurance", "Insurance and Labor", "Higher Education",
            "Public Safety and Homeland Security", "Public Safety", "Economic Development & Tourism",
            "Economic Development and Tourism", "Natural Resources & Environment",
            "Natural Resources and the Environment", "Energy, Utilities & Telecommunications",
            "State Planning & Community Affairs", "Governmental Affairs", "State and Local Governmental Operations",
            "Urban Affairs", "Agriculture & Consumer Affairs", "Agriculture and Consumer Affairs"]
OFFICER = {"Chairman", "Vice Chairman", "Secretary"}
NOT_CHAIRS = {"House": {"Speaker", "Speaker Pro Tempore", "Majority Leader", "Majority Whip"},
              "Senate": {"Majority Leader", "Majority Whip"}}


def key(s):
    return re.sub(r"[^a-z]", "", (s or "").lower().replace("&", "and"))


def last(name):
    words = re.sub(r"[,.]|\b(Jr|Sr|II|III|IV)\b", " ", name).split()
    return words[-1].lower() if words else ""


def load(path, default):
    try:
        return json.loads(Path(path).read_text())
    except Exception:
        return default


class Seniority:
    def __init__(self):
        data = load(ROOT / "seniority.json", {})
        self.by_seat = {(ch, str(r["district"])): r for ch, rows in data.get("chambers", {}).items() for r in rows}

    def since(self, chamber, member):
        r = self.by_seat.get((chamber, str(member["district"])))
        if r and last(r["name"]) == last(member["name"]):
            return r["since"]
        return None


def returning(m):
    lv = m.get("leaving")
    return not lv or lv.get("status") in ("undecided", "runoff")


def uncertain(m):
    lv = m.get("leaving")
    return bool(lv) and lv.get("status") in ("undecided", "runoff")


def person_out(m, since, confidence, reasons, basis):
    return {"name": m["name"], "party": m.get("party"), "district": m.get("district"), "since": since,
            "personId": m.get("personId"), "confidence": confidence, "reasons": reasons, "basis": basis}


def project(chamber, committees, leadership, reports, official_next):
    seats = leadership.get("seats", {}).get(chamber, {})
    majority = leadership.get("majority", {}).get(chamber, "R")
    minority = "D" if majority == "R" else "R"
    share = seats.get(majority, 1) / max(1, sum(seats.values()) or 1)
    sen = Seniority()
    leader_names = {key(l["name"]) for l in leadership.get("leaders", [])
                    if l["chamber"] == chamber and l["role"] in NOT_CHAIRS[chamber]}
    official = {key(c["name"]): c for c in ((official_next or {}).get(chamber.lower()) or [])}

    def yrs(m):
        s = sen.since(chamber, m)
        return (2027 - s) if s else 0

    def rep_for(cname, role):
        rows = [r for r in reports if r["chamber"] == chamber and key(r["committee"]) == key(cname) and r["role"] == role]
        good = [r for r in rows if r["level"] in ("Official", "Announced", "Reported")]
        good.sort(key=lambda r: (["Official", "Announced", "Reported"].index(r["level"]), -r.get("outlets", 1)))
        return good, [r for r in rows if r["level"] in ("Speculation", "Social media")]

    roster = {}
    for c in committees:
        for m in c["members"]:
            roster.setdefault(key(m["name"]), m)
    order = sorted(committees, key=lambda c: (PRIORITY.index(c["name"]) if c["name"] in PRIORITY else 99, c["name"]))
    chairs_taken = set()
    results = {}

    # Pass 1: official or reported chairs are locked in first.
    for c in order:
        off = official.get(key(c["name"]))
        if off and off.get("chair"):
            m = next(x for x in off["members"] if x["name"] == off["chair"])
            results[c["name"]] = {"chair": person_out(m, sen.since(chamber, m), "Official",
                                                      ["Posted on legis.ga.gov for 2027-2028."], "Official")}
            chairs_taken.add(key(m["name"]))
            continue
        good, _ = rep_for(c["name"], "Chair")
        if good:
            r = good[0]
            m = {"name": r["name"], "party": r.get("party"), "district": r.get("district"), "personId": r.get("personId")}
            n = r.get("outlets", 1)
            results[c["name"]] = {"chair": person_out(m, sen.since(chamber, m) if m["district"] else None,
                                                      "High" if r["level"] == "Announced" or n >= 2 else "Medium",
                                                      [f"{r['level']} by {n} outlet{'s' if n != 1 else ''}, latest "
                                                       f"{(r.get('lastSeen') or '')[:10]}."], r["level"])}
            chairs_taken.add(key(r["name"]))

    # Pass 1b (Senate): returning chairs keep their gavels before anyone else is placed.
    if majority == "R" and chamber == "Senate":
        for c in order:
            if c["name"] in results:
                continue
            cur = next((m for m in c["members"] if m["position"] == "Chairman"), None)
            if cur and returning(cur) and key(cur["name"]) not in chairs_taken:
                why = ["Current chair and coming back.", "Republicans keep the Senate majority."]
                if cur.get("party") == "D":
                    why = ["Current chair and coming back.", "The Republican majority has given this chair to a Democrat."]
                if uncertain(cur):
                    why.append("Their own race is not settled yet.")
                results[c["name"]] = {"chair": person_out(cur, sen.since(chamber, cur),
                                                          "Medium" if uncertain(cur) or cur.get("party") == "D" else "High",
                                                          why, "Projection")}
                chairs_taken.add(key(cur["name"]))

    # Pass 2: everyone else by rules.
    for c in order:
        if c["name"] in results:
            continue
        cur_chair = next((m for m in c["members"] if m["position"] == "Chairman"), None)
        chair_party = majority
        if chamber == "Senate" and cur_chair and cur_chair.get("party") == "D":
            chair_party = "D"
        pool = [m for m in c["members"] if returning(m) and m.get("party") == chair_party
                and key(m["name"]) not in chairs_taken and key(m["name"]) not in leader_names]

        def score(m):
            s = yrs(m)
            if m["position"] in OFFICER:
                s += 6 if m["position"] == "Vice Chairman" else 4
            if uncertain(m):
                s -= 10
            return s

        pool.sort(key=score, reverse=True)
        if pool:
            m = pool[0]
            reasons = []
            if chamber == "Senate" and m["position"] == "Vice Chairman":
                reasons.append("Current vice chair; the chair is leaving.")
            since = sen.since(chamber, m)
            party_word = "Democrat" if chair_party == "D" else "Republican"
            reasons.append(f"Most senior returning {party_word} on this committee"
                           + (f" (in the {chamber} since {since})." if since else "."))
            if m["position"] in OFFICER and not (chamber == "Senate" and m["position"] == "Vice Chairman"):
                reasons.append(f"Already {m['position'].lower()} of this committee.")
            if chamber == "House" and majority == "D":
                reasons.append("Democrats take the House majority, so the new Speaker picks Democratic chairs.")
            gap = score(m) - (score(pool[1]) if len(pool) > 1 else 0)
            conf = "Medium" if gap >= 6 or (chamber == "Senate" and m["position"] == "Vice Chairman") else "Low"
            if uncertain(m):
                reasons.append("Their own race is not settled yet.")
                conf = "Low"
            results[c["name"]] = {"chair": person_out(m, since, conf, reasons, "Projection")}
            chairs_taken.add(key(m["name"]))
        else:
            # Nobody from the chair's party on this committee is free: look across the whole chamber.
            wide = [m for k, m in roster.items() if returning(m) and not uncertain(m) and m.get("party") == chair_party
                    and k not in chairs_taken and k not in leader_names]
            wide.sort(key=yrs, reverse=True)
            if wide:
                m = wide[0]
                since = sen.since(chamber, m)
                party_word = "Democrat" if chair_party == "D" else "Republican"
                results[c["name"]] = {"chair": person_out(m, since, "Low", [
                    f"No returning {party_word} on this committee is free to chair it.",
                    f"Most senior {party_word} in the {chamber} without a projected chair"
                    + (f" (since {since})." if since else "."),
                    "Not on this committee now."], "Projection")}
                chairs_taken.add(key(m["name"]))
            else:
                results[c["name"]] = {"chair": None}

    # Vice chairs, members and seat counts.
    out = []
    vice_count = {}
    for c in order:
        res = results[c["name"]]
        chair_key = key(res["chair"]["name"]) if res.get("chair") else None
        good, spec = rep_for(c["name"], "Vice Chair")
        off = official.get(key(c["name"]))
        if off and off.get("viceChair"):
            m = next(x for x in off["members"] if x["name"] == off["viceChair"])
            vice = person_out(m, sen.since(chamber, m), "Official", ["Posted on legis.ga.gov for 2027-2028."], "Official")
        elif good:
            r = good[0]
            m = {"name": r["name"], "party": r.get("party"), "district": r.get("district"), "personId": r.get("personId")}
            vice = person_out(m, None, "Medium", [f"{r['level']} by {r.get('outlets', 1)} outlet(s)."], r["level"])
        else:
            vice_party = (res["chair"] or {}).get("party") or majority
            cur_vc = next((m for m in c["members"] if m["position"] == "Vice Chairman"), None)
            if chamber == "Senate" and cur_vc and returning(cur_vc) and key(cur_vc["name"]) != chair_key \
                    and key(cur_vc["name"]) not in chairs_taken and cur_vc.get("party") == vice_party:
                vice = person_out(cur_vc, sen.since(chamber, cur_vc), "Medium", ["Current vice chair and coming back."],
                                  "Projection")
            else:
                pool = [m for m in c["members"] if returning(m) and m.get("party") == vice_party
                        and key(m["name"]) != chair_key and key(m["name"]) not in leader_names]
                pool.sort(key=lambda m: (key(m["name"]) not in chairs_taken, -vice_count.get(key(m["name"]), 0),
                                         yrs(m) + (3 if m["position"] in OFFICER else 0)), reverse=True)
                if pool:
                    m = pool[0]
                    since = sen.since(chamber, m)
                    why = [f"Next most senior returning {'Democrat' if vice_party == 'D' else 'Republican'} on this committee"
                           + (f" (since {since})." if since else ".")]
                    if key(m["name"]) in chairs_taken:
                        why.append("Also projected to chair another committee.")
                    vice = person_out(m, since, "Low", why, "Projection")
                else:
                    vice = None

        if vice:
            vice_count[key(vice["name"])] = vice_count.get(key(vice["name"]), 0) + 1
        size = len(c["members"])
        maj_seats = max(round(size * share), size // 2 + 1) if size >= 3 else size
        min_seats = size - maj_seats
        back = [m for m in c["members"] if returning(m)]
        back_maj = [m for m in back if m.get("party") == majority]
        back_min = [m for m in back if m.get("party") == minority]
        at_risk = set()
        if len(back_min) > min_seats:
            for m in sorted(back_min, key=lambda m: (m["position"] in OFFICER, yrs(m)))[:len(back_min) - min_seats]:
                at_risk.add(m["name"])
        members = []
        for m in c["members"]:
            since = sen.since(chamber, m)
            if not returning(m):
                outlook, note = "Leaving", (m.get("leaving") or {}).get("label")
            elif m["name"] in at_risk:
                outlook, note = "At risk", f"Least senior {'Republicans' if minority == 'R' else 'Democrats'} are the most likely to lose seats as the split changes."
            elif uncertain(m):
                outlook, note = "Uncertain", (m.get("leaving") or {}).get("label")
            else:
                outlook, note = "Likely stays", None
            members.append({"name": m["name"], "party": m.get("party"), "district": m["district"], "since": since,
                            "personId": m.get("personId"), "now": m["position"], "outlook": outlook, "note": note})
        rank = {"Leaving": 3, "At risk": 2, "Uncertain": 1, "Likely stays": 0}
        members.sort(key=lambda x: (rank[x["outlook"]], -(2027 - x["since"] if x["since"] else 0)))
        also = [{"name": r["name"], "role": r["role"], "level": r["level"],
                 "source": (r.get("sources") or [{}])[0].get("source")}
                for role in ("Chair", "Vice Chair") for r in rep_for(c["name"], role)[1]]
        out.append({
            "chamber": chamber, "name": c["name"], "id": c.get("id"), "size": size,
            "chair": res.get("chair"), "viceChair": vice, "alsoMentioned": also,
            "currentChair": c.get("chair"), "currentViceChair": c.get("viceChair"),
            "seats": {majority: maj_seats, minority: min_seats},
            "openSeats": {majority: max(0, maj_seats - len(back_maj)), minority: max(0, min_seats - len(back_min))},
            "returning": {majority: len(back_maj), minority: len(back_min)},
            "members": members,
        })
    out.sort(key=lambda c: c["name"])
    return out


def run(house, senate, leadership, reports, official_next, out_dir, stamp):
    data = {
        "generatedAt": stamp,
        "majority": leadership.get("majority"),
        "seats": leadership.get("seats"),
        "house": project("House", house, leadership, reports, official_next),
        "senate": project("Senate", senate, leadership, reports, official_next),
        "method": __doc__.split("How a projection is made (each one lists its reasons in the app):")[1]
        .split("Seniority comes from")[0].strip(),
    }
    (out_dir / "projections2027.json").write_text(json.dumps(data, separators=(",", ":")))
    print(f"projections2027.json: {len(data['house'])} House, {len(data['senate'])} Senate")
    return data
