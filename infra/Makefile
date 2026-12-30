# Run on the control machine (WSL, Linux or macOS).
# VMs are managed with Vagrant on the Windows side; see README.

SHELL := /bin/bash
.DEFAULT_GOAL := help

ANSIBLE_DIR := ansible
# Ansible ignores ansible.cfg in world-writable directories such as /mnt/c
export ANSIBLE_CONFIG := $(CURDIR)/$(ANSIBLE_DIR)/ansible.cfg
# kubectl komutları bu projenin cluster'ını kullanır (dosyayı kubeconfig.yml yazar)
export KUBECONFIG := $(HOME)/.kube/config-devsecops

PLAYBOOKS := site.yml kubeconfig.yml jenkins.yml kube-bench.yml monitoring.yml falco.yml kubescape.yml vault.yml

.PHONY: help ping check kubeadm kubeadm-kubeconfig jenkins-account kube-bench kubescape monitoring grafana kiali prometheus falco-slack falco vault vault-init vault-unseal vault-setup vault-ui nodes pods

help: ## List available commands
	@grep -E '^[a-zA-Z0-9_-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

ping: ## Test Ansible connectivity to all nodes
	cd $(ANSIBLE_DIR) && ansible all -m ping

check: ## Check playbook syntax
	cd $(ANSIBLE_DIR) && for p in $(PLAYBOOKS); do ansible-playbook "$$p" --syntax-check || exit 1; done

kubeadm: ## Full install with kubeadm, containerd, Cilium, storage, Istio and HTTPS gateway
	cd $(ANSIBLE_DIR) && ansible-playbook site.yml

kubeadm-kubeconfig: ## Set up kubeconfig and kubectl for the kubeadm cluster
	cd $(ANSIBLE_DIR) && ansible-playbook kubeconfig.yml

jenkins-account: ## Create the application namespace and the Jenkins deploy account
	cd $(ANSIBLE_DIR) && ansible-playbook jenkins.yml

kube-bench: ## Check the cluster against the CIS Kubernetes Benchmark
	cd $(ANSIBLE_DIR) && ansible-playbook kube-bench.yml

kubescape: ## Scan the running workloads against the NSA Kubernetes guide
	cd $(ANSIBLE_DIR) && ansible-playbook kubescape.yml

monitoring: ## Install Prometheus, Grafana and Kiali
	cd $(ANSIBLE_DIR) && ansible-playbook monitoring.yml

grafana: ## Open Grafana on http://localhost:3000 (Ctrl+C to stop)
	@echo "http://localhost:3000  user: admin  password: $$(kubectl -n monitoring get secret grafana -o jsonpath='{.data.admin-password}' | base64 -d)"
	kubectl -n monitoring port-forward svc/grafana 3000:80

kiali: ## Open Kiali on http://localhost:20001 (Ctrl+C to stop)
	kubectl -n monitoring port-forward svc/kiali 20001:20001

prometheus: ## Open Prometheus on http://localhost:9090 (Ctrl+C to stop)
	kubectl -n monitoring port-forward svc/prometheus-server 9090:80

# Adres ekranda görünmez ve dosyaya yazılmaz; doğrudan cluster'daki Secret'a gider
falco-slack: ## Save the Slack webhook address for Falco alerts (asks for it)
	@kubectl apply -f $(ANSIBLE_DIR)/roles/falco/files/namespace.yaml > /dev/null
	@read -rsp "Slack webhook: " url && echo && [[ "$$url" == https://hooks.slack.com/* ]] \
		|| { echo "Adres https://hooks.slack.com/ ile başlamalı"; exit 1; }; \
	printf '%s' "$$url" | kubectl -n falco create secret generic falco-slack \
		--from-file=SLACK_WEBHOOKURL=/dev/stdin --dry-run=client -o yaml \
		| kubectl apply --server-side -f -

falco: ## Install Falco (run falco-slack first)
	cd $(ANSIBLE_DIR) && ansible-playbook falco.yml

vault: ## Install Vault and the operator that syncs its secrets to Kubernetes
	cd $(ANSIBLE_DIR) && ansible-playbook vault.yml

# Anahtar ve token bir kez gösterilir; ikisi de parola yöneticisine kaydedilir
vault-init: ## Create the Vault unseal key and root token (only once)
	kubectl -n vault exec vault-0 -- vault operator init -key-shares=1 -key-threshold=1

vault-unseal: ## Unlock Vault after every VM start (asks for the unseal key)
	kubectl -n vault exec -it vault-0 -- vault operator unseal

vault-setup: ## Configure Vault and copy the existing secrets (asks for the root token)
	@bash $(ANSIBLE_DIR)/roles/vault/files/setup.sh

vault-ui: ## Open Vault on https://localhost:8200 (Ctrl+C to stop)
	kubectl -n vault port-forward svc/vault 8200:8200

nodes: ## List nodes
	kubectl get nodes -o wide

pods: ## List all pods
	kubectl get pods -A -o wide
