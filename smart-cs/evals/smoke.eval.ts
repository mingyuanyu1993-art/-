import { defineEval } from "@grok/agent-sdk/evals";

export default defineEval({
  tags: ["smoke"],
  description: "Shipping question uses an approved reply template.",
  async test(t) {
    await t.send(
      [
        "platform: wechat",
        "threadId: smoke-1",
        "customerId: cust-smoke",
        "",
        "Customer message:",
        "你好，我想问下一般多久能发货？",
      ].join("\n"),
    );
    t.succeeded();
    t.calledTool("lookup_template");
  },
});
