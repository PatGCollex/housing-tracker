"""2027 committee assignments, leadership and staff news, from every free source we can reach.

No AI: word rules decide what an item is about and pull out "who got which committee".
Every finding keeps its source link and date so you can judge it.

Sources (all free, no accounts), over 100 in all. Runs every hour.
  - Official: House and Senate press offices, all four party caucuses, and the Governor, Lt. Governor,
    Attorney General and Secretary of State press release pages
  - About 70 Georgia news outlets' RSS feeds: statewide and Capitol coverage (Georgia Recorder, Capitol Beat,
    GPB, WABE, AJC, The Current...), Atlanta outlets, TV stations in every Georgia market, and regional and
    local papers. Feeds that move are found again automatically from the outlet's home page.
  - Google News searches, including site searches for outlets with no free feed or a paywall (AJC, AP,
    Axios, Politico, the Gannett and McClatchy papers...), plus Bing News and Yahoo News searches
  - Reddit and Bluesky searches (public posts)
X and Facebook need paid access, so they are not included.

Writes docs/data/outlook2027.json and docs/data/capitol-news.json.
"""
import hashlib
import html
import json
import re
import threading
import time
import traceback
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone
from concurrent.futures import ThreadPoolExecutor
from email.utils import parsedate_to_datetime
from urllib.parse import quote_plus, urlparse, parse_qs, unquote, urljoin

import requests

UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"

SINCE = "2026-11-04"          # the day after the election: anything older is about the current term
KEEP_DAYS = 150               # how long news items stay in the feed
MAX_ARTICLE_READS = 80        # full articles read per run (the rest use the headline and summary)

# ---------- where to look ----------
#
# Every source is free and public. Each one is listed by its home page plus the feed address(es) we
# know. If a listed feed stops working, the home page is searched for its RSS link and the usual feed
# addresses are tried, so a moved feed fixes itself. Working feed addresses are remembered in
# data/news-state.json. Sources that don't answer are listed in the run log and simply skipped.

# Official offices and caucuses. Their releases count as "Announced".
OFFICIAL_FEEDS = {
    "House Press Office": ("https://house-press.com", ["https://house-press.com/feed/"]),
    "Senate Press Office": ("https://senatepress.net", ["https://senatepress.net/feed/"]),
    "Georgia House Democrats": ("https://www.gahousedems.com", ["https://www.gahousedems.com/feed/"]),
    "Georgia Senate Democrats": ("https://www.gasenatedems.com", ["https://www.gasenatedems.com/feed/"]),
    "Georgia House Republicans": ("https://www.gahousegop.com", ["https://www.gahousegop.com/feed/"]),
    "Georgia Senate Republicans": ("https://www.gasenategop.com", ["https://www.gasenategop.com/feed/"]),
}

# georgia.gov press release pages (no RSS): Governor, Lt. Governor, Attorney General, Secretary of State.
HTML_PAGES = {
    "Governor's Office": "https://gov.georgia.gov/press-releases",
    "Lt. Governor's Office": "https://ltgov.georgia.gov/press-releases",
    "Attorney General's Office": "https://law.georgia.gov/press-releases",
    "Secretary of State": "https://sos.ga.gov/news",
}

