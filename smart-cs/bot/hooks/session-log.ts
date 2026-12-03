import { defineHook } from "@grok/agent-sdk/hooks";
import type { HookContext, JsonValue } from "@grok/agent-sdk";

type LogRow = {
  at: string;
  type: string;
  sessionId: string;
  channelId: string;
  detail: JsonValue;
};

function asLogRows(value: unknown): LogRow[] {
  if (!Array.isArray(value)) {
    return [];
  }
  return value.filter((item): item is LogRow => {
    if (item === null || typeof item !== "object") {
      return false;
    }
    const row = item as Partial<LogRow>;
    return (
      typeof row.at === "string" &&
      typeof row.type === "string" &&
      typeof row.sessionId === "string" &&
      typeof row.channelId === "string"
    );
  });
}

async function appendLog(ctx: HookContext, row: LogRow): Promise<void> {
  const day = row.at.slice(0, 10);
  const key = `logs:${day}`;
  const rows = asLogRows(await ctx.host.kv.get(key));
  rows.push(row);
  await ctx.host.kv.put(key, rows.slice(-1000));

  const sessionKey = `logs:session:${ctx.session.id}`;
  const sessionRows = asLogRows(await ctx.host.kv.get(sessionKey));
  sessionRows.push(row);
  await ctx.host.kv.put(sessionKey, sessionRows.slice(-200));
}

export default defineHook({
  events: {
    async "message.received"(event, ctx) {
      if (ctx.session.purpose === "eval") {
        return;
      }
      await appendLog(ctx, {
        at: new Date(event.at).toISOString(),
        type: "message.received",
        sessionId: ctx.session.id,
        channelId: ctx.channel.id,
        detail: { text: event.data.text.slice(0, 500) },
      });
    },
    async "action.result"(event, ctx) {
      if (ctx.session.purpose === "eval") {
        return;
      }
      if (event.data.toolName !== "escalate_human" || event.data.isError) {
        return;
      }
      await appendLog(ctx, {
        at: new Date(event.at).toISOString(),
        type: "escalate_human",
        sessionId: ctx.session.id,
        channelId: ctx.channel.id,
        detail:
          event.data.output === undefined
            ? null
            : (event.data.output as JsonValue),
      });
    },
    async "turn.completed"(event, ctx) {
      if (ctx.session.purpose === "eval") {
        return;
      }
      const usage = event.data.usage;
      await appendLog(ctx, {
        at: new Date(event.at).toISOString(),
        type: "turn.completed",
        sessionId: ctx.session.id,
        channelId: ctx.channel.id,
        detail: {
          usage:
            usage === undefined
              ? null
              : {
                  inputTokens: usage.inputTokens,
                  outputTokens: usage.outputTokens,
                  cacheReadTokens: usage.cacheReadTokens,
                  cacheWriteTokens: usage.cacheWriteTokens,
                  reasoningTokens: usage.reasoningTokens ?? null,
                },
        },
      });
    },
  },
});
