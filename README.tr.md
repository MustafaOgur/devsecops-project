# DevSecOps Projesi

[English](README.md) | **Türkçe**

Küçük bir web uygulamasını, her adımında güvenlik kontrolü olan bir pipeline ile koddan Kubernetes'e taşıyan proje. Uygulama bilerek basit bir yapılacaklar listesi: odak noktası CI/CD pipeline'ı ve uygulamanın çalıştığı cluster'ın güvenliği.

- **Deploy'dan önce:** gizli bilgiler, bağımlılıklar, kod, ayarlar ve image'lar kontrol edilir. Ciddi bir bulgu pipeline'ı durdurur.
- **Cluster'da:** uygulamanın pod'ları arasındaki trafik şifrelidir, bu pod'lara gelen her bağlantıya bir kuralın izin vermesi gerekir, gizli bilgiler Vault'tan gelir.
- **Deploy'dan sonra:** çalışan uygulama test edilir, şüpheli davranışlar Slack'e bildirilir, image'lar yeni açıklar için tekrar taranır.

## İçindekiler

- [Mimari](#mimari)
- [Pipeline](#pipeline)
- [Cluster güvenliği](#cluster-güvenliği)
- [İzleme ve uyarılar](#izleme-ve-uyarılar)
- [Zamanlanmış tarama](#zamanlanmış-tarama)
- [Tasarım kararları](#tasarım-kararları)
- [Nasıl çalıştırılır?](#nasıl-çalıştırılır)
- [Repo yapısı](#repo-yapısı)

## Mimari

```mermaid
flowchart LR
    dev["Geliştirici"] -->|"pull request"| github["GitHub"]
    github --> jenkins["Jenkins<br/>(Docker)"]
    jenkins -->|"image gönderir"| hub["Docker Hub"]
    jenkins -->|"deploy"| cluster
    hub -->|"image çekilir"| cluster
    jenkins -->|"build sonucu"| slack["Slack"]

    subgraph cluster["Kubernetes (tek VM)"]
        direction LR
        gateway["Istio Gateway"] -->|"mTLS"| frontend["Frontend<br/>React, Nginx"]
        frontend -->|"mTLS"| backend["Backend<br/>FastAPI"]
        backend -->|"mTLS"| postgres[("PostgreSQL")]
    end

    user["Kullanıcı"] -->|"HTTPS"| gateway
    cluster -->|"uyarılar"| slack
```

| Katman | Araçlar |
|---|---|
| Uygulama | React, Nginx, FastAPI, PostgreSQL |
| CI/CD | Jenkins (Multibranch Pipeline), Docker, Docker Hub, Kustomize |
| Altyapı | Vagrant, Ansible, kubeadm, containerd, Cilium |
| Ağ | Istio (ambient mod), Gateway API, cert-manager |
| Güvenlik | Gitleaks, Trivy, SonarQube, Conftest, ZAP, Vault, Falco, kube-bench, Kubescape |
| İzleme | Prometheus, Alertmanager, Grafana, Kiali, Slack |

## Pipeline

Her pull request kontrollerden geçer. Merge'den sonra `main` bunları tekrar çalıştırır, image'ları gönderir ve deploy eder. Pipeline'ın tanımı: [ci/Jenkinsfile](ci/Jenkinsfile).

| # | Aşama | Araç | Pipeline'ı ne durdurur? |
|---|---|---|---|
| 1 | Secret taraması | Gitleaks | Git geçmişinin herhangi bir yerinde gizli bilgi |
| 2 | Bağımlılık taraması (SCA) | Trivy | Bir pakette HIGH veya CRITICAL açık |
| 3 | Ayar taraması | Trivy | Dockerfile'larda veya Kubernetes dosyalarında HIGH veya CRITICAL yanlış ayar |
| 4 | Kural kontrolü | Conftest (OPA) | Projenin kendi [kurallarından](policy) birine uymamak |
| 5 | Veritabanı image'ının taranması | Trivy | Düzeltmesi olan HIGH veya CRITICAL açık |
| 6 | Unit testler * | pytest, Vitest | Başarısız test veya %80'in altında coverage |
| 7 | Mutation testleri * | cosmic-ray, Stryker | Koda eklenen hataların %90'ından azını yakalayan testler |
| 8 | Statik analiz (SAST) * | SonarQube Cloud | Quality Gate'ten geçememek |
| 9 | Image build ve tarama * | Docker, Trivy | Düzeltmesi olan HIGH veya CRITICAL açık |
| 10 | Image'ı gönderme * | Docker Hub | Sadece `main`'de |
| 11 | Deploy | kubectl | Sadece `main`'de. Başarısız deploy geri alınır |
| 12 | Smoke ve integration testleri | curl, Python | Sadece `main`'de. Başarısız test uygulamayı önceki sürüme döndürür |
| 13 | Dinamik tarama (DAST) | ZAP | Sadece `main`'de. Medium veya daha yüksek riskli bulgu |

\* `app/` değişmediyse atlanır: bu kontrollerden daha önce geçmiş olan image tekrar kullanılır.

![Jenkins'te bir main build'inin aşamaları](screenshots/jenkins-main.png)

*`app/` klasörünün değiştiği bir `main` build'i; bu yüzden testler, SonarQube ve image aşamaları çalıştı. O sırada cluster kapalıydı: pipeline build'i sarı (unstable) işaretledi, deploy ve ZAP aşamalarını atladı.*

Gitleaks ayrıca pre-commit hook'u olarak çalışır; gizli bilgi commit'lenmeden yakalanır.

**Tedarik zinciri**

- Image etiketleri commit numarasıdır; hangi kodun çalıştığı her zaman bellidir.
- Python paketleri hash kontrolüyle kurulur, npm kurulum script'leri kapalıdır.
- Trivy, Conftest, Kustomize, ZAP ve PostgreSQL image'ları digest ile sabitlenmiştir.
- Uygulamanın container'ları root olmadan çalışır.

## Cluster güvenliği

| Konu | Nasıl? |
|---|---|
| **Pod'lar arası şifreleme** | Istio, zorunlu mTLS: uygulamaya gelen şifresiz bağlantılar reddedilir |
| **Kim kiminle konuşabilir?** | Varsayılan olarak her şey yasaktır. Hem NetworkPolicy'de hem Istio AuthorizationPolicy'de sadece gateway → frontend → backend → veritabanı yolu açıktır |
| **Dışarıdan giriş** | Gateway API ile tek HTTPS girişi. Sertifikayı cert-manager üretir ve yeniler |
| **Gizli bilgiler** | Vault'ta durur, Vault Secrets Operator ile Kubernetes'e aktarılır. Kubernetes Secret'ları etcd'de şifrelidir |
| **Pod yetkileri** | Uygulamanın namespace'i `restricted` Pod Security seviyesini kullanır |
| **Jenkins'in yetkileri** | Sadece uygulamanın namespace'inde geçerli ayrı bir hesap. Secret okuyamaz, kaynak silemez |
| **Çalışma anında tespit** | Falco çalışan container'ları izler. İki kural bu projeye özeldir, örneğin "uygulama pod'unda ağ aracı başlatıldı" |
| **Cluster ayarları** | kube-bench (CIS Benchmark) ve Kubescape (NSA rehberi). Kabul edilen Kubescape bulguları gerekçeleriyle [policy/kubescape-exceptions.json](policy/kubescape-exceptions.json) dosyasındadır |

## İzleme ve uyarılar

- **Prometheus** Istio'dan metrik toplar, **Grafana** bunları grafik olarak çizer, **Kiali** pod'lar arasındaki trafiği harita olarak gösterir.
- Bütün uyarılar tek bir Slack kanalına gider:

| Kaynak | Mesaj |
|---|---|
| Jenkins | Her `main` build'inin ve her zamanlanmış taramanın sonucu |
| Falco | Çalışan bir container'da şüpheli davranış |
| Alertmanager | İzlenen bir bileşen kapandı, gateway çok fazla hata döndürüyor veya şifresiz trafik görüldü |

Kiali bir isteğin izlediği yolu gösterir. Kilit simgeleri, bağlantının mTLS ile şifreli olduğu anlamına gelir:

![Kiali'de mTLS kilitleriyle trafik haritası](screenshots/kiali.png)

Grafana, service mesh'teki istekleri ve hataları gösterir:

![Grafana'da Istio Mesh panosu](screenshots/grafana.png)

Bir denemeden gelen Falco uyarısı. Frontend pod'unda `wget` başlatıldı:

<img src="screenshots/slack-falco.png" alt="Slack'te Falco uyarısı" width="500">

## Zamanlanmış tarama

Kod değişmese bile her gün yeni açıklar yayınlanır. İkinci bir pipeline, [ci/Jenkinsfile.scheduled](ci/Jenkinsfile.scheduled), zaten kullanımda olanları tekrar tarar:

| Ne? | HIGH veya CRITICAL bulguda |
|---|---|
| Uygulama paketleri | Build kırılır |
| Backend, frontend ve PostgreSQL image'ları (düzeltmesi varsa) | Build kırılır |
| Cluster araçlarının image'ları (Istio, Cilium, Vault, Falco, Prometheus ve diğerleri) | Sadece rapor ve Slack mesajı |

Burada sadece sonucu kod değişmeden değişebilen taramalar var. SAST ve DAST, kod değişince ana pipeline'da çalışır.

**İlk sonuç:** tarama, Vault Secrets Operator ile gelen `kube-rbac-proxy` image'ında 3 kritik açık buldu. Bu image yükseltildikten sonraki tarama:

| 24 image | İlk tarama | Yükseltmeden sonra |
|---|---|---|
| Critical | 3 | **0** |
| High (tekrarsız) | 70 | **21** |

![Jenkins'te zamanlanmış taramanın aşamaları](screenshots/jenkins-scheduled-scan.png)

<img src="screenshots/slack-scheduled-scan.png" alt="Slack'te zamanlanmış tarama sonucu" width="450">

## Tasarım kararları

| Karar | Neden? |
|---|---|
| **Aşamaların çoğu sırayla çalışır** | Jenkins ve cluster, 12 GB RAM'li tek bir bilgisayarı paylaşıyor. Sadece backend ve frontend testleri paralel çalışır. Ayrı build makineleri olsaydı taramalar da paralel çalışırdı |
| **Tek ortam** | Tek node'lu cluster test ortamıdır. Production ortamı olsaydı aynı image, elle verilen bir onaydan sonra oraya kurulurdu |
| **Jenkins doğrudan deploy eder, GitOps yok** | Tek uygulama ve tek cluster için ek bileşenler, kullanacakları belleğe değmezdi. Daha çok cluster olsaydı Argo CD daha iyi bir seçim olurdu |
| **Istio ambient modu, sidecar yok** | Her pod'a ek container girmez, bu yüzden daha az bellek kullanır |
| **Cluster araçlarındaki bulgular build'i kırmaz** | Bu image'ları başka ekipler üretiyor. Çözüm, aracı yükseltmektir |
| **Zamanlanmış tarama image sürümlerini Ansible dosyalarından okur** | Her şey koddan kurulur ve Jenkins'e ek cluster yetkisi gerekmez. Cluster'da elle yapılan değişiklikleri göremez; production'da çalışan image'ları Trivy Operator tarardı |
| **Vault'un kilidi elle açılır** | Otomatik açma için bulut KMS gibi harici bir anahtar servisi gerekir |

## Nasıl çalıştırılır?

### Sadece uygulama

Docker gerekir.

```bash
cd app
docker compose up --build
```

Adres: http://localhost:3000

### Projenin tamamı

Bilgisayarda VirtualBox, Vagrant ve Docker; ayrıca Ansible ve kubectl kurulu Linux, macOS veya WSL gerekir. VM 3 CPU ve 5 GB RAM kullanır.

> Bileşenler çalışan bir cluster'a tek tek eklendi. Aşağıdaki sıranın tamamı, boş bir cluster'da baştan sona henüz denenmedi.

**1. VM'i oluşturun.** Ansible bu anahtarla bağlanır:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/k8s-lab -N ""
mkdir -p infra/vagrant/ssh
cp ~/.ssh/k8s-lab.pub infra/vagrant/ssh/
```

```bash
cd infra/vagrant
vagrant up
```

**2. Cluster'ı kurun** (`infra` klasöründe; `make help` bütün komutları listeler):

```bash
make kubeadm              # Kubernetes, Cilium, disk, Istio, HTTPS gateway
make kubeadm-kubeconfig   # kubectl erişimi
make jenkins-account      # uygulamanın namespace'i ve Jenkins hesabı
```

**3. Veritabanı parolasını oluşturun.** Bir kez oluşturulur ve hiçbir dosyaya yazılmaz:

```bash
export KUBECONFIG=~/.kube/config-devsecops
kubectl create secret generic postgres-credentials -n devsecops \
  --from-literal=password="$(openssl rand -hex 24)"
```

**4. Güvenlik ve izleme araçlarını kurun:**

```bash
make falco-slack    # Falco'nun Slack webhook adresini sorar
make falco
make monitoring     # Prometheus, Alertmanager, Grafana, Kiali
make vault
make vault-init     # unseal key ve root token'ı bir kez gösterir: parola yöneticisine kaydedin
make vault-unseal   # VM her açıldığında da gerekir
make vault-setup    # root token'ı sorar
```

Prometheus uyarıları için `make vault-ui` ile Vault'u açın ve Slack webhook adresini `secret/monitoring/slack` kaydına, `url` anahtarıyla ekleyin.

**5. Jenkins'i başlatın:**

```bash
cd ci/jenkins
docker compose up -d --build
```

http://localhost:8080 adresini açın ve şu kimlik bilgilerini ekleyin:

| ID | Tür | Değer |
|---|---|---|
| `github-credentials` | Username with password | GitHub kullanıcısı ve token'ı |
| `sonarcloud-token` | Secret text | SonarQube Cloud token'ı |
| `dockerhub-credentials` | Username with password | Docker Hub kullanıcısı ve token'ı |
| `k8s-deployer-token` | Secret text | `kubectl create token jenkins-deployer -n devsecops --duration=2160h` |
| `k8s-ca` | Secret text | kubeconfig'deki `certificate-authority-data` |
| `slack-webhook` | Secret text | Jenkins'in Slack webhook adresi |

Sonra iki iş oluşturun:

| İş | Tür | Script path |
|---|---|---|
| `devsecops-project` | Multibranch Pipeline | `ci/Jenkinsfile` |
| `scheduled-scan` | Pipeline (`main` branch'i) | `ci/Jenkinsfile.scheduled` |

Kendi fork'unuzu kullanmak için `ci/`, `k8s/` ve `policy/` içindeki image adlarını (`mustafaoqr/devsecops-*`) ve `sonar-project.properties` içindeki organizasyon ve proje anahtarını değiştirin.

**6. Uygulamayı açın:** https://192.168.56.20:30443. Sertifikayı projenin kendi kök sertifikası imzaladığı için tarayıcı uyarı gösterir.

<img src="screenshots/app.png" alt="Yapılacaklar listesi uygulaması" width="700">

### Yararlı komutlar

| Komut | Ne yapar? |
|---|---|
| `make grafana` | Grafana'yı http://localhost:3000 adresinde açar, giriş bilgisini yazar |
| `make kiali` | Kiali'yi http://localhost:20001 adresinde açar |
| `make prometheus` | Prometheus'u http://localhost:9090 adresinde açar |
| `make kube-bench` | Cluster'ı CIS Benchmark'a göre kontrol eder |
| `make kubescape` | Çalışan uygulamaları NSA rehberine göre kontrol eder |

## Repo yapısı

| Klasör | İçerik |
|---|---|
| [app/](app) | FastAPI backend, React frontend, testleri ve Dockerfile'ları |
| [ci/](ci) | Pipeline'lar, deploy ve tarama script'leri, Jenkins kurulumu |
| [infra/](infra) | VM (Vagrant) ve bütün araçlarıyla cluster (Ansible) |
| [k8s/](k8s) | Uygulamanın Kubernetes dosyaları (Kustomize) |
| [policy/](policy) | Projeye özel güvenlik kuralları (OPA) ve kabul edilen Kubescape bulguları |
| [screenshots/](screenshots) | Bu dosyada kullanılan görseller |

Koddaki yorumlar Türkçedir.
