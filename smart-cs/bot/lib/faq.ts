export type FaqEntry = {
  id: string;
  keywords: string[];
  question: string;
  answer: string;
  category: "shipping" | "return" | "payment" | "account" | "product" | "general";
};

/** Seed FAQ. Replace or extend via CRM/MCP later. */
export const FAQ_ENTRIES: FaqEntry[] = [
  {
    id: "ship-01",
    keywords: ["发货", "多久", "几天到", "物流", "shipping", "delivery"],
    question: "下单后多久发货？",
    answer: "一般付款后 24 小时内发出，偏远地区可能多 1–2 天。发货后会推物流单号。",
    category: "shipping",
  },
  {
    id: "ship-02",
    keywords: ["快递", "哪家", "顺丰", "中通", "carrier"],
    question: "用什么快递？",
    answer: "默认经济快递；备注里写「顺丰」且地址支持的话可改顺丰，运费按页面显示为准。",
    category: "shipping",
  },
  {
    id: "ret-01",
    keywords: ["退货", "退换", "七天", "return", "refund"],
    question: "可以退换吗？",
    answer: "未拆封且不影响二次销售，签收 7 天内可申请退换。质量问题我们包运费。",
    category: "return",
  },
  {
    id: "pay-01",
    keywords: ["付款", "支付", "微信", "支付宝", "payment"],
    question: "支持哪些支付方式？",
    answer: "支持微信支付、支付宝和主流银行卡。海外渠道以该平台结账页为准。",
    category: "payment",
  },
  {
    id: "acc-01",
    keywords: ["改地址", "改收货", "address"],
    question: "能改收货地址吗？",
    answer: "未发货可以改。把正确姓名、电话、地址发我，我帮你建单给仓库。已发货就只能等快递拦截，成功与否看网点。",
    category: "account",
  },
  {
    id: "prod-01",
    keywords: ["保修", "质保", "warranty"],
    question: "质保多久？",
    answer: "标配质保 12 个月，以签收日算。人为损坏、进水不在质保范围。",
    category: "product",
  },
];

export function searchFaq(query: string, limit = 3): FaqEntry[] {
  const q = query.trim().toLowerCase();
  if (q.length === 0) {
    return [];
  }
  const scored = FAQ_ENTRIES.map((entry) => {
    let score = 0;
    for (const kw of entry.keywords) {
      if (q.includes(kw.toLowerCase())) {
        score += 2;
      }
    }
    if (entry.question.toLowerCase().includes(q)) {
      score += 3;
    }
    if (entry.answer.toLowerCase().includes(q)) {
      score += 1;
    }
    return { entry, score };
  })
    .filter((row) => row.score > 0)
    .sort((a, b) => b.score - a.score);

  return scored.slice(0, limit).map((row) => row.entry);
}
