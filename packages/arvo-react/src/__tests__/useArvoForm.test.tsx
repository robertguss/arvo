import { act, renderHook } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { useArvoForm } from "../hooks/useArvoForm";

vi.mock("@inertiajs/react", () => ({
  router: {
    visit: vi.fn(),
  },
}));

describe("useArvoForm", () => {
  it("tracks dirty state, runs client validation, and applies server callbacks", () => {
    const onSuccess = vi.fn();
    const submitImpl = vi.fn(
      (_method, _url, values: { title: string; count: number }, callbacks) => {
        if (values.title === "server-bad") {
          callbacks.onError({ title: "taken" });
        } else {
          callbacks.onSuccess();
        }
        callbacks.onFinish();
      },
    );

    const { result } = renderHook(() =>
      useArvoForm(
        { title: "", count: 1 },
        {
          validate: (vals) => (vals.title.trim() ? {} : { title: "Title required" }),
          onSuccess,
          submitImpl,
        },
      ),
    );

    expect(result.current.isDirty).toBe(false);
    let submitted = true;
    act(() => {
      submitted = result.current.post("/items");
    });
    expect(submitted).toBe(false);
    expect(result.current.errors.title).toBe("Title required");
    expect(submitImpl).not.toHaveBeenCalled();

    act(() => {
      result.current.setData("title", "server-bad");
    });
    expect(result.current.isDirty).toBe(true);
    act(() => {
      submitted = result.current.post("/items");
    });
    expect(submitted).toBe(true);
    expect(result.current.errors.title).toBe("taken");

    act(() => {
      result.current.setData("title", "Good Item");
    });
    act(() => {
      submitted = result.current.post("/items");
    });
    expect(submitted).toBe(true);
    expect(result.current.recentlySuccessful).toBe(true);
    expect(onSuccess).toHaveBeenCalledTimes(1);

    act(() => {
      result.current.reset();
    });
    expect(result.current.data.title).toBe("");
    expect(result.current.isDirty).toBe(false);
  });
});
