#!/usr/bin/env bash
# Vault'un içini ayarlar: kayıt, saklama yeri, giriş yöntemi ve yetkiler. Tekrar çalıştırılabilir.
# Token ve değerler pod'a komut satırından değil stdin'den gider; komut satırı audit log'a yazılır.
set -euo pipefail

read -rsp "Root token: " token && echo
[[ "$token" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Token boş veya hatalı"; exit 1; }

# Vault'a taşınacak mevcut değerler (base64)
postgres=$(kubectl -n devsecops get secret postgres-credentials -o 'jsonpath={.data.password}')
slack=$(kubectl -n falco get secret falco-slack -o 'jsonpath={.data.SLACK_WEBHOOKURL}')
[[ -n "$postgres" && -n "$slack" ]] || { echo "postgres-credentials veya falco-slack Secret'ı boş"; exit 1; }

{
  echo "export VAULT_TOKEN='$token' POSTGRES='$postgres' SLACK='$slack'"
  cat <<'SCRIPT'
main() {
  set -eu
  vault token lookup > /dev/null || { echo "Giriş yapılamadı: Vault kilitli veya token yanlış"; exit 1; }

  # Her istek pod'un log'una yazılır; gizli değerler log'da okunmaz, özetleri (HMAC) yazılır
  vault audit list 2> /dev/null | grep -q '^file/' || vault audit enable file file_path=stdout

  # Değerlerin saklandığı yer; eski sürümler de tutulur
  vault secrets list | grep -q '^secret/' || vault secrets enable -path=secret -version=2 kv

  # Kubernetes hesabıyla giriş: Vault, hesabın gerçek olduğunu Kubernetes API'sine sorar
  vault auth list | grep -q '^kubernetes/' || vault auth enable kubernetes
  vault write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc

  # Her namespace'in hesabı sadece kendi kaydını okur
  allow devsecops devsecops/postgres
  allow falco falco/slack
  allow monitoring monitoring/slack

  # Mevcut değerler sadece Vault'ta kayıt yoksa kopyalanır
  vault kv get -mount=secret devsecops/postgres > /dev/null 2>&1 ||
    printf '%s' "$POSTGRES" | base64 -d | vault kv put -mount=secret devsecops/postgres password=-
  vault kv get -mount=secret falco/slack > /dev/null 2>&1 ||
    printf '%s' "$SLACK" | base64 -d | vault kv put -mount=secret falco/slack SLACK_WEBHOOKURL=-

  echo "Vault hazır"
}

# allow <namespace> <kayıt>
allow() {
  printf 'path "secret/data/%s" {\n  capabilities = ["read"]\n}\n' "$2" | vault policy write "$1" -
  vault write "auth/kubernetes/role/$1" \
    bound_service_account_names=vault-sync \
    bound_service_account_namespaces="$1" \
    audience=vault \
    token_policies="$1" \
    token_ttl=1h
}

main < /dev/null
SCRIPT
} | kubectl -n vault exec -i vault-0 -- sh -s
