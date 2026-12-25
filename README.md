# DevSecOps Project

Bir web uygulamasının koddan Kubernetes'e uzanan teslimat hattına güvenlik kontrollerini adım adım ekleyen DevSecOps projesi. Uygulama bilerek basit tutuldu (todo listesi); odak noktası CI/CD hattındaki ve Kubernetes cluster'ındaki güvenlik kontrolleri.

> Proje geliştirme aşamasındadır.

## Repo Yapısı

| Klasör | İçerik |
|--------|--------|
| `app/` | FastAPI backend, React frontend ve PostgreSQL'den oluşan todo uygulaması; testleri, Dockerfile'ları ve yerelde çalıştırmak için Docker Compose dosyası. |
| `infra/` | Vagrant ile tek bir VirtualBox VM'i oluşturan ve Ansible ile üzerine kubeadm, containerd ve Cilium'dan oluşan Kubernetes cluster'ını kuran altyapı kodu. |
| `k8s/` | Uygulamayı cluster'a kuran Kubernetes dosyaları (Kustomize). |
| `policy/` | Dockerfile'lar ve Kubernetes dosyaları için projeye özel güvenlik kuralları (OPA Conftest). |
| `ci/` | Jenkins pipeline'ı, deploy script'i ve Docker üzerinde çalışan Jenkins'in kurulumu. |

## Ortam

Donanım kısıtı nedeniyle tek bir ortam vardır: tek node'lu cluster, test ortamı olarak kullanılır. `main`'e giren her değişiklik, kontrollerden geçtikten sonra buraya otomatik kurulur ve denenir. Deneme başarısız olursa önceki sürüme dönülür. Production ortamı olsaydı, burada denenen image'lar elle verilen bir onaydan sonra oraya kurulurdu.
