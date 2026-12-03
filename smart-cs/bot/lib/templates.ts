import { readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

export type ReplyTemplate = {
  id: string;
  intent: string;
  keywords: string[];
  template: string;
  /** Facts / commitments that must survive any rewrite. */
  mustKeep: string[];
};

const templatesPath = join(dirname(fileURLToPath(import.meta.url)), "reply-templates.json");

let cached: ReplyTemplate[] | undefined;

export function loadReplyTemplates(): ReplyTemplate[] {
  if (cached) {
    return cached;
  }
  const raw = JSON.parse(readFileSync(templatesPath, "utf8")) as ReplyTemplate[];
  cached = raw;
  return raw;
}

/** Test helper / hot-reload in long-lived processes after file edits. */
export function clearReplyTemplateCache(): void {
  cached = undefined;
}

export function searchReplyTemplates(query: string, limit = 3): ReplyTemplate[] {
  const q = query.trim().toLowerCase();
  if (q.length === 0) {
    return [];
  }
  const scored = loadReplyTemplates()
    .map((entry) => {
      let score = 0;
      if (entry.id.toLowerCase() === q || entry.intent.toLowerCase() === q) {
        score += 5;
      }
      for (const kw of entry.keywords) {
        if (q.includes(kw.toLowerCase())) {
          score += 2;
        }
      }
      if (entry.template.toLowerCase().includes(q)) {
        score += 1;
      }
      return { entry, score };
    })
    .filter((row) => row.score > 0)
    .sort((a, b) => b.score - a.score);

  return scored.slice(0, limit).map((row) => row.entry);
}
