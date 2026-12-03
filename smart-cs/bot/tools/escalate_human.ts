import { prompt } from "@grok/agent-sdk";
import { defineTool } from "@grok/agent-sdk/tools";
import * as z from "zod/v4";
import { newEscalateId, type EscalateRecord, type TicketRecord } from "../lib/tickets.js";

function asTicket(value: unknown): TicketRecord | undefined {
  if (value === null || typeof value !== "object") {
    return undefined;
  }
  const row = value as Partial<TicketRecord>;
  if (typeof row.id !== "string") {
    return undefined;
  }
  return {
    id: row.id,
    subject: typeof row.subject === "string" ? row.subject : "",
    detail: typeof row.detail === "string" ? row.detail : "",
    platform: typeof row.platform === "string" ? row.platform : "",
    customerId: typeof row.customerId === "string" ? row.customerId : "",
    priority: row.priority ?? "normal",
    status: row.status ?? "open",
    createdAt: typeof row.createdAt === "string" ? row.createdAt : new Date().toISOString(),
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
    Escalate to a human teammate when the customer asks for a person, money is disputed,
    or you lack a reliable answer. Marks an optional ticket as escalated.
  `,
  effect: "write",
  inputSchema: z.object({
    reason: z.string().min(1).max(1000),
    platform: z.string().min(1).max(64),
    customerId: z.string().min(1).max(128),
    ticketId: z.string().optional(),
  }),
  async execute(input, ctx) {
    const record: EscalateRecord = {
      id: newEscalateId(),
      reason: input.reason,
      platform: input.platform,
      customerId: input.customerId,
      ticketId: input.ticketId,
      createdAt: new Date().toISOString(),
    };

    await ctx.host.kv.put(`escalate:${record.id}`, record);

    const escIndex = asStringList(await ctx.host.kv.get("escalations:index"));
    escIndex.unshift(record.id);
    await ctx.host.kv.put("escalations:index", escIndex.slice(0, 500));

    if (input.ticketId) {
      const ticket = asTicket(await ctx.host.kv.get(`ticket:${input.ticketId}`));
      if (ticket) {
        const updated: TicketRecord = { ...ticket, status: "escalated" };
        await ctx.host.kv.put(`ticket:${input.ticketId}`, updated);
      }
    }

    return { escalation: record, handedOff: true };
  },
});
