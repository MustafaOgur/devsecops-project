# Dockerfile'lar için projeye özel kurallar. deny bir mesaj üretirse pipeline kırılır.
package dockerfile

allowed_base_images := {"python", "node", "nginx"}

# Aynı Dockerfile'daki aşamaların adları (FROM ... AS build)
stages contains lower(command.Value[2]) if {
	some command in input
	command.Cmd == "from"
	lower(command.Value[1]) == "as"
}

# Base image sadece izin verilen resmi image'lardan olabilir
deny contains msg if {
	some command in input
	command.Cmd == "from"
	not allowed_source(command.Value[0])
	msg := sprintf("Base image izin verilenlerden değil: %s", [command.Value[0]])
}

# Başka bir image'dan dosya kopyalamak da o image'a güvenmektir
deny contains msg if {
	some command in input
	command.Cmd == "copy"
	some flag in command.Flags
	startswith(flag, "--from=")
	source := trim_prefix(flag, "--from=")
	not allowed_source(source)
	msg := sprintf("COPY --from ile kullanılan image izin verilenlerden değil: %s", [source])
}

# ADD internetten dosya indirebilir ve arşiv açar; COPY sadece kopyalar
deny contains msg if {
	some command in input
	command.Cmd == "add"
	msg := sprintf("ADD yerine COPY kullanın: ADD %s", [concat(" ", command.Value)])
}

# İnternetten indirilen script içeriği görülmeden çalıştırılamaz
deny contains msg if {
	some command in input
	command.Cmd == "run"
	line := concat(" ", command.Value)
	some pattern in download_and_run
	regex.match(pattern, line)
	msg := sprintf("İndirilen script doğrudan çalıştırılamaz: %s", [line])
}

download_and_run := [
	# curl ... | sh
	`(?s)\b(curl|wget)\b.*\|\s*(sudo\s+)?(\S*/)?((ba|da|z)?sh|python3?|node)\b`,
	# sh -c "$(curl ...)" ve bash <(curl ...)
	`(?s)\b(ba|da|z)?sh\b.*(\$\(|<\()\s*(curl|wget)\b`,
]

allowed_source(image) if lower(image) in stages

# Aşama numarası (COPY --from=0)
allowed_source(image) if regex.match(`^[0-9]+$`, image)

allowed_source(image) if {
	name := regex.replace(split(image, "@")[0], `:[^:/]+$`, "")
	trim_prefix(name, "docker.io/library/") in allowed_base_images
}
