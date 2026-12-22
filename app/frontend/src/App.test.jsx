import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";

import App from "./App.jsx";
import { createTodo, deleteTodo, listTodos, updateTodo } from "./api.js";

vi.mock("./api.js");

const milk = { id: 1, title: "süt al", completed: false };
const bread = { id: 2, title: "ekmek al", completed: true };

describe("App", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    listTodos.mockResolvedValue([]);
  });

  it("görev yoksa boş durum mesajını gösterir", async () => {
    render(<App />);

    expect(await screen.findByText("Henüz görev yok.")).toBeInTheDocument();
    expect(screen.queryByText("Yükleniyor...")).not.toBeInTheDocument();
  });

  it("liste gelene kadar yükleniyor mesajını gösterir", () => {
    listTodos.mockReturnValue(new Promise(() => {}));

    render(<App />);

    expect(screen.getByText("Yükleniyor...")).toBeInTheDocument();
    expect(screen.queryByText("Henüz görev yok.")).not.toBeInTheDocument();
    expect(screen.queryAllByRole("listitem")).toHaveLength(0);
  });

  it("görevleri ve tamamlanma durumlarını listeler", async () => {
    listTodos.mockResolvedValue([bread, milk]);

    render(<App />);

    expect(await screen.findByRole("checkbox", { name: "ekmek al" })).toBeChecked();
    expect(screen.getByRole("checkbox", { name: "süt al" })).not.toBeChecked();
    expect(screen.getByText("ekmek al").closest("label")).toHaveClass("done");
    expect(screen.getByText("süt al").closest("label")).not.toHaveClass("done");
    expect(screen.queryByText("Henüz görev yok.")).not.toBeInTheDocument();
  });

  it("liste yüklenemezse hatayı gösterir", async () => {
    listTodos.mockRejectedValue(new Error("İstek başarısız oldu (500)"));

    render(<App />);

    expect(await screen.findByRole("alert")).toHaveTextContent("(500)");
    expect(screen.queryByText("Henüz görev yok.")).not.toBeInTheDocument();
  });

  it("yeni görevi kırpıp ekler, listenin başına koyar ve girişi temizler", async () => {
    const user = userEvent.setup();
    listTodos.mockResolvedValue([milk]);
    createTodo.mockResolvedValue({ id: 3, title: "çay al", completed: false });
    render(<App />);
    await screen.findByText("süt al");

    const input = screen.getByLabelText("Yeni görev");
    await user.type(input, "  çay al  ");
    await user.click(screen.getByRole("button", { name: "Ekle" }));

    await screen.findByText("çay al");
    expect(createTodo).toHaveBeenCalledWith("çay al");
    expect(screen.getAllByRole("checkbox")[0]).toHaveAccessibleName("çay al");
    expect(input).toHaveValue("");
  });

  it("form gönderilince sayfayı yenilemez", async () => {
    render(<App />);
    await screen.findByText("Henüz görev yok.");

    // fireEvent, preventDefault çağrıldıysa false döner
    const notPrevented = fireEvent.submit(screen.getByLabelText("Yeni görev").form);

    expect(notPrevented).toBe(false);
  });

  it("boş görev için istek göndermez", async () => {
    const user = userEvent.setup();
    render(<App />);
    await screen.findByText("Henüz görev yok.");

    await user.type(screen.getByLabelText("Yeni görev"), "   ");
    await user.click(screen.getByRole("button", { name: "Ekle" }));

    expect(createTodo).not.toHaveBeenCalled();
  });

  it("ekleme başarısız olursa hatayı gösterir ve girişi korur", async () => {
    const user = userEvent.setup();
    createTodo.mockRejectedValue(new Error("İstek başarısız oldu (500)"));
    render(<App />);
    await screen.findByText("Henüz görev yok.");

    const input = screen.getByLabelText("Yeni görev");
    await user.type(input, "çay al");
    await user.click(screen.getByRole("button", { name: "Ekle" }));

    expect(await screen.findByRole("alert")).toHaveTextContent("(500)");
    expect(input).toHaveValue("çay al");
  });

  it("sonraki işlem başarılı olunca önceki hatayı temizler", async () => {
    const user = userEvent.setup();
    createTodo
      .mockRejectedValueOnce(new Error("İstek başarısız oldu (500)"))
      .mockResolvedValueOnce({ id: 3, title: "çay al", completed: false });
    render(<App />);
    await screen.findByText("Henüz görev yok.");

    await user.type(screen.getByLabelText("Yeni görev"), "çay al");
    await user.click(screen.getByRole("button", { name: "Ekle" }));
    await screen.findByRole("alert");
    await user.click(screen.getByRole("button", { name: "Ekle" }));

    await screen.findByText("çay al");
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  });

  it("onay kutusu tıklanınca sadece o görevi günceller", async () => {
    const user = userEvent.setup();
    listTodos.mockResolvedValue([bread, milk]);
    updateTodo.mockResolvedValue({ ...milk, completed: true });
    render(<App />);

    await user.click(await screen.findByRole("checkbox", { name: "süt al" }));

    expect(updateTodo).toHaveBeenCalledWith(1, { completed: true });
    await waitFor(() =>
      expect(screen.getByRole("checkbox", { name: "süt al" })).toBeChecked(),
    );
    expect(screen.getByText("ekmek al")).toBeInTheDocument();
    expect(screen.getAllByRole("checkbox")).toHaveLength(2);
  });

  it("Sil tıklanınca sadece o görevi listeden kaldırır", async () => {
    const user = userEvent.setup();
    listTodos.mockResolvedValue([bread, milk]);
    deleteTodo.mockResolvedValue(null);
    render(<App />);
    await screen.findByText("süt al");

    const milkItem = screen.getByText("süt al").closest("li");
    await user.click(within(milkItem).getByRole("button", { name: "Sil" }));

    await waitFor(() =>
      expect(screen.queryByText("süt al")).not.toBeInTheDocument(),
    );
    expect(deleteTodo).toHaveBeenCalledWith(1);
    expect(screen.getByText("ekmek al")).toBeInTheDocument();
  });

  it("silme başarısız olursa görevi listede tutar", async () => {
    const user = userEvent.setup();
    listTodos.mockResolvedValue([milk]);
    deleteTodo.mockRejectedValue(new Error("İstek başarısız oldu (500)"));
    render(<App />);
    await screen.findByText("süt al");

    await user.click(screen.getByRole("button", { name: "Sil" }));

    expect(await screen.findByRole("alert")).toHaveTextContent("(500)");
    expect(screen.getByText("süt al")).toBeInTheDocument();
  });
});
