import { slackChannel } from "@grok/agent-sdk/channels/slack";

// Tokens: SMART_CS_SLACK_BOT_TOKEN + SMART_CS_SLACK_APP_TOKEN
// Create them with: npx @grok/agent-sdk@0.7.6 slack create --dir . --name "smart-cs" --prefix SMART_CS
export default slackChannel({
  envPrefix: "SMART_CS",
  engagement: {
    mentions: true,
    directMessages: true,
  },
});
