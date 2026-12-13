.PHONY: build test
export PYTHONDONTWRITEBYTECODE = 1

build:
	mkdir -p dist
	python3 -m zipapp src -c -p '/usr/bin/env python3' -o dist/debian13-dd
	cd dist && sha256sum debian13-dd > SHA256SUMS

test: build
	shellcheck -s busybox src/assets/partition.sh
	shellcheck -s sh src/assets/finish.sh src/assets/firstboot.sh src/assets/setup.sh
	PYTHONPATH=src python3 -m unittest discover -s tests -v
	dist/debian13-dd prepare --help >/dev/null
	cd dist && sha256sum -c SHA256SUMS
