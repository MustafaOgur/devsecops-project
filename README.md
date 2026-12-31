# DevSecOps Project

**English** | [Türkçe](README.tr.md)

A small web application, delivered from code to Kubernetes through a pipeline with a security check at every step. The application is a simple todo list on purpose: the focus is the CI/CD pipeline and the security of the cluster it runs on.

- **Before deploy:** secrets, dependencies, code, configuration and images are checked. A serious finding stops the pipeline.
- **In the cluster:** traffic between the application's pods is encrypted, every connection to them must be allowed by a rule, and secrets come from Vault.
- **After deploy:** the running application is tested, suspicious behavior is reported to Slack, and images are scanned again for new vulnerabilities.

## Contents

- [Architecture](#architecture)
- [Pipeline](#pipeline)
- [Cluster security](#cluster-security)
- [Monitoring and alerts](#monitoring-and-alerts)
- [Scheduled scan](#scheduled-scan)
- [Design decisions](#design-decisions)
- [How to run](#how-to-run)
- [Repository structure](#repository-structure)

## Architecture

```mermaid
flowchart LR
    dev["Developer"] -->|"pull request"| github["GitHub"]
    github --> jenkins["Jenkins<br/>(Docker)"]
    jenkins -->|"push image"| hub["Docker Hub"]
    jenkins -->|"deploy"| cluster
    hub -->|"pull image"| cluster
    jenkins -->|"build result"| slack["Slack"]

    subgraph cluster["Kubernetes (one VM)"]
        direction LR
        gateway["Istio Gateway"] -->|"mTLS"| frontend["Frontend<br/>React, Nginx"]
        frontend -->|"mTLS"| backend["Backend<br/>FastAPI"]
        backend -->|"mTLS"| postgres[("PostgreSQL")]
    end

    user["User"] -->|"HTTPS"| gateway
    cluster -->|"alerts"| slack
```

| Layer | Tools |
|---|---|
| Application | React, Nginx, FastAPI, PostgreSQL |
| CI/CD | Jenkins (Multibranch Pipeline), Docker, Docker Hub, Kustomize |
| Infrastructure | Vagrant, Ansible, kubeadm, containerd, Cilium |
| Network | Istio (ambient mode), Gateway API, cert-manager |
| Security | Gitleaks, Trivy, SonarQube, Conftest, ZAP, Vault, Falco, kube-bench, Kubescape |
| Monitoring | Prometheus, Alertmanager, Grafana, Kiali, Slack |

## Pipeline

Every pull request goes through the checks. After the merge, `main` runs them again, pushes the images and deploys. The pipeline is defined in [ci/Jenkinsfile](ci/Jenkinsfile).

| # | Stage | Tool | What stops the pipeline? |
|---|---|---|---|
| 1 | Secret scan | Gitleaks | A secret anywhere in the git history |
| 2 | Dependency scan (SCA) | Trivy | A HIGH or CRITICAL vulnerability in a package |
| 3 | Configuration scan | Trivy | A HIGH or CRITICAL misconfiguration in Dockerfiles or Kubernetes files |
| 4 | Policy check | Conftest (OPA) | Breaking one of the project's own [rules](policy) |
| 5 | Database image scan | Trivy | A HIGH or CRITICAL vulnerability that has a fix |
| 6 | Unit tests * | pytest, Vitest | A failing test, or coverage under 80% |
| 7 | Mutation tests * | cosmic-ray, Stryker | Tests that catch less than 90% of the injected bugs |
| 8 | Static analysis (SAST) * | SonarQube Cloud | A failed Quality Gate |
| 9 | Image build and scan * | Docker, Trivy | A HIGH or CRITICAL vulnerability that has a fix |
| 10 | Image push * | Docker Hub | Only on `main` |
| 11 | Deploy | kubectl | Only on `main`. A failed deploy is rolled back |
| 12 | Smoke and integration tests | curl, Python | Only on `main`. A failed test rolls back the application |
| 13 | Dynamic scan (DAST) | ZAP | Only on `main`. A finding with Medium or higher risk |

\* Skipped when `app/` has not changed: the image that already passed these checks is used again.

![Stages of a main build in Jenkins](screenshots/jenkins-main.png)

*A `main` build where `app/` had changed, so the tests, SonarQube and the image stages ran. The cluster was turned off at that time: the pipeline marked the build as unstable and skipped the deploy and ZAP stages.*

Gitleaks also runs as a pre-commit hook, so a secret is caught before it is committed.

**Supply chain**

- Image tags are commit numbers, so it is always clear which code is running.
- Python packages are installed with hash checks, and npm install scripts are turned off.
- The Trivy, Conftest, Kustomize, ZAP and PostgreSQL images are pinned by digest.
- The application containers run without root.

## Cluster security

| Topic | How? |
|---|---|
| **Encryption between pods** | Istio with strict mTLS: unencrypted connections to the application are rejected |
| **Who can talk to whom?** | Everything is denied by default. Only gateway → frontend → backend → database is open, both in NetworkPolicy and in Istio AuthorizationPolicy |
| **Entry from outside** | One HTTPS entry point with Gateway API. cert-manager issues and renews the certificate |
| **Secrets** | Kept in Vault and synced to Kubernetes by the Vault Secrets Operator. Kubernetes Secrets are encrypted in etcd |
| **Pod permissions** | The application namespace uses the `restricted` Pod Security level |
| **Jenkins permissions** | A separate account, limited to the application namespace. It cannot read Secrets or delete resources |
| **Runtime detection** | Falco watches running containers. Two rules are written for this project, such as "a network tool was started in an application pod" |
| **Cluster settings** | kube-bench (CIS Benchmark) and Kubescape (NSA guide). Accepted Kubescape findings are listed with their reasons in [policy/kubescape-exceptions.json](policy/kubescape-exceptions.json) |

## Monitoring and alerts

- **Prometheus** collects metrics from Istio, **Grafana** draws them, and **Kiali** shows the traffic between pods as a map.
- All alerts go to one Slack channel:

| Source | Message |
|---|---|
| Jenkins | Result of each `main` build and each scheduled scan |
| Falco | Suspicious behavior in a running container |
| Alertmanager | A monitoring target is down, the gateway returns too many errors, or unencrypted traffic was seen |

Kiali shows the path of a request. The lock icons mean that the connection is encrypted with mTLS:

![Traffic map in Kiali with mTLS locks](screenshots/kiali.png)

Grafana shows the requests and errors in the service mesh:

![Istio Mesh dashboard in Grafana](screenshots/grafana.png)

A Falco alert from a test. `wget` was started in the frontend pod:

<img src="screenshots/slack-falco.png" alt="Falco alert in Slack" width="500">

## Scheduled scan

New vulnerabilities are published every day, even when the code does not change. A second pipeline, [ci/Jenkinsfile.scheduled](ci/Jenkinsfile.scheduled), scans again what is already in use:

| What? | On a HIGH or CRITICAL finding |
|---|---|
| Application packages | The build fails |
| Backend, frontend and PostgreSQL images (if a fix exists) | The build fails |
| Images of the cluster tools (Istio, Cilium, Vault, Falco, Prometheus and others) | Report and Slack message only |

Only scans whose result can change without a code change are here. SAST and DAST run in the main pipeline, when the code changes.

**First result:** the scan found 3 critical vulnerabilities in `kube-rbac-proxy`, an image that comes with the Vault Secrets Operator. After upgrading that image, the next scan showed:

| 24 images | First scan | After the upgrade |
|---|---|---|
| Critical | 3 | **0** |
| High (unique) | 70 | **21** |

![Stages of the scheduled scan in Jenkins](screenshots/jenkins-scheduled-scan.png)

<img src="screenshots/slack-scheduled-scan.png" alt="Scheduled scan result in Slack" width="450">

## Design decisions

| Decision | Reason |
|---|---|
| **Most stages run one after another** | Jenkins and the cluster share one computer with 12 GB of RAM. Only the backend and frontend tests run in parallel. With separate build agents, the scans would also run in parallel |
| **One environment** | The single-node cluster is the test environment. With a production environment, the same image would be deployed there after a manual approval |
| **Jenkins deploys directly, no GitOps** | For one application and one cluster, another set of controllers was not worth the memory. With more clusters, Argo CD would be a better choice |
| **Istio ambient mode, no sidecars** | No extra container in each pod, so it needs less memory |
| **Cluster tool findings do not fail the build** | These images are built by other teams. The solution is to upgrade the tool |
| **The scheduled scan reads image versions from the Ansible files** | Everything is installed from code, and Jenkins needs no extra access to the cluster. It cannot see manual changes in the cluster; in production, Trivy Operator would scan the running images |
| **Vault is unsealed by hand** | Automatic unsealing needs an external key service, such as a cloud KMS |

## How to run

### Only the application

Requires Docker.

```bash
cd app
docker compose up --build
```

Open http://localhost:3000.

### The whole project

Requires VirtualBox, Vagrant and Docker on the host, and Linux, macOS or WSL with Ansible and kubectl. The VM uses 3 CPUs and 5 GB of RAM.

> The components were added one by one to a running cluster. The full order below has not yet been tested from start to finish on an empty cluster.

**1. Create the VM.** Ansible connects with this key:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/k8s-lab -N ""
mkdir -p infra/vagrant/ssh
cp ~/.ssh/k8s-lab.pub infra/vagrant/ssh/
```

```bash
cd infra/vagrant
vagrant up
```

**2. Install the cluster** (in the `infra` folder; `make help` lists all commands):

```bash
make kubeadm              # Kubernetes, Cilium, storage, Istio, HTTPS gateway
make kubeadm-kubeconfig   # kubectl access
make jenkins-account      # application namespace and the Jenkins account
```

**3. Create the database password.** It is created once and never written to a file:

```bash
export KUBECONFIG=~/.kube/config-devsecops
kubectl create secret generic postgres-credentials -n devsecops \
  --from-literal=password="$(openssl rand -hex 24)"
```

**4. Install the security and monitoring tools:**

```bash
make falco-slack    # asks for the Slack webhook of Falco
make falco
make monitoring     # Prometheus, Alertmanager, Grafana, Kiali
make vault
make vault-init     # shows the unseal key and root token once: save them in a password manager
make vault-unseal   # also needed after every VM start
make vault-setup    # asks for the root token
```

For the Prometheus alerts, open Vault with `make vault-ui` and add the Slack webhook to `secret/monitoring/slack` with the key `url`.

**5. Start Jenkins:**

```bash
cd ci/jenkins
docker compose up -d --build
```

Open http://localhost:8080 and add these credentials:

| ID | Type | Value |
|---|---|---|
| `github-credentials` | Username with password | GitHub user and token |
| `sonarcloud-token` | Secret text | SonarQube Cloud token |
| `dockerhub-credentials` | Username with password | Docker Hub user and token |
| `k8s-deployer-token` | Secret text | `kubectl create token jenkins-deployer -n devsecops --duration=2160h` |
| `k8s-ca` | Secret text | `certificate-authority-data` from the kubeconfig |
| `slack-webhook` | Secret text | Slack webhook of Jenkins |

Then create two jobs:

| Job | Type | Script path |
|---|---|---|
| `devsecops-project` | Multibranch Pipeline | `ci/Jenkinsfile` |
| `scheduled-scan` | Pipeline (branch `main`) | `ci/Jenkinsfile.scheduled` |

To use your own fork, change the image names (`mustafaoqr/devsecops-*`) in `ci/`, `k8s/` and `policy/`, and the organization and project key in `sonar-project.properties`.

**6. Open the application:** https://192.168.56.20:30443. The browser shows a warning, because the certificate is signed by the project's own root certificate.

<img src="screenshots/app.png" alt="The todo application" width="700">

### Useful commands

| Command | What does it do? |
|---|---|
| `make grafana` | Opens Grafana on http://localhost:3000 and prints the login |
| `make kiali` | Opens Kiali on http://localhost:20001 |
| `make prometheus` | Opens Prometheus on http://localhost:9090 |
| `make kube-bench` | Checks the cluster against the CIS Benchmark |
| `make kubescape` | Checks the running workloads against the NSA guide |

## Repository structure

| Folder | Content |
|---|---|
| [app/](app) | FastAPI backend, React frontend, their tests and Dockerfiles |
| [ci/](ci) | Pipelines, deploy and scan scripts, Jenkins setup |
| [infra/](infra) | VM (Vagrant) and the cluster with all its tools (Ansible) |
| [k8s/](k8s) | Kubernetes files of the application (Kustomize) |
| [policy/](policy) | The project's own security rules (OPA) and accepted Kubescape findings |
| [screenshots/](screenshots) | Images used in this file |

Code comments are in Turkish.
