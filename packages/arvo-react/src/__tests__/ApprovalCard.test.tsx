import "@testing-library/jest-dom/vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { ApprovalCard } from "../components/ApprovalCard";

describe("ApprovalCard", () => {
  it("displays speculative World diffs and calls onApprove / onReject", async () => {
    const user = userEvent.setup();
    const onApprove = vi.fn();
    const onReject = vi.fn();

    render(
      <ApprovalCard
        approval={{
          world_id: "w_pay_1",
          action_name: "invoice.refund",
          principal: "agent:billing",
          grant_id: "g_1",
          reason: "Duplicate charge reported by user",
          status: "pending",
          created_at: "2026-11-28T10:00:00Z",
          expires_at: "2026-11-28T10:15:00Z",
          diffs: [{ bucket: "invoices", added: 0, modified: 1, removed: 0 }],
        }}
        onApprove={onApprove}
        onReject={onReject}
      />,
    );

    expect(screen.getByText("invoice.refund")).toBeInTheDocument();
    expect(screen.getByText("invoices: +0 / ~1 / -0")).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Approve & Land" }));
    expect(onApprove).toHaveBeenCalledWith("w_pay_1");

    await user.click(screen.getByRole("button", { name: "Reject" }));
    expect(onReject).toHaveBeenCalledWith("w_pay_1");
  });
});