# Georgia news outlets: statewide, Atlanta, TV stations, regional and local papers, party organizations.
NEWS_FEEDS = {
    # Statewide and Capitol coverage
    "Georgia Recorder": ("https://georgiarecorder.com", ["https://georgiarecorder.com/feed/"]),
    "Capitol Beat": ("https://capitol-beat.org", ["https://capitol-beat.org/feed/"]),
    "The Current": ("https://thecurrentga.org", ["https://thecurrentga.org/feed/"]),
    "GPB News": ("https://www.gpb.org/news", ["https://www.gpb.org/news/rss.xml", "https://www.gpb.org/news/politics/rss.xml"]),
    "WABE": ("https://www.wabe.org", ["https://www.wabe.org/feed/"]),
    "Atlanta Journal-Constitution": ("https://www.ajc.com", ["https://www.ajc.com/arc/outboundfeeds/rss/category/politics/?outputType=xml",
                                                              "https://www.ajc.com/arc/outboundfeeds/rss/?outputType=xml"]),
    "Georgia Health News": ("https://www.georgiahealthnews.com", ["https://www.georgiahealthnews.com/feed/"]),
    "Georgia Trend": ("https://www.georgiatrend.com", ["https://www.georgiatrend.com/feed/"]),
    "InsiderAdvantage Georgia": ("https://insideradvantage.com", ["https://insideradvantage.com/feed/"]),
    "Peach Pundit": ("https://peachpundit.com", ["https://peachpundit.com/feed/"]),
    "AllOnGeorgia": ("https://allongeorgia.com", ["https://allongeorgia.com/feed/"]),
    "The Georgia Virtue": ("https://www.georgiavirtue.com", ["https://www.georgiavirtue.com/feed/"]),
    "Atlanta Civic Circle": ("https://atlantaciviccircle.org", ["https://atlantaciviccircle.org/feed/"]),
    "Capital B Atlanta": ("https://atlanta.capitalbnews.org", ["https://atlanta.capitalbnews.org/feed/"]),
    "SaportaReport": ("https://saportareport.com", ["https://saportareport.com/feed/"]),
    "Rough Draft Atlanta": ("https://roughdraftatlanta.com", ["https://roughdraftatlanta.com/feed/"]),
    "Decaturish": ("https://decaturish.com", ["https://decaturish.com/feed/"]),
    "The Atlanta Voice": ("https://theatlantavoice.com", ["https://theatlantavoice.com/feed/"]),
    "Atlanta Daily World": ("https://atlantadailyworld.com", ["https://atlantadailyworld.com/feed/"]),
    "Axios Atlanta": ("https://www.axios.com/local/atlanta", ["https://api.axios.com/feed/local/atlanta"]),
    "Georgia Asian Times": ("https://gasiantimes.com", ["https://gasiantimes.com/feed/"]),
    "Mundo Hispanico": ("https://mundohispanico.com", ["https://mundohispanico.com/feed/"]),
    "Atlanta Jewish Times": ("https://www.atlantajewishtimes.com", ["https://www.atlantajewishtimes.com/feed/"]),
    "Patch Atlanta": ("https://patch.com/georgia/atlanta", ["https://patch.com/feeds/georgia/atlanta"]),
    # TV stations
    "Atlanta News First": ("https://www.atlantanewsfirst.com", ["https://www.atlantanewsfirst.com/arc/outboundfeeds/rss/?outputType=xml"]),
    "11Alive": ("https://www.11alive.com", ["https://www.11alive.com/feeds/syndication/rss/news/politics"]),
    "WSB-TV": ("https://www.wsbtv.com", ["https://www.wsbtv.com/arc/outboundfeeds/rss/category/news/politics/?outputType=xml",
                                         "https://www.wsbtv.com/arc/outboundfeeds/rss/?outputType=xml"]),
    "FOX 5 Atlanta": ("https://www.fox5atlanta.com", ["https://www.fox5atlanta.com/rss/category/news/politics",
                                                      "https://www.fox5atlanta.com/rss/category/news"]),
    "13WMAZ (Macon)": ("https://www.13wmaz.com", ["https://www.13wmaz.com/feeds/syndication/rss/news/politics"]),
    "WGXA (Macon)": ("https://wgxa.tv", ["https://wgxa.tv/feed"]),
    "WTOC (Savannah)": ("https://www.wtoc.com", ["https://www.wtoc.com/arc/outboundfeeds/rss/?outputType=xml"]),
    "WSAV (Savannah)": ("https://www.wsav.com", ["https://www.wsav.com/feed/"]),
    "WJCL (Savannah)": ("https://www.wjcl.com", ["https://www.wjcl.com/topstories-rss"]),
    "WRDW (Augusta)": ("https://www.wrdw.com", ["https://www.wrdw.com/arc/outboundfeeds/rss/?outputType=xml"]),
    "WJBF (Augusta)": ("https://www.wjbf.com", ["https://www.wjbf.com/feed/"]),
    "WALB (Albany)": ("https://www.walb.com", ["https://www.walb.com/arc/outboundfeeds/rss/?outputType=xml"]),
    "WTVM (Columbus)": ("https://www.wtvm.com", ["https://www.wtvm.com/arc/outboundfeeds/rss/?outputType=xml"]),
    "WRBL (Columbus)": ("https://www.wrbl.com", ["https://www.wrbl.com/feed/"]),
    "WTXL (Tallahassee/South GA)": ("https://www.wtxl.com", ["https://www.wtxl.com/news.rss"]),
    "WRCB (Chattanooga/NW GA)": ("https://www.local3news.com", ["https://www.local3news.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    # Regional and local papers
    "Savannah Morning News": ("https://www.savannahnow.com", []),
    "Augusta Chronicle": ("https://www.augustachronicle.com", []),
    "Athens Banner-Herald": ("https://www.onlineathens.com", []),
    "The Telegraph (Macon)": ("https://www.macon.com", []),
    "Ledger-Enquirer (Columbus)": ("https://www.ledger-enquirer.com", []),
    "Marietta Daily Journal": ("https://www.mdjonline.com", ["https://www.mdjonline.com/search/?f=rss&t=article&c=news&l=50&s=start_time&sd=desc"]),
    "Gainesville Times": ("https://www.gainesvilletimes.com", ["https://www.gainesvilletimes.com/rss/"]),
    "AccessWDUN": ("https://accesswdun.com", ["https://accesswdun.com/rss/news"]),
    "Rome News-Tribune": ("https://www.northwestgeorgianews.com", ["https://www.northwestgeorgianews.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Albany Herald": ("https://www.albanyherald.com", ["https://www.albanyherald.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Valdosta Daily Times": ("https://www.valdostadailytimes.com", ["https://www.valdostadailytimes.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Thomasville Times-Enterprise": ("https://www.timesenterprise.com", ["https://www.timesenterprise.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Tifton Gazette": ("https://www.tiftongazette.com", ["https://www.tiftongazette.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Moultrie Observer": ("https://www.moultrieobserver.com", ["https://www.moultrieobserver.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Dalton Daily Citizen": ("https://www.dailycitizen.news", ["https://www.dailycitizen.news/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "The Brunswick News": ("https://thebrunswicknews.com", ["https://thebrunswicknews.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Newnan Times-Herald": ("https://times-herald.com", ["https://times-herald.com/rss"]),
    "LaGrange Daily News": ("https://www.lagrangenews.com", ["https://www.lagrangenews.com/feed/"]),
    "The Citizen (Fayette)": ("https://thecitizen.com", ["https://thecitizen.com/feed/"]),
    "Statesboro Herald": ("https://www.statesboroherald.com", ["https://www.statesboroherald.com/rss/"]),
    "Forsyth County News": ("https://www.forsythnews.com", ["https://www.forsythnews.com/rss/"]),
    "Coastal Courier": ("https://www.coastalcourier.com", ["https://www.coastalcourier.com/rss/"]),
    "Cherokee Tribune-Ledger": ("https://www.tribuneledgernews.com", ["https://www.tribuneledgernews.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Henry Herald": ("https://www.henryherald.com", ["https://www.henryherald.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Gwinnett Daily Post": ("https://www.gwinnettdailypost.com", ["https://www.gwinnettdailypost.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "The Champion (DeKalb)": ("https://thechampionnewspaper.com", ["https://thechampionnewspaper.com/feed/"]),
    "Flagpole (Athens)": ("https://flagpole.com", ["https://flagpole.com/rss"]),
    "The Red & Black (UGA)": ("https://www.redandblack.com", ["https://www.redandblack.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Douglas County Sentinel": ("https://www.douglascountysentinel.com", ["https://www.douglascountysentinel.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    "Union-Recorder (Milledgeville)": ("https://www.unionrecorder.com", ["https://www.unionrecorder.com/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]),
    # Party organizations
    "Georgia GOP": ("https://gagop.org", ["https://gagop.org/feed/"]),
    "Democratic Party of Georgia": ("https://www.georgiademocrat.org", ["https://www.georgiademocrat.org/feed/"]),
}

# Outlets with no free feed (or a paywall) are searched through Google News instead.
SITE_SEARCH = ["ajc.com", "apnews.com", "axios.com", "politico.com", "savannahnow.com", "augustachronicle.com",
               "onlineathens.com", "macon.com", "ledger-enquirer.com", "bloomberg.com", "reuters.com",
               "newsweek.com", "thehill.com", "nytimes.com", "washingtonpost.com", "atlantamagazine.com",
               "bizjournals.com/atlanta", "gpb.org", "georgiarecorder.com", "capitol-beat.org"]
SITE_TOPIC = '("General Assembly" OR legislature OR lawmakers OR "state Rep." OR "state Sen." OR Hugley OR McLaurin) Georgia'

SEARCHES = [
    '"Georgia House" committee chairman 2027',
    '"Georgia House" committee chair named',
    '"Georgia House" committee assignments',
    '"Georgia Senate" committee chairman 2027',
    '"Georgia Senate" committee assignments',
    'Hugley committee chairs',
    'Hugley speaker appoints',
    'Speaker Hugley',
    'McLaurin Senate committees',
    'Lt. Gov. McLaurin',
    '"Georgia General Assembly" committee assignments 2027',
    '"Georgia General Assembly" leadership 2027',
    'Georgia lawmaker named chair committee',
    'Georgia legislator "vice chair" committee 2027',
    '"Georgia House" "chief of staff"',
    '"Georgia Senate" "chief of staff"',
    'Hugley "chief of staff"',
    'McLaurin "chief of staff"',
    'Georgia "legislative aide" hired',
    'Georgia legislature staff hired 2027',
    'Georgia House speaker staff hires',
    'Georgia Capitol "press secretary" named legislature',
    '"Bottoms" transition "legislative director" OR "chief of staff" Georgia',
    'Todd Jones minority leader Georgia House',
    'Georgia House Republicans committee ranking 2027',
    'Georgia House Democrats caucus leadership',
    'Georgia Senate Republicans caucus leadership',
    'Georgia Senate "President Pro Tempore"',
    'Georgia "majority leader" OR "minority leader" legislature',
    '"Gold Dome" committee chair',
    'Georgia "Clerk of the House" OR "Secretary of the Senate"',
]

SOCIAL_SEARCHES = [
    "Georgia House committee chair",
    "Hugley committee",
    "Speaker Hugley",
    "Georgia Senate committee chair",
    "McLaurin Senate",
    "gapol committee chair",
    "gapol chief of staff",
    "gapol leadership",
    "Georgia legislature staff",
    "Gold Dome committee",
]

FEED_PATHS = ["/feed/", "/rss/", "/rss", "/feed", "/rss.xml", "/feed.xml", "/index.xml",
              "/arc/outboundfeeds/rss/?outputType=xml", "/search/?f=rss&t=article&l=50&s=start_time&sd=desc"]


def google_news(q, days=30):
    return f"https://news.google.com/rss/search?q={quote_plus(q + f' when:{days}d')}&hl=en-US&gl=US&ceid=US:en"


def bing_news(q):
    return f"https://www.bing.com/news/search?q={quote_plus(q)}&format=rss&qft=sortbydate%3d%221%22"


def yahoo_news(q):
    return f"https://news.search.yahoo.com/rss?p={quote_plus(q)}"


# ---------- rules ----------

GA_CONTEXT = re.compile(r"\bGeorgia\b|\bGa\.|\bGold Dome\b|\bAtlanta\b|\bgapol\b|\bHugley\b|\bMcLaurin\b", re.I)
LEGISLATURE = re.compile(r"\b(House|Senate|General Assembly|legislat\w+|lawmaker\w*|Speaker|Lt\.? Gov\w*|"
                         r"[Ll]ieutenant [Gg]overnor|caucus|Capitol|committee)\b|\b(Rep|Sen)s?\.|"
                         r"\b(Representative|Senator)\b", re.I)
ASSIGNMENT = re.compile(r"\b(committee|subcommittee)s?\b.*\b(chair\w*|vice[- ]chair\w*|assign\w*|appoint\w*|named|"
                        r"tapped|picked|lead|head|seat|member)\b|\b(chair\w*|vice[- ]chair\w*|assign\w*|appoint\w*|"
                        r"named|tapped)\b.*\bcommittee", re.I | re.S)
STAFF = re.compile(r"\b(chief of staff|deputy chief of staff|legislative (aide|assistant|director|liaison|counsel|"
                   r"coordinator|analyst)|policy (director|advis[eo]r|analyst)|communications director|"
                   r"press secretary|spokes(person|man|woman)|general counsel|clerk of the house|"
                   r"secretary of the senate|parliamentarian|executive (assistant|director)|administrative assistant|"
                   r"staff director|budget director|staffer|aide|scheduler|senior advis[eo]r|hired|hires|joins|"
                   r"new hire|tapped .* to (lead|run|serve))\b", re.I)
STAFF_ACTION = re.compile(r"\b(named|hired|hires|hire|joins|joined|tapped|appointed|announced|selected|picks|"
                          r"picked|promoted|will serve|to serve|brought on|adds|added)\b", re.I)
LEADERSHIP = re.compile(r"\b(speaker|pro tem\w*|majority leader|minority leader|whip|caucus (chair|vice chair|"
                        r"secretary|treasurer)|president pro tempore|leadership)\b", re.I)

NEW_COMMITTEE = re.compile(r"((?:[A-Z][a-zA-Z,'&]*\s+(?:and\s+|&\s+|on\s+|of\s+|the\s+)?){1,6})(?:Committee|Subcommittee)\b")

ROLE_WORDS = [
    ("Vice Chair", re.compile(r"\bvice[- ]?chair(man|woman|person)?\b", re.I)),
    ("Secretary", re.compile(r"\bcommittee secretary\b|\bsecretary of the\b", re.I)),
    ("Chair", re.compile(r"\bchair(man|woman|person|s|ed|ing)?\b|\b(will|to) (lead|head)\b|\bgavel\b", re.I)),
    ("Member", re.compile(r"\b(assigned|appointed|named|added) to\b|\bserve on\b|\bseat on\b|\bjoin(s|ing)? the\b", re.I)),
]
FUTURE = re.compile(r"\b(will|named|appoint\w*|tapped|picked|selected|announc\w*|new|incoming|2027|next "
                    r"(year|session|term)|expected|likely|could|poised|in line|frontrunner|front-runner|rumou?red|"
                    r"considered|eyeing|seeking|set to|slated|would)\b", re.I)
SPECULATIVE = re.compile(r"\b(expected|likely|could|poised|in line|frontrunner|front-runner|rumou?red|considered|"
                         r"eyeing|seeking|would|may|might|possible|speculat\w*|sources say|reportedly)\b", re.I)
PAST = re.compile(r"\b(who chairs|currently chairs|has chaired|chaired|former|outgoing|previously|longtime chair|"
                  r"current chair|until)\b", re.I)
OFFICIAL_SOURCES = set(OFFICIAL_FEEDS) | set(HTML_PAGES) | {"legis.ga.gov"}
SOCIAL_SOURCES = ("Reddit", "Bluesky")

TITLE = re.compile(r"\b(Rep\.|Reps\.|Representative|Sen\.|Senator|state Rep\.|state Sen\.|Rep\.-elect|"
                   r"Sen\.-elect|Representative-elect|Senator-elect)\s+((?:[A-Z][a-zA-Z.'\-]+\s){0,3}[A-Z][a-zA-Z'\-]+)")


# ---------- fetching ----------

def get(url, tries=2, **kw):
    for i in range(tries):
        try:
            r = requests.get(url, timeout=25, headers={"User-Agent": UA}, **kw)   # one call per request: safe in threads
            if r.status_code == 200:
                return r
            if r.status_code in (403, 404, 410):
                return None
        except Exception:
            pass
        if i < tries - 1:
            time.sleep(2 + 3 * i)
    return None


def text_of(s):
    s = re.sub(r"<(script|style)[^>]*>.*?</\1>", " ", s or "", flags=re.S | re.I)
    s = re.sub(r"<br\s*/?>|</p>|</div>|</li>|</h\d>", "\n", s, flags=re.I)
    return html.unescape(re.sub(r"<[^>]+>", " ", s)).replace("\xa0", " ")


def iso_date(raw):
    if not raw:
        return None
    try:
        return parsedate_to_datetime(raw).astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        pass
    m = re.search(r"\d{4}-\d{2}-\d{2}", raw)
    return m.group(0) + "T12:00:00Z" if m else None


def parse_rss(xml_text, outlet):
    items = []
    try:
        root = ET.fromstring(xml_text.encode() if isinstance(xml_text, str) else xml_text)
    except Exception:
        return items
    for it in root.iter("item"):
        title = text_of(it.findtext("title") or "").strip()
        link = (it.findtext("link") or "").strip()
        desc = text_of(it.findtext("description") or "")
        body = ""
        for child in it:
            if child.tag.endswith("encoded"):
                body = text_of(child.text or "")
        src = it.find("source")
        name = outlet
        if src is not None and src.text and outlet.startswith(("Google", "Bing", "Yahoo")):
            name = src.text.strip()
        if "bing.com" in link and "url=" in link:
            link = unquote(parse_qs(urlparse(link).query).get("url", [link])[0])
        if "yahoo.com" in link and "/RU=" in link:
            link = unquote(link.split("/RU=", 1)[1].split("/RK=", 1)[0])
        if outlet.startswith("Google") and " - " in title:
            title, _, pub = title.rpartition(" - ")
            name = name if name != outlet else pub
        items.append({"title": title, "url": link, "outlet": name, "via": outlet,
                      "date": iso_date(it.findtext("pubDate") or it.findtext("{http://purl.org/dc/elements/1.1/}date")),
                      "text": (body or desc)[:20000], "full": bool(body)})
    for entry in root.iter("{http://www.w3.org/2005/Atom}entry"):
        title = text_of(entry.findtext("{http://www.w3.org/2005/Atom}title") or "").strip()
        link_el = entry.find("{http://www.w3.org/2005/Atom}link")
        items.append({"title": title, "url": link_el.get("href") if link_el is not None else "", "outlet": outlet,
                      "via": outlet, "date": iso_date(entry.findtext("{http://www.w3.org/2005/Atom}updated")),
                      "text": text_of(entry.findtext("{http://www.w3.org/2005/Atom}content") or "")[:20000],
                      "full": False})
    return items


def looks_like_feed(text):
    head = (text or "")[:3000].lower()
    return "<rss" in head or "<feed" in head or "<rdf" in head


def find_feed(name, home, listed, cache, today):
    """(feed address, feed text) for one outlet, or (None, None). Remembers what worked."""
    c = cache.setdefault(name, {})
    tries = []
    for u in ([c["url"]] if c.get("url") else []) + list(listed):
        if u not in tries:
            tries.append(u)
    for u in tries:
        r = get(u, tries=1)
        if r is not None and looks_like_feed(r.text):
            c.update(url=u, ok=today)
            return u, r.text
    # Look for the feed on the home page (at most once a day per outlet).
    if c.get("searched") == today:
        return None, None
    c["searched"] = today
    found = []
    r = get(home, tries=1)
    if r is not None:
        for tag in re.findall(r"<link[^>]+>", r.text[:200000], re.I):
            if re.search(r"application/(rss|atom)\+xml", tag, re.I):
                m = re.search(r'href=["\']([^"\']+)', tag)
                if m:
                    found.append(urljoin(r.url, html.unescape(m.group(1))))
    base = "{0.scheme}://{0.netloc}".format(urlparse(home))
    found += [base + p for p in FEED_PATHS]
    for u in found:
        if u in tries or "comments" in u:
            continue
        r = get(u, tries=1)
        if r is not None and looks_like_feed(r.text):
            c.update(url=u, ok=today)
            return u, r.text
    c.pop("url", None)
    return None, None


def georgia_gov_releases(name, url):
    """Press release lists on georgia.gov sites (no RSS)."""
    r = get(url)
    if r is None:
        return None
    out = []
    links = re.findall(r'<a[^>]+href="([^"]*/(?:press-releases|news)/(\d{4}-\d{2}-\d{2})/[^"]+)"[^>]*>(.*?)</a>', r.text, re.S)
    if not links:
        # Some pages show the date beside the link instead of inside it.
        for href, label in re.findall(r'<a[^>]+href="([^"]*/(?:press-releases|news)/[^"#?]+)"[^>]*>(.*?)</a>', r.text, re.S):
            t = text_of(label).strip()
            if len(t) > 20:
                links.append((href, None, label))
    for href, date, label in links[:40]:
        out.append({"title": text_of(label).strip(), "url": urljoin(url, href), "outlet": name, "via": name,
                    "date": date + "T12:00:00Z" if date else None, "text": "", "full": False})
    return out


def bluesky(q):
    for host in ("https://api.bsky.app", "https://public.api.bsky.app"):
        r = get(f"{host}/xrpc/app.bsky.feed.searchPosts", tries=1, params={"q": q, "sort": "latest", "limit": 50})
        if r is None:
            continue
        out = []
        for p in r.json().get("posts", []):
            rec = p.get("record", {})
            handle = p.get("author", {}).get("handle", "")
            rkey = p.get("uri", "").rsplit("/", 1)[-1]
            txt = rec.get("text", "")
            out.append({"title": txt[:140], "url": f"https://bsky.app/profile/{handle}/post/{rkey}",
                        "outlet": f"Bluesky (@{handle})", "via": "Bluesky", "date": iso_date(rec.get("createdAt")),
                        "text": txt, "full": True})
        return out
    return None


def collect(log, cache, now):
    """Read every source. Outlets are read in parallel; each search engine is asked one query at a time."""
    today = now.strftime("%Y-%m-%d")
    found, lock = [], threading.Lock()
    tally = {"checked": 0, "working": 0}

    def note(name, items, where=""):
        with lock:
            tally["checked"] += 1
            if items is None:
                log.append(f"{name}: not reachable")
                return
            tally["working"] += 1
            found.extend(items)
            log.append(f"{name}: {len(items)} items{(' (' + where + ')') if where else ''}")

    def outlet(name, home, listed):
        try:
            u, text = find_feed(name, home, listed, cache, today)
            note(name, parse_rss(text, name) if u else None, u or "")
        except Exception as e:
            note(name, None)

    def page(name, url):
        try:
            note(name, georgia_gov_releases(name, url))
        except Exception:
            note(name, None)

    def engine(label, make, queries, pause):
        for q in queries:
            try:
                r = get(make(q), tries=1)
                note(f"{label} '{q[:60]}'", parse_rss(r.text, label) if r is not None and looks_like_feed(r.text) else None)
            except Exception:
                note(f"{label} '{q[:60]}'", None)
            time.sleep(pause)

    def social():
        for q in SOCIAL_SEARCHES:
            try:
                r = get(f"https://www.reddit.com/search.rss?q={quote_plus(q)}&sort=new&t=month", tries=1)
                got = parse_rss(r.text, "Reddit") if r is not None else None
                for g in got or []:
                    g["outlet"] = "Reddit"
                note(f"Reddit '{q}'", got)
            except Exception:
                note(f"Reddit '{q}'", None)
            try:
                note(f"Bluesky '{q}'", bluesky(q))
            except Exception:
                note(f"Bluesky '{q}'", None)
            time.sleep(1.5)

    site_queries = [f"{SITE_TOPIC} site:{s}" for s in SITE_SEARCH]
    with ThreadPoolExecutor(max_workers=12) as pool:
        jobs = [pool.submit(outlet, n, h, l) for n, (h, l) in {**OFFICIAL_FEEDS, **NEWS_FEEDS}.items()]
        jobs += [pool.submit(page, n, u) for n, u in HTML_PAGES.items()]
        jobs.append(pool.submit(engine, "Google News", google_news, SEARCHES, 1.5))
        jobs.append(pool.submit(engine, "Google News", lambda q: google_news(q, 14), site_queries, 1.5))
        jobs.append(pool.submit(engine, "Bing News", bing_news, SEARCHES, 1.5))
        jobs.append(pool.submit(engine, "Yahoo News", yahoo_news, SEARCHES[:15], 2))
        jobs.append(pool.submit(social))
        for j in jobs:
            j.result()
    log.sort(key=lambda s: (s.endswith("not reachable"), s.lower()))
    return found, tally


def read_article(item):
    """Fetch the article page for the full story, when the link goes straight to it."""
    host = urlparse(item["url"]).netloc
    if not host or "news.google.com" in host or "reddit.com" in host or "bsky.app" in host:
        return
    r = get(item["url"], tries=1)
    if r is None or "html" not in r.headers.get("content-type", ""):
        return
    body = re.search(r"<article.*?</article>", r.text, re.S | re.I)
    paras = re.findall(r"<p[^>]*>(.*?)</p>", body.group(0) if body else r.text, re.S | re.I)
    txt = "\n".join(text_of(p).strip() for p in paras if len(text_of(p).strip()) > 40)
    if len(txt) > len(item.get("text") or ""):
        item["text"] = txt[:30000]
        item["full"] = True


# ---------- understanding items ----------

def norm(s):
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9 ]", " ", s.lower().replace("&", " and "))).strip()


class People:
    """Find legislators (and members-elect) named in text."""

    def __init__(self, people, departures, leaders):
        self.list = []
        for p in people:
            self.list.append({"name": p.get("name") or "", "first": (p.get("first") or "").lower(),
                              "last": (p.get("last") or "").lower(), "chamber": p.get("chamber"),
                              "district": p.get("district"), "party": p.get("party"), "id": p.get("id")})
        for d in departures:
            succ = d.get("successor") or ""
            m = re.match(r"([A-Z][\w.'\" -]+?) \((D|R)\)", succ)
            if m and "nominee" not in succ:
                n = m.group(1).replace('"', "").strip()
                parts = n.split()
                self.list.append({"name": n, "first": parts[0].lower(), "last": parts[-1].lower(),
                                  "chamber": d["chamber"], "district": d["district"], "party": m.group(2),
                                  "id": None, "elect": True})
        self.by_last = {}
        for p in self.list:
            last = p["last"].replace(",", "").split()[-1] if p["last"] else ""
            if last:
                self.by_last.setdefault(last, []).append(p)

    def find(self, text):
        """[(person dict, start, end)] for each mention."""
        hits = []
        low = text.lower()
        for p in self.list:
            full = p["name"].lower()
            if len(full) > 5:
                for m in re.finditer(r"\b" + re.escape(full) + r"\b", low):
                    hits.append((p, m.start(), m.end()))
        for m in TITLE.finditer(text):
            words = m.group(2).split()
            last = words[-1].lower()
            cands = self.by_last.get(last, [])
            chamber = "Senate" if m.group(1).lower().startswith("sen") else "House"
            cands = [c for c in cands if c["chamber"] == chamber] or cands
            if len(cands) > 1:
                cands = [c for c in cands if c["first"] and c["first"] in m.group(2).lower()] or []
            if len(cands) == 1:
                hits.append((cands[0], m.start(), m.end()))
            elif not cands and "elect" in m.group(1).lower():
                hits.append(({"name": m.group(2), "chamber": chamber, "district": None, "party": None,
                              "id": None, "elect": True}, m.start(), m.end()))
        hits.sort(key=lambda h: h[1])
        dedup = []
        for h in hits:
            if not dedup or h[1] >= dedup[-1][2] or h[0]["name"] != dedup[-1][0]["name"]:
                dedup.append(h)
        return dedup


def committee_patterns(committees):
    pats = {}
    for c in committees:
        names = {c["name"]}
        names.add(c["name"].replace("&", "and"))
        names.add(c["name"].replace(" and ", " & "))
        for n in names:
            pats.setdefault(c["chamber"], []).append((c["name"], re.compile(
                r"\b" + re.escape(n).replace(r"\ ", r"\s+") + r"\b(?:\s+(?:Committee|committee))?")))
    for ch in pats:
        pats[ch].sort(key=lambda x: -len(x[0]))
    return pats


ABBREV = re.compile(r"\b(Rep|Reps|Sen|Sens|Gov|Lt|Dr|Jr|Sr|Mr|Ms|Mrs|St|Ga|No|vs|U\.S|D|R)\.(?=\s)")


def sentences(text):
    text = ABBREV.sub(lambda m: m.group(1) + "\u2024", re.sub(r"\s+", " ", text))
    return [p.replace("\u2024", ".") for p in re.split(r"(?<=[.!?])\s+(?=[A-Z\"\u201c])", text)]


def extract_assignments(item, people, pats):
    """Who is reported for which 2027 committee role, from one item."""
    out = []
    for sent in sentences(item["title"] + ". " + (item.get("text") or "")):
        if len(sent) > 600 or not re.search(r"committee|chair", sent, re.I):
            continue
        mentions = people.find(sent)
        if not mentions:
            continue
        for person, s, e in mentions:
            chamber = person.get("chamber") or "House"
            best = None
            for cname, pat in pats.get(chamber, []):
                for m in pat.finditer(sent):
                    dist = m.start() - e if m.start() >= e else s - m.end()
                    if dist < 0 or dist > 160:
                        continue
                    if best is None or dist < best[0]:
                        best = (dist, cname, min(s, m.start()), max(e, m.end()))
            if not best:
                # A committee the list doesn't have yet (the new Speaker may rename or add committees).
                for m in NEW_COMMITTEE.finditer(sent):
                    dist = m.start() - e if m.start() >= e else s - m.end()
                    if 0 <= dist <= 120 and not m.group(1).startswith(("The ", "House", "Senate")) or \
                            0 <= dist <= 120 and len(m.group(1).split()) > 1:
                        name = re.sub(r"^(The|House|Senate)\s+", "", m.group(1)).strip()
                        if len(name) > 3 and (best is None or dist < best[0]):
                            best = (dist, name, min(s, m.start()), max(e, m.end()))
            if not best:
                continue
            _, cname, a, b = best
            # Someone else named between this person and the committee is the likelier match.
            if any(o is not person and a < os_ < b and not (os_ >= s and oe <= e) for o, os_, oe in mentions):
                continue
            window = sent[max(0, a - 60):b + 30]
            if PAST.search(window) or not FUTURE.search(sent):
                continue
            role = next((r for r, rx in ROLE_WORDS if rx.search(window)), None)
            if not role:
                continue
            if item["via"] in SOCIAL_SOURCES or item["outlet"].startswith(SOCIAL_SOURCES):
                level = "Social media"
            elif item["outlet"] in OFFICIAL_SOURCES and not SPECULATIVE.search(sent):
                level = "Announced"
            elif SPECULATIVE.search(sent):
                level = "Speculation"
            else:
                level = "Reported"
            out.append({"chamber": chamber, "committee": cname, "role": role, "name": person["name"],
                        "district": person.get("district"), "party": person.get("party"), "personId": person.get("id"),
                        "memberElect": bool(person.get("elect")), "level": level, "quote": sent.strip()[:280]})
    # One row per person and committee from one story: keep the most specific role.
    best = {}
    rank = {"Chair": 0, "Vice Chair": 1, "Secretary": 2, "Member": 3}
    for f in out:
        k = (f["name"], f["committee"])
        if k not in best or rank[f["role"]] < rank[best[k]["role"]]:
            best[k] = f
    return list(best.values())


def kinds_of(item):
    t = item["title"] + " " + (item.get("text") or "")[:6000]
    kinds = []
    if ASSIGNMENT.search(t):
        kinds.append("assignment")
    if STAFF.search(t) and STAFF_ACTION.search(t):
        kinds.append("staff")
    if LEADERSHIP.search(t):
        kinds.append("leadership")
    return kinds


def relevant(item):
    t = item["title"] + " " + (item.get("text") or "")[:6000]
    return bool(GA_CONTEXT.search(t) and LEGISLATURE.search(t) and kinds_of(item))


# ---------- main ----------

LEVEL_RANK = {"Official": 0, "Announced": 1, "Reported": 2, "Speculation": 3, "Social media": 4}


def run(people, committees, departures, official_next, out, state_path, leadership, now):
    state = {}
    try:
        state = json.loads(state_path.read_text())
    except Exception:
        pass
    seen = state.get("seen", {})          # item id -> first seen
    reports = state.get("reports", [])    # every assignment finding ever made
    news = {n["id"]: n for n in state.get("news", [])}
    log = []

    finder = People(people, departures, leadership.get("leaders", []))
    pats = committee_patterns(committees)

    cache = state.get("feeds", {})
    items, tally = collect(log, cache, now)
    reads = 0
    for item in items:
        if not item.get("url") or not item.get("title"):
            continue
        item["date"] = item.get("date") or now.strftime("%Y-%m-%dT%H:%M:%SZ")
        if item["date"][:10] < SINCE:
            continue
        iid = hashlib.sha1((item["url"].split("?")[0] if "news.google" not in item["url"] else item["title"]).encode()).hexdigest()[:16]
        item["id"] = iid
        if iid in seen:
            continue
        if not relevant(item):
            # Headline alone may not say enough: read the story if it looks close.
            if reads < MAX_ARTICLE_READS and GA_CONTEXT.search(item["title"] + (item.get("text") or "")) \
                    and LEGISLATURE.search(item["title"]) and not item.get("full"):
                reads += 1
                read_article(item)
            if not relevant(item):
                seen[iid] = item["date"]
                continue
        elif not item.get("full") and reads < MAX_ARTICLE_READS:
            reads += 1
            read_article(item)
        seen[iid] = item["date"]
        found = extract_assignments(item, finder, pats)
        for f in found:
            f.update({"source": item["outlet"], "url": item["url"], "title": item["title"], "date": item["date"],
                      "foundAt": now.strftime("%Y-%m-%dT%H:%M:%SZ")})
        reports.extend(found)
        names = sorted({p["name"] for p, _, _ in finder.find(item["title"] + " " + (item.get("text") or "")[:8000])})
        snippet = re.sub(r"\s+", " ", item.get("text") or "").strip()[:300]
        news[iid] = {"id": iid, "title": item["title"], "url": item["url"], "outlet": item["outlet"],
                     "date": item["date"], "kinds": kinds_of(item), "people": names[:12],
                     "assignments": len(found), "snippet": snippet,
                     "social": item["via"] in SOCIAL_SOURCES, "foundAt": now.strftime("%Y-%m-%dT%H:%M:%SZ")}

    # Official 2027 lists from legis.ga.gov beat everything else.
    official = []
    if official_next:
        for c in official_next.get("house", []) + official_next.get("senate", []):
            for m in c["members"]:
                role = {"Chairman": "Chair", "Vice Chairman": "Vice Chair", "Secretary": "Secretary"}.get(m["position"], "Member")
                official.append({"chamber": c["chamber"], "committee": c["name"], "role": role, "name": m["name"],
                                 "district": m["district"], "party": m.get("party"), "personId": m.get("personId"),
                                 "level": "Official", "source": "legis.ga.gov", "url": c["url"],
                                 "title": "Official 2027-2028 committee roster", "date": official_next.get("checkedAt"),
                                 "quote": None, "memberElect": False})

    # Group: one row per chamber + committee + person + role, with all its sources.
    board = {}
    for r in official + reports:
        key = (r["chamber"], r["committee"], r["name"].lower(), r["role"])
        row = board.setdefault(key, {k: r.get(k) for k in ("chamber", "committee", "role", "name", "district", "party",
                                                           "personId", "memberElect")} | {"sources": [], "level": r["level"],
                                                                                          "firstSeen": r.get("foundAt") or r.get("date")})
        if r["url"] not in {s["url"] for s in row["sources"]}:
            row["sources"].append({k: r.get(k) for k in ("source", "url", "title", "date", "quote", "level")})
        if LEVEL_RANK[r["level"]] < LEVEL_RANK[row["level"]]:
            row["level"] = r["level"]
    rows = list(board.values())
    for row in rows:
        row["sources"].sort(key=lambda s: s.get("date") or "", reverse=True)
        row["outlets"] = len({s["source"] for s in row["sources"]})
        row["lastSeen"] = row["sources"][0].get("date")
        row["leaving"] = next((d["label"] for d in departures if d["chamber"] == row["chamber"]
                               and d["name"].lower() == row["name"].lower()
                               and d["status"] not in ("undecided", "runoff")), None)

    committees_out = {}
    for row in rows:
        committees_out.setdefault((row["chamber"], row["committee"]), []).append(row)
    role_rank = {"Chair": 0, "Vice Chair": 1, "Secretary": 2, "Member": 3}
    outlook = {
        "generatedAt": now.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "leadership": leadership,
        "officialPosted": bool(official_next),
        "committees": [
            {"chamber": ch, "name": name,
             "reports": sorted(lst, key=lambda r: (role_rank[r["role"]], LEVEL_RANK[r["level"]], -r["outlets"]))}
            for (ch, name), lst in sorted(committees_out.items())
        ],
        "sourcesChecked": log,
        "how": "Found by word rules in news stories, press releases and public posts since Nov 4, 2026. "
               "Official = posted on legis.ga.gov. Announced = official press release. Reported = news story. "
               "Speculation = story says expected, likely or in line. Social media = Reddit or Bluesky post. "
               "Always open the source before relying on it.",
    }
    out.joinpath("outlook2027.json").write_text(json.dumps(outlook, separators=(",", ":")))

    cutoff = (now - timedelta(days=KEEP_DAYS)).strftime("%Y-%m-%d")
    feed = sorted((n for n in news.values() if n["date"][:10] >= cutoff), key=lambda n: n["date"], reverse=True)
    out.joinpath("capitol-news.json").write_text(json.dumps(
        {"generatedAt": now.strftime("%Y-%m-%dT%H:%M:%SZ"), "sourcesChecked": tally["checked"],
         "sourcesWorking": tally["working"], "items": feed[:400]}, separators=(",", ":")))

    seen = {k: v for k, v in seen.items() if v[:10] >= cutoff}
    state_path.parent.mkdir(parents=True, exist_ok=True)
    state_path.write_text(json.dumps({"seen": seen, "reports": reports, "news": feed, "feeds": cache}, indent=0))
    print(f"News: {tally['working']} of {tally['checked']} sources answered, {len(items)} items checked, {len(feed)} kept, {len(rows)} reported assignments")
    print("\n".join(log))
