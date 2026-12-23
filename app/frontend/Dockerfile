# 1. aşama: statik dosyaları üret
FROM node:24-alpine AS build

WORKDIR /app

COPY package.json package-lock.json ./
# --ignore-scripts: paketlerin kurulum script'leri (postinstall vb.) çalışmaz;
# ele geçirilmiş bir paket image build sırasında kod çalıştıramaz
RUN npm ci --ignore-scripts

COPY . .
RUN npm run build

# 2. aşama: sadece build çıktısını Nginx ile servis et (root olmadan, 8080 portunda)
FROM nginx:1.30-alpine

# apk upgrade: base image'dan sonra yayınlanan güvenlik düzeltmelerini alır
# Nginx'in root olmadan çalışması için:
#   - user satırı silinir (sadece root ile başlarken geçerlidir)
#   - pid dosyası herkesin yazabildiği /tmp altına alınır
#   - geçici dosya klasörü nginx kullanıcısına (101) verilir
RUN apk upgrade --no-cache \
    && sed -i -e '/^user /d' -e 's,^pid .*,pid /tmp/nginx.pid;,' /etc/nginx/nginx.conf \
    && chown -R 101:101 /var/cache/nginx
USER 101

COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/dist /usr/share/nginx/html

EXPOSE 8080
