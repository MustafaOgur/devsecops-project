#!/bin/sh
# Image'ın içinde kurulu olan her şey taranır (işletim sistemi ve uygulama paketleri):
#   sh ci/image_scan.sh app | postgres
# Jenkins'ten gelen değişkenler: IMAGE_PREFIX, IMAGE_TAG
set -eu

# Her grubun raporu ayrı klasörde; atlanan taramanın raporu Jenkins'te boş görünmez
out="reports/image/${1:-}"
status=0

# HTML raporda tüm bulgular yer alır. Düzeltmesi yayınlanmış HIGH veya CRITICAL açık varsa aşama
# kırılır (--ignore-unfixed: düzeltmesi olmayanlar sadece raporda kalır).
# docker: bu build'de üretilen yerel image, remote: Docker Hub'daki image
scan() {
    report="$out/$1"
    source=$2
    image=$3
    shift 3
    trivy image --image-src "$source" --scanners vuln --no-progress \
        --format template --template @/contrib/html.tpl --output "$report.html" "$image"
    trivy image --image-src "$source" --scanners vuln --no-progress \
        --ignore-unfixed --severity HIGH,CRITICAL "$@" --format json --output "$report.json" "$image"
    trivy convert --format template --template @/contrib/junit.tpl --output "$report.xml" "$report.json"
    trivy convert --format table --exit-code 1 "$report.json" || status=1
}

case "${1:-}" in
    app)
        mkdir -p "$out"
        # Biri kırılsa da ikisi de taranır
        scan backend docker "$IMAGE_PREFIX-backend:$IMAGE_TAG"
        scan frontend docker "$IMAGE_PREFIX-frontend:$IMAGE_TAG"
        ;;
    postgres)
        mkdir -p "$out"
        # Adres render edilen dosyadan okunur; taranan ile kurulan image aynıdır.
        # İstisnalar sadece aşamayı kıran kontrolde geçerlidir, HTML raporda her şey görünür:
        #   gosu: sadece root ile başlatılınca çalışır, bizde Postgres root değil (k8s/postgres.yaml)
        #   ci/trivyignore-postgres.yaml: gerekçeli ve süreli istisnalar
        scan postgres remote "$(grep -o 'docker.io/library/postgres[:@].*' reports/k8s/manifests.yaml)" \
            --skip-files usr/local/bin/gosu --ignorefile ci/trivyignore-postgres.yaml
        ;;
    *) echo "Kullanım: sh ci/image_scan.sh app|postgres" >&2; exit 2 ;;
esac
exit $status
