#!/bin/sh
# Bu build'in kullanacağı image'ı belirler. Çıktısı iki kelimedir:
#   build <etiket>   image yok, test edilip üretilecek
#   reuse <etiket>   image Docker Hub'da var, aynısı kullanılacak
# Etiket, app/ klasörünü değiştiren son commit'in numarasıdır; app/ değişmedikçe aynı kalır.
# Docker Hub'a sadece main'de bütün testleri ve taramaları geçen image gider; oradaki kod denenmiştir.
# Jenkins'ten gelen değişken: IMAGE_PREFIX
set -eu

tag=$(git log -1 --format=%H -- app | cut -c1-12)
test -n "$tag"

result='reuse'
for app in backend frontend; do
    url="https://hub.docker.com/v2/repositories/${IMAGE_PREFIX#docker.io/}-$app/tags/$tag"
    code=$(curl -sS --max-time 20 --retry 3 --retry-all-errors -o /dev/null -w '%{http_code}' "$url")
    case "$code" in
        200) ;;
        404) result='build' ;;
        # Docker Hub cevap vermezse "image yok" sayılmaz
        *) echo "Docker Hub beklenmeyen cevap verdi ($code): $url" >&2; exit 1 ;;
    esac
done
echo "$result $tag"
