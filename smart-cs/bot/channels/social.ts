import {
  bearerAuth,
  defineChannel,
  localDevStrict,
  POST,
} from "@grok/agent-sdk/channels";
import * as z from "zod/v4";

type SocialState = {
  platform: string;
  threadId: string;
  customerId: string;
  replyTo?: string;
};

const bodySchema = z.object({
  platform: z
    .enum([
      "wechat",
      "qq",
      "douyin",
      "kuaishou",
      "xiaohongshu",
      "overseas",
      "other",
    ])
    .describe("Inbound social surface"),
  threadId: z.string().min(1).max(256),
  customerId: z.string().min(1).max(128),
  message: z.string().min(1).max(8000),
  replyTo: z.string().max(512).optional(),
  locale: z.string().max(32).optional(),
});

const bearer = process.env.SMART_CS_WEBHOOK_BEARER;

export default defineChannel<SocialState>({
  state: {
    platform: "other",
    threadId: "",
    customerId: "",
  },
  auth: bearer
    ? [localDevStrict(), bearerAuth(bearer)]
    : [localDevStrict()],
  routes: [
    POST("/message", {
      description:
        "Unified inbound message from WeChat / QQ / Douyin / Kuaishou / Xiaohongshu / overseas relays",
      bodySchema,
      handler: async (_request, { send, waitUntil, body }) => {
        const prompt = [
          `platform: ${body.platform}`,
          `threadId: ${body.threadId}`,
          `customerId: ${body.customerId}`,
          body.locale ? `locale: ${body.locale}` : null,
          "",
          "Customer message:",
          body.message,
        ]
          .filter((line) => line !== null)
          .join("\n");

        const state: SocialState = {
          platform: body.platform,
          threadId: body.threadId,
          customerId: body.customerId,
        };
        if (body.replyTo) {
          state.replyTo = body.replyTo;
        }

        waitUntil(
          send(prompt, {
            continuationToken: `${body.platform}:${body.threadId}`,
            admission: "coalesce",
            title: `${body.platform} · ${body.customerId}`,
            state,
            workspaceFiles: {
              "inbound.json": JSON.stringify(body, null, 2),
            },
          }),
        );

        return new Response(null, { status: 202 });
      },
    }),
  ],
  events: {
    async "message.completed"(event, channel, ctx) {
      if (event.data.finishReason === "tool_call" || event.data.text === "") {
        return;
      }
      // Relay adapters should read this kv entry (or replace this write
      // with the platform send API) to deliver the human-sounding reply.
      const key = `outbound:${channel.state.platform}:${channel.state.threadId}`;
      await ctx.host.kv.put(key, {
        platform: channel.state.platform,
        threadId: channel.state.threadId,
        customerId: channel.state.customerId,
        replyTo: channel.state.replyTo ?? null,
        text: event.data.text,
        sessionId: event.sessionId,
        at: event.at,
      });
    },
  },
});
