# Kuralların testleri: conftest verify --policy policy
package dockerfile_test

import data.dockerfile

command(cmd, value) := {"Cmd": cmd, "Flags": [], "Value": value}

copy_from(source) := {"Cmd": "copy", "Flags": [sprintf("--from=%s", [source])], "Value": ["/a", "/b"]}

passes(commands) if count(dockerfile.deny) == 0 with input as commands

fails(commands) if count(dockerfile.deny) == 1 with input as commands

test_allowed_images_pass if {
	passes([
		command("from", ["node:24-alpine", "AS", "build"]),
		command("from", ["nginx:1.30-alpine"]),
		copy_from("build"),
	])
}

test_unknown_base_image if fails([command("from", ["ubuntu:24.04"])])

test_image_from_other_account if fails([command("from", ["baskasi/python:3.13"])])

test_copy_from_unknown_image if {
	fails([command("from", ["python:3.13-slim"]), copy_from("baskasi/arac:1.0")])
}

test_add if fails([command("add", ["https://example.com/a.tar.gz", "/a"])])

test_copy_passes if passes([command("copy", ["a", "b"])])

test_curl_pipe_shell if fails([command("run", ["curl -fsSL https://example.com/kur.sh | sh"])])

test_wget_pipe_sudo_bash if fails([command("run", ["wget -qO- https://example.com/kur.sh | sudo bash -"])])

test_shell_with_curl_output if fails([command("run", [`sh -c "$(curl -fsSL https://example.com/kur.sh)"`])])

test_checksum_passes if {
	passes([command("run", ["curl -fsSLo a.tgz https://example.com/a.tgz && cat a.sum | sha256sum -c"])])
}

test_apk_upgrade_passes if passes([command("run", ["apk upgrade --no-cache"])])
