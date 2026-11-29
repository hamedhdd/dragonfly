// GET /s/:id: the Dragonfly share viewer page. Uses one static HTML shell per language
// (site/share.html, built by scripts/site.py); share.js fetches and renders the document client-side.
// Here only the <head> metadata is rewritten for link previews: an open share's title and metadata,
// never its content unless the sharer opted into summaryInPreview.
import { visible } from "./shares.js";
import { SECURITY } from "./util.js";

const LANGS = { en: "", fa: "fa/", fr: "fr/" };
const WORDS = {
  en: { brand: "Dragonfly", min: (n) => `${n} min`, made: "Bilingual meeting notes by Dragonfly." },
  fa: { brand: "Dragonfly", min: (n) => `${n} دقیقه`, made: "یادداشت‌های دوزبانه جلسه ساخته شده با Dragonfly." },
  fr: { brand: "Dragonfly", min: (n) => `${n} min`, made: "Notes de réunion bilingues par Dragonfly." },
};
const LANG_NAMES = {
  en: "English",
  fa: "فارسی",
  fr: "Français",
  de: "Deutsch",
  es: "Español",
  it: "Italiano",
  pt: "Português",
  ru: "Русский",
  ar: "العربية",
  tr: "Türkçe",
  nl: "Nederlands",
  pl: "Polski",
  sv: "Svenska",
  th: "ไทย",
  vi: "Tiếng Việt",
  id: "Bahasa Indonesia",
  hi: "हिन्दी",
  ur: "اردو",
  ja: "Japanese",
  ko: "Korean",
  zh: "Chinese",
};

export function pickLang(request) {
  const url = new URL(request.url);
  const asked = url.searchParams.get("lang");
  if (asked && asked in LANGS) return asked;
  for (const part of (request.headers.get("Accept-Language") || "").split(",")) {
    const c = part.trim().slice(0, 2).toLowerCase();
    if (c in LANGS) return c;
  }
  return "en";
}

// Strict CSP: only share.js runs on this page, and document content is inserted with textContent only.
const CSP = "default-src 'none'; script-src 'self'; style-src 'self' https://fonts.googleapis.com; font-src https://fonts.gstatic.com; img-src 'self' data:; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'";

export async function page(request, env, id) {
  const lang = pickLang(request);
  const shell = await env.ASSETS.fetch(new URL(`/${LANGS[lang]}share/`, request.url));
  const v = await visible(env, id);
  const status = v.row ? 200 : v.status;
  const headers = new Headers({
    "Content-Type": "text/html; charset=utf-8",
    "Cache-Control": "private, no-store",
    "Content-Security-Policy": CSP,
    ...SECURITY,
  });
  let out = new HTMLRewriter();
  const url = new URL(request.url).origin + "/s/" + id;
  out = out.on('meta[property="og:url"]', { element: (e) => e.setAttribute("content", url) });
  if (v.row && v.row.mode === "open") {
    const w = WORDS[lang];
    const title = `${v.row.title} · ${w.brand}`;
    const langs = (v.row.langs || "").split(",").filter(Boolean).map((c) => LANG_NAMES[c] || c).join(" → ");
    const desc = v.row.og_desc || [w.min(Math.max(1, Math.round(v.row.duration / 60))), langs, w.made].filter(Boolean).join(" · ");
    out = out
      .on("title", { element: (e) => e.setInnerContent(title) })
      .on('meta[property="og:title"]', { element: (e) => e.setAttribute("content", title) })
      .on('meta[name="twitter:title"]', { element: (e) => e.setAttribute("content", title) })
      .on('meta[property="og:description"]', { element: (e) => e.setAttribute("content", desc) })
      .on('meta[name="twitter:description"]', { element: (e) => e.setAttribute("content", desc) })
      .on('meta[name="description"]', { element: (e) => e.setAttribute("content", desc) });
  }
  return out.transform(new Response(shell.body, { status, headers }));
}
