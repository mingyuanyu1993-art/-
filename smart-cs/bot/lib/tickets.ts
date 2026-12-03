export type TicketRecord = {
  id: string;
  subject: string;
  detail: string;
  platform: string;
  customerId: string;
  priority: "low" | "normal" | "high" | "urgent";
  status: "open" | "escalated";
  createdAt: string;
};

export type EscalateRecord = {
  id: string;
  reason: string;
  platform: string;
  customerId: string;
  ticketId?: string;
  createdAt: string;
};

export function newTicketId(now = Date.now()): string {
  return `T${now.toString(36).toUpperCase()}`;
}

export function newEscalateId(now = Date.now()): string {
  return `E${now.toString(36).toUpperCase()}`;
}
