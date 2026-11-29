#!/usr/bin/env python3
"""Rewrites new release copy cleanly in English/localized languages using Gemini or ZenMux, then checks invariants.

scripts/polish-copy.py changelog [x.y.z]   # one site/changelog.json entry
"""
import json
import os
import re
import sys
import urllib.request

MODEL = "google/gemini-3.5-flash-lite"
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

STYLE = """Style: clear, direct, concise product prose focused on user benefit and real requirements.
Constraints:
- Do not invent features, numbers, platforms, or promises.
- Keep quoted UI strings and inline code ticks exact.
- Keep product names verbatim: Dragonfly, Google Gemini, ParsPack AI Studio, BlackHole, VB-Cable, OpenRouter, ZenMux."""

QUOTE = re.compile(r'"[^"]*"|`[^`]*`')


def chat(system, prompt):
    body = json.dumps({"model": MODEL, "temperature": 0.4, "max_tokens": 16000, "messages": [
        {"role": "system", "content": system}, {"role": "user", "content": prompt}]}).encode()
    req = urllib.request.Request("https://zenmux.ai/api/v1/chat/completions", body, {
        "Authorization": "Bearer " + os.environ["ZENMUX_API_KEY"], "Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=600) as r:
        out = json.load(r)["choices"][0]["message"]["content"].strip()
    m = re.match(r"^```[a-zA-Z]*\n(.*)\n```$", out, re.S)
    return m.group(1) if m else out


def changelog(version=None):
    path = os.path.join(ROOT, "site/changelog.json")
    data = json.load(open(path, encoding="utf-8"))
    entry = next((v for v in data if (v["version"] == version if version else not v.get("date"))), None)
    if not entry:
        sys.exit("polish-copy: no such changelog entry")
    src = {"title": entry["title"], "summary": entry["summary"],
           "items": [{"title": i["title"], "text": i["text"]} for i in entry["items"]]}
    system = "You edit release changelog entries for Dragonfly (real-time subtitles, meeting notes & interpreting).\n" + STYLE + "\nReturn matching JSON only."
    for _ in range(3):
        try:
            out = json.loads(chat(system, json.dumps(src, ensure_ascii=False, indent=1)))
        except ValueError:
            continue
        ok = (set(out) == {"title", "summary", "items"} and out["title"].strip() and out["summary"].strip()
              and len(out["items"]) == len(src["items"])
              and all(set(o) == {"title", "text"} and o["title"].strip() and bool(o["text"].strip()) == bool(s["text"].strip())
                      for o, s in zip(out["items"], src["items"])))
        if ok:
            break
    else:
        sys.exit("polish-copy: model output changed structure; nothing written")
    entry["title"], entry["summary"] = out["title"], out["summary"]
    for i, o in zip(entry["items"], out["items"]):
        i["title"], i["text"] = o["title"], o["text"]
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"polished {entry['version']}: {len(entry['items'])} items")


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] != "changelog":
        sys.exit(__doc__)
    changelog(*sys.argv[2:3])
