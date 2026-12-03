import { prompt } from "@grok/agent-sdk";
import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { newTicketId, type TicketRecord } from "../lib/tickets.js";

function asTicket(value: unknown): TicketRecord | undefined {
  if (value === null || typeof value !== "object") {
    return undefined;
  }
  const row = value as Partial<TicketRecord>;
  if (
    typeof row.id !== "string" ||
    typeof row.subject !== "string" ||
    typeof row.detail !== "string" ||
    typeof row.platform !== "string" ||
    typeof row.customerId !== "string" ||
    typeof row.createdAt !== "string"
  ) {
    return undefined;
  }
  return {
    id: row.id,
    subject: row.subject,
    detail: row.detail,
    platform: row.platform,
    customerId: row.customerId,
    priority: row.priority ?? "normal",
    status: row.status ?? "open",
    createdAt: row.createdAt,
  };
}

function asStringList(value: unknown): string[] {
  if (!Array.isArray(value)) {
    return [];
  }
  return value.filter((item): item is string => typeof item === "string");
}

export default defineTool({
  description: prompt`
    Create a follow-up support ticket when FAQ is not enough or the customer needs tracking.
    Idempotent for the same subject+customer+platform within a short window via host kv.
  `,
  effect: "idempotent",
  inputSchema: z.object({
    subject: z.string().min(1).max(200),
    detail: z.string().min(1).max(4000),
    platform: z.string().min(1).max(64),
    customerId: z.string().min(1).max(128),
    priority: z.enum(["low", "normal", "high", "urgent"]).optional(),
  }),
  async execute(input, ctx) {
    const priority = input.priority ?? "normal";
    const dedupeKey = `ticket:dedupe:${input.platform}:${input.customerId}:${input.subject}`;
    const existing = asTicket(await ctx.host.kv.get(dedupeKey));
    if (existing) {
      return { ticket: existing, created: false };
    }

    const ticket: TicketRecord = {
      id: newTicketId(),
      subject: input.subject,
      detail: input.detail,
      platform: input.platform,
      customerId: input.customerId,
      priority,
      status: "open",
      createdAt: new Date().toISOString(),
    };

    await ctx.host.kv.put(`ticket:${ticket.id}`, ticket);
    await ctx.host.kv.put(dedupeKey, ticket);

    const index = asStringList(await ctx.host.kv.get("tickets:index"));
    index.unshift(ticket.id);
    await ctx.host.kv.put("tickets:index", index.slice(0, 500));

    return { ticket, created: true };
  },
});
