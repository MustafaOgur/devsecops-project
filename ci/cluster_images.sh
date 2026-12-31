#!/bin/sh
# Cluster'a Ansible ile kurulan araçların (Istio, Vault, Prometheus vb.) image'larında bilinen açık aranır:
#   sh ci/cluster_images.sh list   image adlarını çıkarır, helm image'ında çalışır
#   sh ci/cluster_images.sh scan   listedeki image'ları tarar, trivy image'ında çalışır
# Cluster'a bağlanmaz; sürümler infra/ansible/roles altındaki dosyalardan okunur.
set -eu

roles='infra/ansible/roles'
out='reports/cluster'
list="$out/images.txt"

# roles/<rol>/defaults/main.yml dosyasındaki sürüm; bulunamazsa script durur
version() {
    value=$(sed -n "s/^$2: *\"\([^\"]*\)\".*/\1/p" "$roles/$1/defaults/main.yml")
    if [ -z "$value" ]; then
        echo "$2 bulunamadı: $roles/$1/defaults/main.yml" >&2
        return 1
    fi
    echo "$value"
}

# Dosyadaki "image: ..." satırları listeye eklenir; hiç yoksa script durur
add_images() {
    grep -E '^ *(- )?image: ' "$1" | sed -E 's/^ *(- )?image: *//; s/"//g; s/ *$//' >> "$work/images"
}

# chart <rol> <sürüm değişkeni> <helm template seçenekleri>
# helm template chart'ı kurmaz, sadece cluster'a gidecek dosyaları üretir
chart() {
    chart_version=$(version "$1" "$2")
    shift 2
    helm template tool "$@" --version "$chart_version" --kube-version "$kube_version" --skip-tests \
        > "$work/chart.yaml"
    add_images "$work/chart.yaml"
}

# Yeni bir araç kurulunca buraya da eklenir. Image adını etkileyen ayarlar roldekiyle aynı olmalı.
list_images() {
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    export HELM_CACHE_HOME="$work/cache" HELM_CONFIG_HOME="$work/config" HELM_DATA_HOME="$work/data"
    kube_version=$(version kubernetes kubernetes_version)

    chart control_plane cilium_version cilium --repo https://helm.cilium.io/

    istio='https://blob.istio.io/istio-release/charts'
    # Sadece Deployment: aynı chart'taki şablonlarda kurulmayan image'lar da yazılı
    chart istio istio_version istiod --repo "$istio" --set profile=ambient --show-only templates/deployment.yaml
    # Gateway pod'unu istiod oluşturur, hiçbir chart'ta yazmaz; image'ı istiod ile aynı sürümdedir
    sed -n 's|/pilot:|/proxyv2:|p' "$work/images" > "$work/gateway"
    test -s "$work/gateway"
    cat "$work/gateway" >> "$work/images"
    chart istio istio_version cni --repo "$istio" --set profile=ambient
    chart istio istio_version ztunnel --repo "$istio"

    chart gateway cert_manager_version oci://quay.io/jetstack/charts/cert-manager

    chart monitoring prometheus_chart_version prometheus \
        --repo https://prometheus-community.github.io/helm-charts -f "$roles/monitoring/files/prometheus-values.yaml"
    chart monitoring grafana_chart_version grafana \
        --repo https://grafana-community.github.io/helm-charts -f "$roles/monitoring/files/grafana-values.yaml"
    chart monitoring kiali_chart_version kiali-server \
        --repo https://kiali.org/helm-charts -f "$roles/monitoring/files/kiali-values.yaml"

    chart falco falco_chart_version falco \
        --repo https://falcosecurity.github.io/charts -f "$roles/falco/files/falco-values.yaml"

    vault_version=$(version vault vault_version)
    chart vault vault_chart_version vault --repo https://helm.releases.hashicorp.com \
        -f "$roles/vault/files/vault-values.yaml" --set "server.image.tag=$vault_version"
    chart vault vault_operator_version vault-secrets-operator \
        --repo https://helm.releases.hashicorp.com -f "$roles/vault/files/operator-values.yaml"

    # local-path Helm ile değil, kendi YAML dosyasıyla kurulur
    local_path_version=$(version storage local_path_version)
    wget -q -O "$work/local-path.yaml" \
        "https://raw.githubusercontent.com/rancher/local-path-provisioner/v$local_path_version/deploy/local-path-storage.yaml"
    add_images "$work/local-path.yaml"

    mkdir -p "$out"
    sort -u "$work/images" > "$list"
    cat "$list"
}

# Raporlardaki açıklar, her satırda "CVE seviye". Bir image'daki birden fazla program aynı açığı
# taşıyabilir; aynı açık bir kez yazılır.
findings() {
    awk -F'"' '$2 == "VulnerabilityID" { id = $4 } $2 == "Severity" { print id, $4 }' "$@" | sort -u
}

count() {
    grep -c " $1\$" "$2" || true
}

# Bulgu build'i kırmaz: bu image'ları biz üretmiyoruz, çözüm aracın yeni sürümüne geçmektir.
# Taranamayan image varsa script hata verir; eksik tarama temiz sonuç gibi görünmez.
scan_images() {
    total=0 critical_in='' failed=''
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    printf '%-10s %-10s %s\n' CRITICAL HIGH IMAGE > "$out/summary.txt"
    while read -r image; do
        # quay.io/cilium/cilium:v1.20.4@sha256:... → cilium-v1.20.4
        name=$(echo "${image%@*}" | sed 's|.*/||; s|:|-|')
        total=$((total + 1))
        # HTML raporda tüm bulgular, sayılarda sadece düzeltmesi yayınlanmış olanlar yer alır
        if trivy image --image-src remote --scanners vuln --no-progress \
                --format template --template @/contrib/html.tpl --output "$out/$name.html" "$image" < /dev/null &&
            trivy image --image-src remote --scanners vuln --no-progress --ignore-unfixed \
                --severity HIGH,CRITICAL --format json --output "$out/$name.json" "$image" < /dev/null
        then
            findings "$out/$name.json" > "$work/image"
            cat "$work/image" >> "$work/all"
            c=$(count CRITICAL "$work/image")
            h=$(count HIGH "$work/image")
            if [ "$c" -gt 0 ]; then critical_in="$critical_in, $name"; fi
            printf '%-10s %-10s %s\n' "$c" "$h" "$image" >> "$out/summary.txt"
        else
            failed="$failed, $name"
            printf '%-10s %-10s %s\n' - - "$image (taranamadı)" >> "$out/summary.txt"
        fi
    done < "$list"
    cat "$out/summary.txt"

    # Toplamda, birden fazla image'da bulunan açık da bir kez sayılır
    touch "$work/all"
    sort -u "$work/all" > "$work/unique"
    critical=$(count CRITICAL "$work/unique")
    high=$(count HIGH "$work/unique")

    # Slack mesajına eklenecek satırlar
    icon='✅'
    if [ $((critical + high)) -gt 0 ] || [ -n "$failed" ]; then icon='⚠️'; fi
    {
        echo "$icon *Cluster images:* $critical critical, $high high (unique) in $total images"
        if [ -n "$critical_in" ]; then echo "*Critical in:* ${critical_in#, }"; fi
        if [ -n "$failed" ]; then echo "*Not scanned:* ${failed#, }"; fi
    } > "$out/slack.txt"
    test -z "$failed"
}

case "${1:-}" in
    list) list_images ;;
    scan) scan_images ;;
    *) echo "Kullanım: sh ci/cluster_images.sh list|scan" >&2; exit 2 ;;
esac
