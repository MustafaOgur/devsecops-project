"""Test ortamına kurulan uygulamanın API testleri: python3 ci/integration_test.py

İstekler kullanıcının geldiği yoldan geçer: Gateway (HTTPS) → frontend (Nginx) → backend → PostgreSQL.
Her test kendi kaydını ekler ve siler; ortamdaki diğer kayıtlara dokunmaz.
Sadece Python'un kendi kütüphaneleri kullanılır, paket kurulmaz.
"""

import json
import os
import ssl
import time
import unittest
import urllib.error
import urllib.request

TODOS_URL = os.environ["APP_URL"] + "/api/todos"
# Gateway'in sertifikası kendi kök sertifikamızla doğrulanır
TLS = ssl.create_default_context(cafile=os.environ["APP_CA"])


def request(method, url, body=None):
    """İsteği gönderir; (durum kodu, cevap) döner."""
    # Kısa bağlantı kesintisi testi kırmasın. Tekrarı zararsız olan sadece GET'tir.
    attempts = 3 if method == "GET" else 1
    for attempt in range(1, attempts + 1):
        req = urllib.request.Request(
            url,
            method=method,
            data=None if body is None else json.dumps(body).encode(),
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(req, timeout=30, context=TLS) as response:
                content = response.read()
                return response.status, json.loads(content) if content else None
        except urllib.error.HTTPError as error:
            # 404 ve 422 gibi kodlar da beklenen cevaplardır
            with error:
                return error.code, None
        except OSError:
            if attempt == attempts:
                raise
            time.sleep(3)


class TodoApiTest(unittest.TestCase):
    def create(self, title):
        status, todo = request("POST", TODOS_URL, {"title": title})
        self.assertEqual(status, 201)
        url = f"{TODOS_URL}/{todo['id']}"
        # Test yarıda kırılsa da kayıt silinir
        self.addCleanup(request, "DELETE", url)
        return url, todo

    def test_created_todo_is_saved(self):
        url, todo = self.create("  Süt ve ekmek al: ığüşöç  ")

        self.assertEqual(todo["title"], "Süt ve ekmek al: ığüşöç")
        self.assertFalse(todo["completed"])
        self.assertEqual(request("GET", url), (200, todo))

    def test_list_returns_newest_first(self):
        _, first = self.create("integration-test ilk")
        _, second = self.create("integration-test ikinci")

        status, todos = request("GET", TODOS_URL)

        self.assertEqual(status, 200)
        ours = [todo for todo in todos if todo["id"] in (first["id"], second["id"])]
        self.assertEqual(ours, [second, first])

    def test_update_is_saved(self):
        url, todo = self.create("integration-test eski")

        status, _ = request("PATCH", url, {"title": "integration-test yeni", "completed": True})

        self.assertEqual(status, 200)
        expected = {**todo, "title": "integration-test yeni", "completed": True}
        self.assertEqual(request("GET", url), (200, expected))

    def test_deleted_todo_is_gone(self):
        url, _ = self.create("integration-test silinecek")

        self.assertEqual(request("DELETE", url)[0], 204)

        for method, body in (("GET", None), ("PATCH", {"completed": True}), ("DELETE", None)):
            with self.subTest(method=method):
                self.assertEqual(request(method, url, body)[0], 404)

    def test_invalid_title_is_rejected(self):
        # "a\x00b": PostgreSQL'in kabul etmediği NUL karakteri
        for title in ("", "   ", "x" * 201, "a\x00b"):
            with self.subTest(title=title[:5], length=len(title)):
                status, todo = request("POST", TODOS_URL, {"title": title})
                if todo:
                    self.addCleanup(request, "DELETE", f"{TODOS_URL}/{todo['id']}")
                self.assertEqual(status, 422)

    def test_invalid_id_is_rejected(self):
        # İkincisi PostgreSQL'in integer sınırından büyük
        for todo_id in (0, 2_147_483_648):
            with self.subTest(todo_id=todo_id):
                self.assertEqual(request("GET", f"{TODOS_URL}/{todo_id}")[0], 422)


if __name__ == "__main__":
    unittest.main(verbosity=2)
