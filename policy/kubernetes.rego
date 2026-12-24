# Kubernetes dosyaları için projeye özel kurallar. deny bir mesaj üretirse pipeline kırılır.
package kubernetes

# Bizim image'larımız bu hesaptan gelir
own_registry := "docker.io/mustafaoqr/"

# Dışarıdan kullanılmasına izin verilen image'lar
allowed_external_images := {"docker.io/library/postgres"}

app_namespace := "devsecops"

resource := sprintf("%s/%s", [input.kind, input.metadata.name])

# Pod tanımı, kaynağın türüne göre farklı yerde durur
pod_spec := input.spec if input.kind == "Pod"

pod_spec := input.spec.template.spec if {
	input.kind in {"Deployment", "StatefulSet", "DaemonSet", "ReplicaSet", "Job"}
}

pod_spec := input.spec.jobTemplate.spec.template.spec if input.kind == "CronJob"

containers contains container if some container in pod_spec.containers

containers contains container if some container in pod_spec.initContainers

# Image sadece bizim hesabımızdan veya izinli listeden gelebilir
deny contains msg if {
	some container in containers
	not trusted_image(container.image)
	msg := sprintf("%s: '%s' izin verilen bir image değil: %s", [resource, container.name, container.image])
}

# Bizim image'larda etiket commit numarasıdır; hangi koddan üretildiği bellidir
deny contains msg if {
	some container in containers
	startswith(container.image, own_registry)
	not regex.match(`^[^:@]+:[0-9a-f]{12}(@sha256:[0-9a-f]{64})?$`, container.image)
	msg := sprintf("%s: '%s' image etiketi 12 karakterlik commit numarası olmalı: %s", [resource, container.name, container.image])
}

# Dışarıdan gelen image'larda digest zorunludur; içerik haberimiz olmadan değişemez
deny contains msg if {
	some container in containers
	image_name(container.image) in allowed_external_images
	not regex.match(`@sha256:[0-9a-f]{64}$`, container.image)
	msg := sprintf("%s: '%s' image'ı digest (@sha256:...) ile sabitlenmeli: %s", [resource, container.name, container.image])
}

# Dışarıya sadece frontend pod'ları açılabilir
deny contains msg if {
	input.kind == "Service"
	exposed_service
	object.get(input.spec, ["selector", "app"], "") != "frontend"
	msg := sprintf("%s: dışarıya sadece frontend açılabilir, type: ClusterIP kullanın", [resource])
}

# Container root çalışamaz
deny contains msg if {
	some container in containers
	not runs_as_non_root(container)
	msg := sprintf("%s: '%s' için runAsNonRoot: true gerekli", [resource, container.name])
}

# Bellek ve CPU sınırı zorunlu; tek pod bütün makineyi tüketemez
deny contains msg if {
	some container in containers
	some limit in ["memory", "cpu"]
	not container.resources.limits[limit]
	msg := sprintf("%s: '%s' için resources.limits.%s gerekli", [resource, container.name, limit])
}

# Repoya Secret yazılamaz
deny contains msg if {
	input.kind == "Secret"
	msg := sprintf("%s: Secret repoda durmaz, cluster'da oluşturulur", [resource])
}

# Şifre açık yazılamaz; Secret'tan okunmalı (secretKeyRef)
deny contains msg if {
	some container in containers
	some env in container.env
	plaintext_secret(env)
	msg := sprintf("%s: '%s' içindeki %s değeri açık yazılmış, secretKeyRef kullanın", [resource, container.name, env.name])
}

# Her kaynak uygulamanın namespace'inde olmalı
deny contains msg if {
	input.kind != "Namespace"
	object.get(input.metadata, "namespace", "") != app_namespace
	msg := sprintf("%s: namespace '%s' olmalı", [resource, app_namespace])
}

deny contains msg if {
	input.kind == "Namespace"
	input.metadata.name != app_namespace
	msg := sprintf("%s: sadece '%s' namespace'i oluşturulabilir", [resource, app_namespace])
}

# Sürekli çalışan container'larda sağlık kontrolü zorunlu
deny contains msg if {
	input.kind in {"Deployment", "StatefulSet", "DaemonSet"}
	some container in pod_spec.containers
	some probe in ["readinessProbe", "livenessProbe"]
	not container[probe]
	msg := sprintf("%s: '%s' için %s gerekli", [resource, container.name, probe])
}

# Image adresinin etiket ve digest olmadan hali
image_name(image) := regex.replace(split(image, "@")[0], `:[^:/]+$`, "")

trusted_image(image) if startswith(image, own_registry)

trusted_image(image) if image_name(image) in allowed_external_images

exposed_service if input.spec.type in {"NodePort", "LoadBalancer"}

exposed_service if count(input.spec.externalIPs) > 0

# Container'daki ayar pod'dakinden önceliklidir
runs_as_non_root(container) if container.securityContext.runAsNonRoot == true

runs_as_non_root(container) if {
	object.get(container, ["securityContext", "runAsNonRoot"], null) == null
	pod_spec.securityContext.runAsNonRoot == true
}

# Adı şifreye benzeyen değişkenin değeri dosyaya yazılmış
plaintext_secret(env) if {
	regex.match(`(?i)(password|passwd|secret|token|api_?key)`, env.name)
	not endswith(env.name, "_FILE")
	env.value != ""
	not variable_reference(env.value)
}

# Bağlantı adresinin içine şifre yazılmış: kullanici:sifre@sunucu
plaintext_secret(env) if {
	some match in regex.find_all_string_submatch_n(`://[^/:@]*:([^@/]+)@`, env.value, -1)
	not variable_reference(match[1])
}

# $(DEGISKEN): değeri Kubernetes başka bir değişkenden doldurur
variable_reference(value) if regex.match(`^\$\([A-Za-z0-9_]+\)$`, value)
