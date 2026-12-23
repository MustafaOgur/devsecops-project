FROM python:3.13-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Kod değişince bağımlılıklar yeniden kurulmasın diye önce kilit dosyası kopyalanır.
# requirements.lock: requirements.txt'ten üretilir; tüm paketlerin (dolaylı olanlar dahil) sürümü ve hash'i.
#   docker run --rm -v "$PWD:/w" -w /w python:3.13-slim sh -c "pip install pip-tools && \
#     pip-compile --generate-hashes --allow-unsafe --strip-extras --no-emit-index-url -o requirements.lock requirements.txt"
# --require-hashes: içeriği değişmiş bir paket kurulmaz
# --only-binary: sadece hazır wheel'ler kurulur, kaynak paketlerin kurulum script'i (setup.py) çalışmaz
# pip uninstall: uygulama çalışırken pip'e ihtiyaç duymaz, açıkları da image'a taşınmaz
COPY requirements.lock .
RUN pip install --no-cache-dir --require-hashes --only-binary :all: -r requirements.lock \
    && pip uninstall -y --root-user-action=ignore pip

COPY alembic.ini .
COPY migrations ./migrations
COPY app ./app

RUN useradd --uid 1000 --no-create-home --shell /usr/sbin/nologin appuser
USER 1000

EXPOSE 8000

# exec formu: SIGTERM doğrudan uvicorn'a ulaşır, graceful shutdown çalışır
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
