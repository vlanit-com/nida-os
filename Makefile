# Nida OS — сборка установочного ISO

.PHONY: all iso iso-alpine image test clean clean-old clean-tests help check unit

all: iso

# Полная сборка ISO. Сборка ВСЕГДА внутри привилегированного build-контейнера
# Debian 13 (root внутри контейнера): сборка на хосте под обычным
# пользователем приводит к rootfs с uid 1000 и неработающему sudo (полевой
# дефект 1.2.4, см. docs/specs/1.2.9-field-fixes.md).
iso: check image
	docker run --rm --privileged -v "$$PWD:/build" nida-build:1.2 bash scripts/build.sh

# build-контейнер (scripts/Dockerfile.build); 1.2 = +cargo/rustc для nida-tui
image:
	docker build -q -t nida-build:1.2 -f scripts/Dockerfile.build scripts/ >/dev/null

# Alpine-трек ISO (OpenRC + apk). Не трогает семантику make iso (Debian).
iso-alpine: check
	@test -f build/payload/mikopbx.tar.zst || bash scripts/pull-mikopbx.sh
	bash scripts/alpine/build.sh

# Автоматизированные тесты в QEMU/KVM
test: check
	bash scripts/test-qemu.sh

# QEMU install для Alpine ISO (если dist/*alpine*.iso есть)
test-alpine: check
	@VER=$$(sed -n 's/^  version: //p' config/build.yaml | head -1 | tr -d '"'); \
	  ISO="dist/Nida-OS-$$VER-alpine-amd64.iso"; \
	  [ -f "$$ISO" ] || ISO=$$(ls -1v dist/Nida-OS-*-alpine-amd64.iso 2>/dev/null | tail -1); \
	  test -f "$$ISO" || { echo "нет Alpine ISO — make iso-alpine"; exit 1; }; \
	  NIDA_TEST_ISO="$$ISO" bash scripts/test-qemu.sh install

check:
	@command -v docker >/dev/null || { echo "ERROR: нужен docker (build host)"; exit 1; }
	@docker info >/dev/null 2>&1 || { echo "ERROR: docker daemon недоступен"; exit 1; }
	@test -f build/payload/mikopbx.tar.zst || { echo "NOTE: payload MikoPBX отсутствует, будет выполнен scripts/pull-mikopbx.sh"; }

# Unit + cargo test onboard. Без docker/ISO. Тот же набор, что CI pr-check.
unit:
	bash scripts/run-unit.sh

clean:
	rm -rf build/rootfs build/live build/iso-staging build/initramfs
	rm -f build/*.log dist/*.iso dist/*.sha256

# После успешной проверки: ISO прошлых версий. Текущая версия и payload остаются.
clean-old:
	bash scripts/clean-old-versions.sh

# чистка тестовых прогонов (оставляет 3 последних dated; KEEP_RUNS=N для Override).
# alpine-walk_* / walk-theme_* / walk_* — shot-скрипты, не матчят 2* → удаляем все.
clean-tests:
	@ls -1dt build/qemu/2* 2>/dev/null | tail -n +4 | xargs -r rm -rf
	@rm -rf build/qemu/alpine-walk_* build/qemu/walk-theme_* build/qemu/walk_*
	@rm -f /tmp/nida-*-usb-*.raw /tmp/nida-*-pkg-*
	@echo "тестовые прогоны очищены"

help:
	@echo "Nida OS build system"
	@echo ""
	@echo "  make iso         — полная сборка Debian ISO (scripts/build.sh)"
	@echo "  make iso-alpine  — сборка Alpine-трек ISO (scripts/alpine/build.sh)"
	@echo "  make unit        — tests/unit + cargo test onboard (CI pr-check)"
	@echo "  make test        — тесты в QEMU/KVM (scripts/test-qemu.sh)"
	@echo "  make test-alpine — QEMU install для Alpine ISO"
	@echo "  make clean       — очистка сборочных каталогов (не трогает payload и tools)"
	@echo "  make clean-old   — после проверки: убрать ISO прошлых версий, текущую оставить"
	@echo ""
	@echo "Ключевые артефакты:"
	@echo "  build/payload/mikopbx.tar.zst — контейнерный образ MikoPBX"
	@echo "  dist/Nida-OS-1.3.3-amd64.iso — итоговый ISO"
