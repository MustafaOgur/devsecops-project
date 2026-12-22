const BASE_URL = `${window.APP_CONFIG?.API_URL ?? ""}/api/todos`;

async function request(path, options = {}) {
  const response = await fetch(`${BASE_URL}${path}`, {
    headers: { "Content-Type": "application/json" },
    ...options,
  });
  if (!response.ok) {
    throw new Error(`İstek başarısız oldu (${response.status})`);
  }
  return response.status === 204 ? null : response.json();
}

export const listTodos = () => request("");

export const createTodo = (title) =>
  request("", { method: "POST", body: JSON.stringify({ title }) });

// id URL'e eklenmeden önce pozitif tam sayıya çevrilir; "../admin" gibi bir değer
// isteği başka bir adrese yönlendiremez
function todoPath(id) {
  const todoId = Number(id);
  if (!Number.isInteger(todoId) || todoId < 1) {
    throw new Error(`Geçersiz görev id'si: ${id}`);
  }
  return `/${todoId}`;
}

export const updateTodo = async (id, changes) =>
  request(todoPath(id), { method: "PATCH", body: JSON.stringify(changes) });

export const deleteTodo = async (id) => request(todoPath(id), { method: "DELETE" });
