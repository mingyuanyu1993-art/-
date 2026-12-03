import { prompt } from "@grok/agent-sdk";
import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { searchFaq } from "../lib/faq.js";

export default defineTool({
  description: prompt`
    Look up seeded FAQ answers for shipping, returns, payment, account, or product questions.
    Call this before inventing policy. Returns matching entries or an empty list.
  `,
  effect: "read",
  inputSchema: z.object({
    query: z.string().min(1).describe("Customer question or keywords"),
    limit: z.number().int().min(1).max(5).optional(),
  }),
  async execute({ query, limit }) {
    const matches = searchFaq(query, limit ?? 3).map((entry) => ({
      id: entry.id,
      category: entry.category,
      question: entry.question,
      answer: entry.answer,
    }));
    return { matches, count: matches.length };
  },
});
