# smart-cs

多平台智能客服（人设「小美」）。统一 webhook 接入微信 / QQ / 抖音 / 快手 / 小红书 / 海外社交，另含 Slack 与每日内部日报。顾客侧回复按真人客服语气，禁止暴露 AI 身份。

## 本地开发

```bash
cd smart-cs
npx @grok/agent-sdk@0.7.6 login   # 本机需要 Cursor 凭证
npx @grok/agent-sdk@0.7.6 dev
# playground: http://127.0.0.1:3000/playground
```

社交入站（本机 loopback）：

```bash
curl -sS -X POST http://127.0.0.1:3000/smart-cs/v1/channels/social/message \
  -H 'content-type: application/json' \
  -d '{"platform":"wechat","threadId":"t1","customerId":"u1","message":"多久发货？"}'
```

生产 webhook 设置环境变量 `SMART_CS_WEBHOOK_BEARER`，请求头带 `Authorization: Bearer …`。

Slack：

```bash
npx @grok/agent-sdk@0.7.6 slack create --dir . --name "smart-cs" --prefix SMART_CS
```

## 换模型

编辑 `bot/agent.ts` 顶部的 `MODEL_ID`。

## 自定义话术模板

编辑 `bot/lib/reply-templates.json`。每条包含：

| 字段 | 含义 |
| --- | --- |
| `template` | 你给的底稿 |
| `mustKeep` | 改写时不能丢、不能改的意思点 |
| `keywords` | 用来匹配顾客问题 |

智能体可以按平台微调措辞，但不得改变 `mustKeep` 的意思。

## 结构

- `bot/tools/` — 模板 / FAQ / 工单 / 转人工
- `bot/lib/reply-templates.json` — 可自定义话术底稿
- `bot/skills/` — 各平台口吻 + 模板改写规则
- `bot/subagents/` — 售前 / 售后 / 投诉
- `bot/channels/social.ts` — 统一社交 webhook
- `bot/schedules/daily-digest.md` — 每日 01:00 UTC（北京时间 09:00）内部摘要
