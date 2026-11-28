import "@testing-library/jest-dom/vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it, vi } from "vitest";
import { DataTable } from "../components/DataTable";
import { FlashToaster } from "../components/FlashToaster";
import { Modal } from "../components/Modal";
import { Pagination } from "../components/Pagination";

describe("Arvo React UI Kit", () => {
  it("renders and dismisses FlashToaster messages", async () => {
    const user = userEvent.setup();
    const onDismiss = vi.fn();
    render(
      <FlashToaster
        flash={{ success: "Saved item", error: "Quota exceeded" }}
        onDismiss={onDismiss}
      />,
    );

    expect(screen.getByRole("status")).toHaveTextContent("Saved item");
    expect(screen.getByRole("alert")).toHaveTextContent("Quota exceeded");

    await user.click(screen.getByRole("button", { name: "Dismiss success message" }));
    expect(screen.queryByText("Saved item")).not.toBeInTheDocument();
    expect(onDismiss).toHaveBeenCalledWith("success");
  });

  it("filters and sorts DataTable rows and switches Pagination pages", async () => {
    const user = userEvent.setup();
    const onPageChange = vi.fn();

    render(
      <div>
        <DataTable
          rows={[
            { id: 1, name: "Bravo", score: 20 },
            { id: 2, name: "Alpha", score: 50 },
          ]}
          rowKey={(r) => r.id}
          columns={[
            {
              key: "name",
              header: "Name",
              render: (r) => r.name,
              sortValue: (r) => r.name,
              searchValue: (r) => r.name,
            },
            {
              key: "score",
              header: "Score",
              render: (r) => r.score,
              sortValue: (r) => r.score,
              align: "right",
            },
          ]}
        />
        <Pagination page={2} totalPages={3} onPageChange={onPageChange} />
      </div>,
    );

    await user.click(screen.getByRole("button", { name: "Name" }));
    const cells = screen.getAllByRole("cell");
    expect(cells[0]).toHaveTextContent("Alpha");

    await user.type(screen.getByPlaceholderText("Filter rows..."), "bravo");
    expect(screen.queryByText("Alpha")).not.toBeInTheDocument();
    expect(screen.getByText("Bravo")).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "Next" }));
    expect(onPageChange).toHaveBeenCalledWith(3);
  });

  it("opens and dismisses Modal cleanly via Escape and close button", async () => {
    const user = userEvent.setup();
    const onClose = vi.fn();
    render(
      <Modal open={true} onClose={onClose} title="Confirm Action">
        <p>Proceed with deploy?</p>
      </Modal>,
    );

    expect(screen.getByRole("dialog", { name: "Confirm Action" })).toBeInTheDocument();
    await user.keyboard("{Escape}");
    expect(onClose).toHaveBeenCalledTimes(1);
    await user.click(screen.getByRole("button", { name: "Close modal" }));
    expect(onClose).toHaveBeenCalledTimes(2);
  });
});
