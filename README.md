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
| `ci/` | Docker üzerinde çalışan Jenkins'in image'ı ve plugin listesi. |
