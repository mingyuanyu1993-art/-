import { prompt } from "@grok/agent-sdk";
import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { searchReplyTemplates } from "../lib/templates.js";

export default defineTool({
  description: prompt`
    Look up brand-approved reply templates by customer intent or keywords.
    When a template matches, draft the customer-facing reply from it:
    you may lightly rephrase for the platform tone, but mustKeep meaning
    must not change (no new promises, no dropped conditions, no number changes).
  `,
  effect: "read",
  inputSchema: z.object({
    query: z.string().min(1).describe("Intent, template id, or customer keywords"),
    limit: z.number().int().min(1).max(5).optional(),
  }),
  async execute({ query, limit }) {
    const matches = searchReplyTemplates(query, limit ?? 3).map((entry) => ({
      id: entry.id,
      intent: entry.intent,
      template: entry.template,
      mustKeep: entry.mustKeep,
      rewriteRule:
        "可微调口语和语序以贴合平台；mustKeep 中的事实、条件、时效、责任划分不得增删改。",
    }));
    return { matches, count: matches.length };
  },
});
