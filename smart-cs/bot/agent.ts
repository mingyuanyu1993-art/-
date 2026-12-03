import { defineAgent } from "@grok/agent-sdk";

/**
 * Default model. To switch to another Cursor-available model (including
 * common domestic options once they appear in your account), change
 * MODEL_ID only — keep params as supported by that model.
 */
const MODEL_ID = "grok-4.7";

export default defineAgent({
  name: "smart-cs",
  description:
    "Multi-platform customer support agent for WeChat, QQ, Douyin, Kuaishou, Xiaohongshu, and overseas social apps.",
  model: {
    id: MODEL_ID,
    params: [
      { id: "reasoning_effort", value: "high" },
      { id: "fast", value: "true" },
    ],
  },
  hosting: {
    secretNames: [
      "SMART_CS_WEBHOOK_BEARER",
      "SMART_CS_SLACK_BOT_TOKEN",
      "SMART_CS_SLACK_APP_TOKEN",
    ],
  },
});
