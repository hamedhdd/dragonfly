#!/usr/bin/env python3
"""Builds the Dragonfly static website (served at https://silversky.ir/dragonfly/) from site/ into build/site/.

Languages:
  - English (en, default) at /
  - Persian (fa, dir="rtl") at /fa/
  - French (fr) at /fr/

Each language includes:
  - Home page (site/index.html)
  - Downloads (site/download.html -> download/)
  - Setup guide (site/start.html -> start/)
  - Share viewer shell (site/share.html -> share/)

Also generates changelog/index.html, feed.xml (Atom), sitemap.xml, and robots.txt.

    python scripts/site.py
    python -m http.server -d build/site
SITE_URL overrides the canonical public URL (default: https://silversky.ir/dragonfly/).
"""
import html
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.parse
from datetime import datetime, timezone

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT_DIR, "site")
OUT = os.path.join(ROOT_DIR, "build", "site")
SITE = (os.environ.get("SITE_URL") or "https://silversky.ir/dragonfly/").rstrip("/") + "/"
BASE_PATH = urllib.parse.urlsplit(SITE).path.rstrip("/") + "/"
REPO = "https://github.com/hamedhdd/dragonfly"
DOWNLOAD = REPO + "/releases/latest"

PLATFORMS = ["windows", "mac", "linux", "android", "ios"]
PLATFORM_NAMES = {"windows": "Windows", "mac": "macOS", "linux": "Linux", "android": "Android", "ios": "iOS"}
STATIC = ["style.css", "icon.svg", "icon.png", "og.png", "og-fa.png", "og-fr.png", "audio", "share.js"]

# Live meeting audio demo (copied from Resources/sample/sample.m4a at build time).
SAMPLE_EN = ("audio/meeting-en.m4a", 8.8, [(0, 0.25, 2.34), (1, 2.56, 6.97), (0, 7.17, 8.45)])
SPEAK_AUDIO = "audio/speak-en.m4a"

# (code, path prefix); English is the default root language.
LANGS = [("en", ""), ("fa", "fa/"), ("fr", "fr/")]
FONT_BASE = (
    "https://fonts.googleapis.com/css2?family=Instrument+Sans:wght@400;500;600"
    "&amp;family=JetBrains+Mono:wght@400;500"
)
FONT_EXTRA = {"fa": "&amp;family=Vazirmatn:wght@400;500;600"}
KINDS = [("new", "Added"), ("improved", "Improved"), ("changed", "Changed"), ("fixed", "Fixed")]

e = html.escape


def read(name):
    with open(os.path.join(SRC, name), encoding="utf-8") as f:
        return f.read()


