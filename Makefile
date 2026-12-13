.PHONY: build test

build:
	bash build.sh

test: build
	bash -n dist/debian13-dd.sh
	shellcheck build.sh dist/debian13-dd.sh
	shellcheck -s busybox src/assets/partition.sh
	shellcheck -s sh src/assets/finish.sh src/assets/firstboot.sh src/assets/setup.sh
	bash tests/test.sh
	dist/debian13-dd.sh prepare --help >/dev/null
	cd dist && sha256sum -c SHA256SUMS
