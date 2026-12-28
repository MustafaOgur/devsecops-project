#!/bin/sh
# ZAP taramasının öncesi ve sonrası: sh ci/zap.sh prepare | cleanup
# Jenkins'ten gelen değişkenler: APP_URL, APP_CA, IMAGE_PREFIX, IMAGE_TAG
set -eu

TODOS_URL="$APP_URL/api/todos"
out='reports/zap'

api() {
    curl -fsS --cacert "$APP_CA" --max-time 30 "$@"
}

prepare() {
    rm -rf "$out"
    mkdir -p "$out"

    # ZAP'ın deneyeceği gerçek bir kayıt. Taramanın eklediği kayıtlar bundan sonra gelir, temizlik buna göre yapılır.
    first_id=$(api -H 'Content-Type: application/json' -d '{"title":"zap-scan"}' "$TODOS_URL" \
        | sed -n 's/.*"id":\([0-9][0-9]*\).*/\1/p')
    test -n "$first_id"
    echo "$first_id" > "$out/first-id"

    # API'nin adres listesi (OpenAPI) dışarıya açık değil; kurulan sürümün image'ından üretilir.
    # Veritabanına bağlanılmaz, DATABASE_URL sadece uygulamanın yüklenmesi için gerekir.
    docker run --rm -i --network none -e DATABASE_URL=postgresql+psycopg://localhost/none -e TODO_ID="$first_id" \
        "$IMAGE_PREFIX-backend:$IMAGE_TAG" python - > "$out/openapi.json" <<'PY'
import json
import os
import sys

from app.main import app

spec = app.openapi()
# Nginx sadece /api/ adreslerini backend'e iletir
spec["paths"] = {path: ops for path, ops in spec["paths"].items() if path.startswith("/api/")}
for operations in spec["paths"].values():
    for operation in operations.values():
        for parameter in operation.get("parameters", []):
            if parameter["name"] == "todo_id":
                parameter["example"] = int(os.environ["TODO_ID"])
json.dump(spec, sys.stdout)
PY
    echo "Taranacak API adresleri hazır, deneme kaydı: $first_id"
}

# Tarama sırasında eklenen kayıtlar silinir; daha önce var olanlara dokunulmaz
cleanup() {
    if [ ! -s "$out/first-id" ]; then
        echo "Tarama başlamamış, silinecek kayıt yok"
        return 0
    fi
    first_id=$(cat "$out/first-id")
    deleted=0
    for id in $(api "$TODOS_URL" | grep -o '"id":[0-9]*' | cut -d: -f2); do
        if [ "$id" -ge "$first_id" ]; then
            api -X DELETE "$TODOS_URL/$id"
            deleted=$((deleted + 1))
        fi
    done
    echo "Taramadan kalan $deleted kayıt silindi"
}

case "${1:-}" in
    prepare) prepare ;;
    cleanup) cleanup ;;
    *) echo "Kullanım: sh ci/zap.sh prepare|cleanup" >&2; exit 2 ;;
esac