def write(rel, text):
    path = os.path.join(OUT, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def strings():
    """Loads site/i18n/<lang>.json and ensures every language defines identical keys."""
    out = {}
    for code, _ in LANGS:
        with open(os.path.join(SRC, "i18n", code + ".json"), encoding="utf-8") as f:
            out[code] = json.load(f)
    keys = set(out[LANGS[0][0]])
    for code, t in out.items():
        if set(t) != keys:
            sys.exit(
                f"site.py: i18n/{code}.json differs: missing {sorted(keys - set(t))}, "
                f"extra {sorted(set(t) - keys)}"
            )
    return out


def translate(text, t):
    """Fills {{t.key}} tokens from the language dictionary (HTML allowed; bare & escaped)."""
    def value(m):
        v = t.get(m.group(1))
        if not isinstance(v, str):
            sys.exit(f"site.py: no string for t.{m.group(1)}")
        return v.replace("&", "&amp;").replace("&amp;amp;", "&amp;")
    return re.sub(r"\{\{t\.([a-z0-9_]+)\}\}", value, text)


def fill(text, values):
    for k, v in values.items():
        text = text.replace("{{" + k + "}}", v)
    if "{{" in text:
        sys.exit("site.py: unfilled placeholder near: " + text[text.index("{{"):][:40])
    return text


def fmt_date(d):
    dt = datetime.strptime(d, "%Y-%m-%d")
    return dt.strftime("%b %d, %Y")


def anchor(version):
    return "v" + version.replace(".", "-")


def rev():
    try:
        return subprocess.check_output(["git", "rev-parse", "--short=12", "HEAD"], cwd=ROOT_DIR, text=True).strip()
    except Exception:
        return "dev"


def download_cards(t, latest_version):
    arrow = (
        '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" '
        'stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'
        '<path d="M12 4v12"/><path d="M6 11l6 6 6-6"/><path d="M5 20h14"/></svg>'
    )
    cards = []
    for p in PLATFORMS:
        if p == "windows":
            acts = (
                f'<div class="acts">'
                f'<a class="btn btn-accent" href="{DOWNLOAD}">{arrow}{t["dlp_windows_btn"]}</a>'
                f'<a class="btn btn-light" href="{DOWNLOAD}">{t["dlp_windows_zip"]}</a>'
                f'</div>'
                f'<code class="cmd">Dragonfly-{latest_version}-Windows-x64.exe · Dragonfly-{latest_version}-Windows-x64.zip</code>'
            )
            ver = f'<span class="dlver">{t["version"]} {latest_version}</span>'
        elif p == "linux":
            acts = (
                f'<div class="acts"><a class="btn btn-dark" href="{DOWNLOAD}">{arrow}{t["dlp_linux_btn"]}</a></div>'
                f'<code class="cmd">tar xzf Dragonfly-{latest_version}-Linux.tar.gz &amp;&amp; dragonfly-linux/install.sh</code>'
            )
            ver = f'<span class="dlver">{t["version"]} {latest_version}</span>'
        elif p == "ios":
            acts = f'<div class="acts"><a class="btn btn-light" href="{REPO}/blob/main/docs/ios-plan.md">{t["dlp_ios_btn"]}</a></div>'
            ver = '<span class="dlver">iOS / iPadOS 26</span>'
        else:
            acts = f'<div class="acts"><a class="btn btn-dark" href="{DOWNLOAD}">{arrow}{t["dlp_" + p + "_btn"]}</a></div>'
            ver = f'<span class="dlver">{t["version"]} {latest_version}</span>'
        cards.append(
            f'<section class="card dlcard" id="{p}" data-platform="{p}">'
            f'<div class="dlhead"><h2>{PLATFORM_NAMES[p]}</h2>'
            f'<span class="yours" hidden>{t["dlp_yours"]}</span></div>'
            f'<p class="sys">{t["dlp_" + p + "_sys"]}</p>'
            f'{acts}'
            f'<p class="note">{t["dlp_" + p + "_note"]}</p>'
            f'{ver}</section>'
        )
    return "".join(cards)


def compare_table(t):
    head = "".join(f'<th scope="col">{PLATFORM_NAMES[p]}</th>' for p in PLATFORMS)
    rows = "".join(
        f'<tr><th scope="row">{e(row[0])}</th>' + "".join(f"<td>{e(c)}</td>" for c in row[1:]) + "</tr>"
        for row in t["cmp_rows"]
    )
    return f'<table class="cmp"><thead><tr><td></td>{head}</tr></thead><tbody>{rows}</tbody></table>'


def release_html(r, latest_released):
    date = f'<time datetime="{r["date"]}">{fmt_date(r["date"])}</time>' if r["date"] else "<span>Upcoming</span>"
    badge = '<span class="new">Latest</span>' if r["version"] == latest_released else ""
    img = ""
    if r.get("image"):
        img = f'<img src="../{e(r["image"]["src"])}" alt="{e(r["image"]["alt"])}" loading="lazy">'
    groups = []
    for kind, name in KINDS:
        items = [i for i in r["items"] if i["kind"] == kind]
        if items:
            lis = "".join(
                f'<li data-platforms="{" ".join(i["platforms"])}"><strong>{e(i["title"])}</strong>{e(i["text"])}</li>'
                for i in items
            )
            groups.append(f'<div class="group" data-kind="{kind}"><h3><i></i>{name}</h3><ul>{lis}</ul></div>')
    a = anchor(r["version"])
    dl = (
        f'<a class="btn btn-dark" href="{REPO}/releases/tag/v{r["version"]}">Download {r["version"]}</a>'
        if r["date"] else ""
    )
    return (
        f'<article class="card release" id="{a}">'
        f'<div class="line"><span class="ver">{r["version"]}</span>{date}{badge}'
        f'<a class="perma" href="#{a}" aria-label="Permalink for {r["version"]}">#</a></div>'
        f'<h2>{r["version"]} — {e(r["title"])}</h2><p>{e(r["summary"])}</p>{img}{"".join(groups)}'
        f'<div class="acts">{dl}<a class="btn btn-light" href="{DOWNLOAD}">GitHub Releases</a></div></article>'
    )


def main():
    with open(os.path.join(SRC, "changelog.json"), encoding="utf-8") as f:
        log = json.load(f)
    released = [r for r in log if r["date"]]
    if not released:
        sys.exit("site.py: changelog.json has no released version")
    latest = released[0]
    for r in log:
        for i in r["items"]:
            if not set(i.get("platforms") or ()) <= set(PLATFORMS) or not i.get("platforms"):
                sys.exit(f"site.py: changelog.json {r['version']} '{i['title']}': invalid platforms")

    common = {
        "SITE": SITE,
        "REPO": REPO,
        "DOWNLOAD": DOWNLOAD,
        "VERSION": latest["version"],
        "REV": rev(),
    }

    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)
    for name in STATIC:
        src = os.path.join(SRC, name)
        if os.path.isdir(src):
            shutil.copytree(src, os.path.join(OUT, name))
        elif os.path.exists(src):
            shutil.copy2(src, OUT)

    sample_src = os.path.join(ROOT_DIR, "Resources", "sample", "sample.m4a")
    if os.path.exists(sample_src):
        os.makedirs(os.path.join(OUT, "audio"), exist_ok=True)
        shutil.copy2(sample_src, os.path.join(OUT, SAMPLE_EN[0]))

    tr = strings()
    urls = []

    def page(template, code, rel, extra, alternates=True, current=None, shell=False):
        t = tr[code]
        prefix = dict(LANGS)[code]
        depth = rel.count("/")
        root = BASE_PATH if shell else "../" * depth
        kind = rel[len(prefix):]
        langs = LANGS if alternates else [(code, prefix)]
        alts = {c: root + p + kind for c, p in langs}
        links = "".join(
            f'<a href="{alts[c]}" hreflang="{tr[c]["html_lang"]}" lang="{tr[c]["html_lang"]}"'
            + (' aria-current="true"' if c == code else "")
            + f'><span class="tick" aria-hidden="true"></span>{e(tr[c]["lang_name"])}</a>'
            for c, _ in langs
        )
        foot_links = " · ".join(
            (
                f'<b>{e(tr[c]["lang_name"])}</b>'
                if c == code
                else f'<a href="{alts[c]}" hreflang="{tr[c]["html_lang"]}" lang="{tr[c]["html_lang"]}">{e(tr[c]["lang_name"])}</a>'
            )
            for c, _ in langs
        )
        hreflang = "\n".join(
            f'<link rel="alternate" hreflang="{tr[c]["html_lang"]}" href="{SITE}{p}{kind}">' for c, p in langs
        )
        if alternates:
            hreflang += f'\n<link rel="alternate" hreflang="x-default" href="{SITE}{kind}">'

        dl_json = {p: {"url": DOWNLOAD, "label": t["dl_" + p]} for p in PLATFORMS}
        og_file = "og.png" if code == "en" else f"og-{code}.png"
        if not os.path.exists(os.path.join(SRC, og_file)):
            og_file = "og.png"

        v = dict(
            common,
            ROOT=root,
            HOME=root + prefix,
            LANG=code,
            DOWNLOAD_PAGE=root + prefix + "download/",
            DL_JSON=json.dumps(dl_json, ensure_ascii=False),
            DOWNLOAD_CURRENT=' aria-current="page"' if current == "download" else "",
            OG_IMAGE=SITE + og_file,
            CHANGELOG=root + "changelog/",
            START_CURRENT=' aria-current="page"' if current == "start" else "",
            CANONICAL=SITE + rel,
            HREFLANG=hreflang,
            LANG_LINKS=links,
            LANG_LINKS_FOOT=foot_links,
            ALTS_JSON=json.dumps(alts),
            FONTS=FONT_BASE + FONT_EXTRA.get(code, "") + "&amp;display=swap",
            SCENES="".join(f"<span>{e(x)}</span>" for x in t["scenes"]),
            SEND_JSON=json.dumps(
                {"title": "Dragonfly", "copied": t["send_copied"], "prompt": t["send_prompt"]},
                ensure_ascii=False,
            ),
        )
        v["HEADER"] = fill(translate(read("header.html"), t), v)
        v["FOOTER"] = fill(translate(read("footer.html"), t), v)
        if shell:
            for k in ("HEADER", "FOOTER"):
                v[k] = re.sub(r"<script>.*?</script>\n?", "", v[k], flags=re.S)
        v.update(extra)
        write(rel + "index.html", fill(translate(read(template), t), v))
        if not shell:
            urls.append(SITE + rel)

    today = datetime.now(timezone.utc).strftime("%Y-%m-%d")
    for code, prefix in LANGS:
        t = tr[code]
        apps = "".join(f"<li>{e(a)}</li>" for a in t["apps"])
        cards = []
        for r in log[:2]:
            when = fmt_date(r["date"]) if r["date"] else t["upcoming"]
            cl_prefix = "../" * prefix.count("/")
            cards.append(
                f'<a class="card ucard" href="{cl_prefix}changelog/#{anchor(r["version"])}">'
                f'<span class="when"><span class="ver">{r["version"]}</span>{when}</span>'
                f'<strong>{e(r["title"])}</strong><span class="d">{e(r["summary"])}</span></a>'
            )
        latest_section = (
            '  <section class="wrap section" aria-labelledby="latest-t">\n'
            f'    <div class="section-head"><h2 id="latest-t">{t["latest_h"]}</h2>'
            f'<a href="{"../" * prefix.count("/")}changelog/">{t["latest_all"]}</a></div>\n'
            f'    <div class="latest-grid">{"".join(cards)}</div>\n  </section>'
        )

        app_ld = {
            "@context": "https://schema.org",
            "@type": "SoftwareApplication",
            "name": "Dragonfly",
            "inLanguage": t["html_lang"],
            "description": t["ld_desc"],
            "applicationCategory": "BusinessApplication",
            "operatingSystem": ["Windows 10", "macOS 14.4", "Ubuntu 22.04", "Android 10", "iOS 26"],
            "softwareVersion": latest["version"],
            "url": SITE + prefix,
            "downloadUrl": DOWNLOAD,
            "image": SITE + "icon.png",
            "license": "https://www.apache.org/licenses/LICENSE-2.0",
            "isAccessibleForFree": True,
            "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
            "releaseNotes": SITE + "changelog/",
            "codeRepository": REPO,
        }

        def road(items):
            return "".join(f"<li><b>{e(h)}</b><span>{e(p)}</span></li>" for h, p in items)

        faq = "".join(
            f'<details class="card"{" open" if i == 0 else ""} id="faq-{i + 1}">'
            f'<summary>{e(q)}<i aria-hidden="true"></i></summary><p>{e(a)}</p></details>'
            for i, (q, a) in enumerate(t["faq"])
        )
        faq_ld = {
            "@context": "https://schema.org",
            "@type": "FAQPage",
            "inLanguage": t["html_lang"],
            "mainEntity": [
                {"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}}
                for q, a in t["faq"]
            ],
        }
        src, length, turns = SAMPLE_EN
        rel_root = "../" * prefix.count("/")
        sample = {"src": rel_root + src + "?v=" + common["REV"], "len": length, "turns": turns}
        page(
            "index.html",
            code,
            prefix,
            {
                "SAMPLE_JSON": json.dumps(sample),
                "SPEAK_JSON": json.dumps({"src": rel_root + SPEAK_AUDIO + "?v=" + common["REV"]}),
                "SAMPLE_LEN": f"0:{round(length):02d}",
                "APPS": apps,
                "LATEST_SECTION": latest_section,
                "ROAD_NEXT": road(t["road_items"]),
                "ROAD_LATER": road(t["road_later_items"]),
                "REQS": "".join(f"<div><dt>{e(k)}</dt><dd>{e(val)}</dd></div>" for k, val in t["reqs"]),
                "FAQ": faq,
                "FAQLD": json.dumps(faq_ld, ensure_ascii=False).replace("</", "<\\/"),
                "JSONLD": json.dumps(app_ld, ensure_ascii=False).replace("</", "<\\/"),
            },
        )

        # Downloads
        page(
            "download.html",
            code,
            prefix + "download/",
            {"CARDS": download_cards(t, latest["version"]), "CMP": compare_table(t)},
            current="download",
        )

        # Setup guide
        howto = {
            "@context": "https://schema.org",
            "@type": "HowTo",
            "name": t["start_h1"],
            "inLanguage": t["html_lang"],
            "description": t["start_desc"],
            "totalTime": "PT3M",
            "step": [
                {"@type": "HowToStep", "position": i + 1, "name": t[k]}
                for i, k in enumerate(["s1_h", "s2_h", "s3_h"])
            ],
        }
        page(
            "start.html",
            code,
            prefix + "start/",
            {"JSONLD": json.dumps(howto, ensure_ascii=False).replace("</", "<\\/")},
            current="start",
        )

        # Share viewer shell
        share_text = {k[len("share_js_"):]: t[k] for k in t if k.startswith("share_js_")}
        page(
            "share.html",
            code,
            prefix + "share/",
            {"SHARE_TEXT": json.dumps(share_text, ensure_ascii=False).replace("</", "<\\/")},
            alternates=False,
            shell=True,
        )

    # English Changelog page
    counts = {k: sum(1 for r in log for i in r["items"] if i["kind"] == k) for k, _ in KINDS}
    filters = f'<button type="button" data-kind="all" aria-pressed="true">All<span>{sum(counts.values())}</span></button>'
    filters += "".join(
        f'<button type="button" data-kind="{k}" aria-pressed="false">{n}<span>{counts[k]}</span></button>'
        for k, n in KINDS if counts[k] > 0
    )
    pcounts = {p: sum(1 for r in log for i in r["items"] if p in i["platforms"]) for p in PLATFORMS}
    pfilters = '<button type="button" data-platform="all" aria-pressed="true">All platforms</button>'
    pfilters += "".join(
        f'<button type="button" data-platform="{p}" aria-pressed="false">{PLATFORM_NAMES[p]}<span>{pcounts[p]}</span></button>'
        for p in PLATFORMS
    )
    versions = "".join(
        f'<a href="#{anchor(r["version"])}"><b>{r["version"]}</b><span>{r["date"] or "Upcoming"}</span></a>'
        for r in log
    )
    crumbs_ld = {
        "@context": "https://schema.org",
        "@type": "BreadcrumbList",
        "itemListElement": [
            {"@type": "ListItem", "position": 1, "name": "Dragonfly", "item": SITE},
            {"@type": "ListItem", "position": 2, "name": "Changelog", "item": SITE + "changelog/"},
        ],
    }
    page(
        "changelog.html",
        "en",
        "changelog/",
        {
            "LATEST_VERSION": latest["version"],
            "LATEST_TITLE": e(latest["title"]),
            "FILTERS": filters,
            "PFILTERS": pfilters,
            "VERSIONS": versions,
            "RELEASES": "".join(release_html(r, latest["version"]) for r in log),
            "JSONLD": json.dumps(crumbs_ld, ensure_ascii=False),
        },
        alternates=False,
        current="changelog",
    )

    # Atom feed
    entries = []
    for r in released:
        body = "".join(f"<li><strong>{e(i['title'])}</strong> {e(i['text'])}</li>" for i in r["items"])
        entries.append(
            f"<entry><title>{r['version']} — {e(r['title'])}</title>"
            f"<id>{SITE}changelog/#{anchor(r['version'])}</id>"
            f'<link href="{SITE}changelog/#{anchor(r["version"])}"/>'
            f"<updated>{r['date']}T00:00:00Z</updated>"
            f"<summary>{e(r['summary'])}</summary>"
            f'<content type="html">{e("<p>" + e(r["summary"]) + "</p><ul>" + body + "</ul>")}</content></entry>'
        )
    write(
        "feed.xml",
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<feed xmlns="http://www.w3.org/2005/Atom" xml:lang="en">'
        f"<title>Dragonfly Changelog</title><id>{SITE}changelog/</id>"
        f'<link href="{SITE}changelog/"/><link rel="self" href="{SITE}feed.xml"/>'
        f'<updated>{latest["date"]}T00:00:00Z</updated><author><name>Dragonfly</name><uri>{REPO}</uri></author>'
        + "".join(entries)
        + "</feed>\n",
    )

    write(
        "sitemap.xml",
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">'
        + "".join(f"<url><loc>{u}</loc><lastmod>{today}</lastmod></url>" for u in urls)
        + "</urlset>\n",
    )
    write("robots.txt", f"User-agent: *\nAllow: /\nSitemap: {SITE}sitemap.xml\n")
    print("site.py: wrote", os.path.relpath(OUT, ROOT_DIR), "for", SITE)


if __name__ == "__main__":
    main()
