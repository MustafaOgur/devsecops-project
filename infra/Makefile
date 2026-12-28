# Run on the control machine (WSL, Linux or macOS).
# VMs are managed with Vagrant on the Windows side; see README.

SHELL := /bin/bash
.DEFAULT_GOAL := help

ANSIBLE_DIR := ansible
# Ansible ignores ansible.cfg in world-writable directories such as /mnt/c
export ANSIBLE_CONFIG := $(CURDIR)/$(ANSIBLE_DIR)/ansible.cfg
# kubectl komutları bu projenin cluster'ını kullanır (dosyayı kubeconfig.yml yazar)
export KUBECONFIG := $(HOME)/.kube/config-devsecops

PLAYBOOKS := site.yml kubeconfig.yml jenkins.yml kube-bench.yml

.PHONY: help ping check kubeadm kubeadm-kubeconfig jenkins-account kube-bench nodes pods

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

nodes: ## List nodes
	kubectl get nodes -o wide

pods: ## List all pods
	kubectl get pods -A -o wide
