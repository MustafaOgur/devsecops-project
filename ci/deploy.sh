#!/bin/sh
# Jenkins'in test ortamı adımları: sh ci/deploy.sh check | apply | smoke | rollback
# Jenkins'ten gelen değişkenler: WORKSPACE_TMP, IMAGE_TAG, APP_URL, APP_CA, K8S_TOKEN, K8S_CA
set -eu

# kubectl'in resmi image'ı; sürüm cluster ile aynı tutulur
KUBECTL_IMAGE='registry.k8s.io/kubectl:v1.37.4@sha256:ffa73f706fa1bd37dee6b5300670334b0275a8754ac263f7623b1ff51e219c21'
CLUSTER_URL='https://192.168.56.20:6443'
NAMESPACE='devsecops'
# Trivy ve Conftest'in kontrol ettiği dosya
MANIFEST='reports/k8s/manifests.yaml'

work="$WORKSPACE_TMP/deploy"
export KUBECONFIG="$work/kubeconfig"

# kubectl ve giriş bilgisi geçici klasöre konur; pipeline klasörü aşama sonunda siler
setup() {
    umask 077
    mkdir -p "$work"
    if [ ! -x "$work/kubectl" ]; then
        # Image'da shell yok, içinde komut çalıştırılamaz; sadece kubectl programı kopyalanır
        container=$(docker create "$KUBECTL_IMAGE")
        docker cp "$container:/bin/kubectl" "$work/kubectl"
        docker rm "$container" > /dev/null
    fi
    cat > "$KUBECONFIG" <<EOF
apiVersion: v1
kind: Config
clusters:
  - name: devsecops
    cluster:
      server: $CLUSTER_URL
      certificate-authority-data: $K8S_CA
users:
  - name: jenkins-deployer
    user:
      token: $K8S_TOKEN
contexts:
  - name: devsecops
    context:
      cluster: devsecops
      user: jenkins-deployer
      namespace: $NAMESPACE
current-context: devsecops
EOF
}

kube() {
    "$work/kubectl" "$@"
}

# Kısa bağlantı kesintileri deploy'u bozmasın
retry() {
    for attempt in 1 2 3; do
        if "$@"; then return 0; fi
        echo "Deneme $attempt/3 başarısız" >&2
        sleep 5
    done
    return 1
}

# Deployment'ın değişiklik sayacı ve sürüm numarası; Deployment yoksa boş
version_of() {
    retry kube get deployment "$1" --ignore-not-found \
        -o jsonpath='{.metadata.generation} {.metadata.annotations.deployment\.kubernetes\.io/revision}'
}

wait_for() {
    if ! kube rollout status "$1" --timeout=300s; then
        echo "$1 hazır olmadı. Pod'ların durumu:"
        kube get pods -o wide || true
        kube get events --sort-by=.lastTimestamp | tail -n 20 || true
        kube logs "$1" --all-containers --tail=30 || true
        return 1
    fi
}

# Çıkış kodu 3: cluster cevap vermiyor. Token gönderilmez, sadece ulaşılıyor mu diye bakılır.
check() {
    rm -rf "$work"
    for attempt in 1 2 3 4 5 6 7 8; do
        if curl -sk --connect-timeout 5 --max-time 10 -o /dev/null "$CLUSTER_URL/readyz"; then
            echo "Cluster cevap veriyor"
            return 0
        fi
        echo "Cluster cevap vermedi ($attempt/8)"
        sleep 3
    done
    exit 3
}

# Testler Gateway'in sertifikasını bununla doğrular
save_app_ca() {
    kube get configmap gateway-ca -o jsonpath='{.data.ca\.crt}' > "$APP_CA"
    test -s "$APP_CA"
}

apply() {
    setup
    retry save_app_ca
    # Cluster dosyanın tamamını kontrol eder ama hiçbir şey kurmaz; hata varsa kurulum başlamaz
    retry kube apply --dry-run=server -f "$MANIFEST"
    # Geri dönüş için çalışan sürümler kaydedilir
    for app in backend frontend; do
        version_of "$app" > "$work/$app.version"
    done
    touch "$work/started"
    retry kube apply -f "$MANIFEST"
    # Backend açılırken veritabanına bağlanır; önce veritabanı beklenir
    wait_for statefulset/postgres
    wait_for deployment/backend
    wait_for deployment/frontend
}

# Sertifika doğrulanır; geçersizse istek başarısız olur
web() {
    curl -fsS --cacert "$APP_CA" --max-time 15 "$@"
}

# Sayfa → API → veritabanı yolunun tamamı denenir; eklenen kayıt sonda silinir
smoke_test() {
    echo "1. Sayfa açılıyor mu?"
    web --retry 5 --retry-delay 3 --retry-all-errors "$APP_URL/" | grep -q 'id="root"'

    echo "2. API veritabanından okuyor mu?"
    web --retry 5 --retry-delay 3 --retry-all-errors "$APP_URL/api/todos" > /dev/null

    echo "3. Kayıt ekleniyor ve geri okunuyor mu?"
    title="smoke-test-$IMAGE_TAG"
    created=$(web -H 'Content-Type: application/json' -d "{\"title\":\"$title\"}" "$APP_URL/api/todos")
    id=$(echo "$created" | sed -n 's/.*"id":\([0-9][0-9]*\).*/\1/p')
    test -n "$id"
    trap 'web -X DELETE "$APP_URL/api/todos/$id" > /dev/null' EXIT
    web "$APP_URL/api/todos/$id" | grep -q "$title"

    echo "Smoke test geçti"
}

# Backend ve frontend birlikte, deploy'dan önce çalışan sürümlerine döner.
# Veritabanı tabloları ve diğer kaynaklar (Service, NetworkPolicy) geri alınmaz.
rollback() {
    if [ ! -e "$work/started" ]; then
        echo "Kurulum başlamamış, geri alınacak bir şey yok"
        return 0
    fi
    setup
    reverted=''
    for app in backend frontend; do
        before=$(cat "$work/$app.version")
        if [ -z "$before" ]; then
            echo "$app: ilk kurulum, dönülecek sürüm yok"
        elif [ "$(version_of "$app")" = "$before" ]; then
            echo "$app: değişmemiş"
        else
            retry kube rollout undo "deployment/$app" --to-revision="${before#* }"
            reverted="$reverted $app"
        fi
    done
    for app in $reverted; do
        wait_for "deployment/$app"
    done
}

case "${1:-}" in
    check) check ;;
    apply) apply ;;
    smoke) smoke_test ;;
    rollback) rollback ;;
    *) echo "Kullanım: sh ci/deploy.sh check|apply|smoke|rollback" >&2; exit 2 ;;
esac
