.PHONY: build test

build:
	bash build.sh

test: build
	bash -n dist/reinstall.sh
	shellcheck build.sh dist/reinstall.sh
	shellcheck -s busybox src/assets/partition.sh
	shellcheck -s sh src/assets/finish.sh src/assets/firstboot.sh src/assets/setup.sh
	bash tests/test.sh
	dist/reinstall.sh debian --help >/dev/null
	cd dist && sha256sum -c SHA256SUMS
