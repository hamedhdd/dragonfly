// Runs live automated review on saved Dragonfly session JSON files to inspect scores:
//   GEMINI_API_KEY=... node server/test/review-live.mjs <session.json>...
// Also supports ZENMUX_API_KEY, OPENROUTER_API_KEY, or PARSPACK_API_KEY.
// Not part of the offline unit test suite.
import { readFileSync } from "node:fs";
import { review } from "../src/review.js";

const env = {
  ZENMUX_API_KEY: process.env.ZENMUX_API_KEY || process.env.ZENMUX_DRAGONFLY_API_KEY,
  GEMINI_API_KEY: process.env.GEMINI_API_KEY,
  OPENROUTER_API_KEY: process.env.OPENROUTER_API_KEY,
  PARSPACK_API_KEY: process.env.PARSPACK_API_KEY,
};
for (const file of process.argv.slice(2)) {
  const s = JSON.parse(readFileSync(file, "utf8"));
  const n = s.notes;
  const doc = {
    v: 1, title: s.title, startedAt: s.startedAt, duration: 0, langs: [], hidden: 0,
    lines: s.lines.map((l) => ({ t: l.t, who: l.speaker === "me" ? "me" : "them", src: l.src, dst: l.dst ?? null })),
    notes: n ? { summary: n.summary || "", topics: n.topics || [], conclusions: n.conclusions || [], todos: n.todos || [], terms: n.terms || [] } : null,
  };
  const t = Date.now();
  const r = await review(env, doc);
  console.log(file.split("/").slice(-2, -1)[0], `${Date.now() - t} ms`, r.blocked ? "BLOCKED" : "ok", JSON.stringify(r.max), JSON.stringify(r.hits));
}
