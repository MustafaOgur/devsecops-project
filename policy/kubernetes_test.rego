# Kuralların testleri: conftest verify --policy policy
# Her kural için hatalı örneğin yakalandığı, doğru örneğin geçtiği denenir.
package kubernetes_test

import data.kubernetes

digest := "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

good_container := {
	"name": "app",
	"image": "docker.io/mustafaoqr/devsecops-backend:0123456789ab",
	"env": [
		{"name": "DB_PASSWORD", "valueFrom": {"secretKeyRef": {"name": "db", "key": "password"}}},
		{"name": "DATABASE_URL", "value": "postgresql://todo:$(DB_PASSWORD)@postgres:5432/todo"},
	],
	"securityContext": {"runAsNonRoot": true},
	"resources": {"limits": {"memory": "128Mi", "cpu": "100m"}},
	"readinessProbe": {"httpGet": {"path": "/", "port": 8000}},
	"livenessProbe": {"httpGet": {"path": "/", "port": 8000}},
}

deployment(container) := {
	"kind": "Deployment",
	"metadata": {"name": "app", "namespace": "devsecops"},
	"spec": {"template": {"spec": {"containers": [container]}}},
}

# Doğru örneğin tek alanı değiştirilir; sadece denenen kural mesaj üretmeli
changed(fields) := deployment(object.union(good_container, fields))

service(type, app) := {
	"kind": "Service",
	"metadata": {"name": app, "namespace": "devsecops"},
	"spec": {"type": type, "selector": {"app": app}},
}

only_error(resource, text) if {
	messages := kubernetes.deny with input as resource
	count(messages) == 1
	some message in messages
	contains(message, text)
}

test_good_deployment_passes if {
	count(kubernetes.deny) == 0 with input as deployment(good_container)
}

test_unknown_image if only_error(changed({"image": "docker.io/baskasi/app:0123456789ab"}), "izin verilen bir image değil")

test_lookalike_account if only_error(changed({"image": "docker.io/mustafaoqr-sahte/app:0123456789ab"}), "izin verilen bir image değil")

test_latest_tag if only_error(changed({"image": "docker.io/mustafaoqr/devsecops-backend:latest"}), "commit numarası")

test_missing_tag if only_error(changed({"image": "docker.io/mustafaoqr/devsecops-backend"}), "commit numarası")

test_external_without_digest if only_error(changed({"image": "docker.io/library/postgres:18-alpine"}), "digest")

test_external_with_digest_passes if {
	image := sprintf("docker.io/library/postgres:18-alpine@%s", [digest])
	count(kubernetes.deny) == 0 with input as changed({"image": image})
}

test_init_container_is_checked if {
	resource := object.union(
		deployment(good_container),
		{"spec": {"template": {"spec": {"initContainers": [object.union(good_container, {"name": "init", "image": "busybox"})]}}}},
	)
	only_error(resource, "'init' izin verilen bir image değil")
}

test_cronjob_is_checked if {
	resource := {
		"kind": "CronJob",
		"metadata": {"name": "job", "namespace": "devsecops"},
		"spec": {"jobTemplate": {"spec": {"template": {"spec": {"containers": [object.union(good_container, {"image": "busybox"})]}}}}},
	}
	only_error(resource, "izin verilen bir image değil")
}

test_exposed_database if only_error(service("NodePort", "postgres"), "doğrudan dışarıya açılamaz")

test_exposed_backend if only_error(service("LoadBalancer", "backend"), "doğrudan dışarıya açılamaz")

test_exposed_frontend if only_error(service("NodePort", "frontend"), "doğrudan dışarıya açılamaz")

test_internal_service_passes if {
	count(kubernetes.deny) == 0 with input as service("ClusterIP", "postgres")
}

test_root_container if only_error(changed({"securityContext": {"runAsNonRoot": false}}), "runAsNonRoot")

test_container_overrides_pod if {
	resource := object.union(
		changed({"securityContext": {"runAsNonRoot": false}}),
		{"spec": {"template": {"spec": {"securityContext": {"runAsNonRoot": true}}}}},
	)
	only_error(resource, "runAsNonRoot")
}

test_non_root_from_pod_passes if {
	resource := object.union(
		deployment(object.remove(good_container, ["securityContext"])),
		{"spec": {"template": {"spec": {"securityContext": {"runAsNonRoot": true}}}}},
	)
	count(kubernetes.deny) == 0 with input as resource
}

test_missing_limits if {
	messages := kubernetes.deny with input as deployment(object.remove(good_container, ["resources"]))
	count(messages) == 2
}

test_secret_in_repo if {
	only_error({"kind": "Secret", "metadata": {"name": "db", "namespace": "devsecops"}}, "Secret repoda durmaz")
}

test_plaintext_password if only_error(changed({"env": [{"name": "DB_PASSWORD", "value": "ornek"}]}), "açık yazılmış")

test_password_in_url if {
	only_error(changed({"env": [{"name": "DATABASE_URL", "value": "postgresql://todo:ornek@postgres:5432/todo"}]}), "açık yazılmış")
}

test_wrong_namespace if {
	resource := object.union(deployment(good_container), {"metadata": {"namespace": "default"}})
	only_error(resource, "namespace")
}

test_other_namespace_created if only_error({"kind": "Namespace", "metadata": {"name": "baska"}}, "oluşturulabilir")

test_missing_probes if {
	resource := deployment(object.remove(good_container, ["readinessProbe", "livenessProbe"]))
	messages := kubernetes.deny with input as resource
	count(messages) == 2
}
