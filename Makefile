# Nida OS — сборка установочного ISO

.PHONY: all iso iso-alpine image test clean clean-old clean-tests help check unit \
	compliance-inventory compliance-check compliance-bundle compliance-verify compliance-audit \
	compliance-alpine-kit compliance-debian-kit compliance-sources \
	compliance-restore-copyrights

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

# Unit + cargo fmt/clippy/test rust/ + cargo test onboard. Без docker/ISO. Тот же набор, что CI pr-check.
unit:
	bash scripts/run-unit.sh

# Инвентаризация: ISO=dist/... или ROOTFS=... или OTA=... OUT=build/compliance
compliance-inventory:
	@mkdir -p "$${OUT:-build/compliance}"
	@if [ -n "$${ISO:-}" ]; then \
	  python3 scripts/compliance/inventory.py --iso "$$ISO" --out "$${OUT:-build/compliance}" \
	    $(if $(LICENSE_MAP),--license-map "$(LICENSE_MAP)",); \
	elif [ -n "$${ROOTFS:-}" ]; then \
	  python3 scripts/compliance/inventory.py --rootfs "$$ROOTFS" --out "$${OUT:-build/compliance}"; \
	elif [ -n "$${OTA:-}" ]; then \
	  python3 scripts/compliance/inventory.py --ota "$$OTA" --out "$${OUT:-build/compliance}"; \
	else \
	  echo "укажите ISO=, ROOTFS= или OTA="; exit 1; \
	fi

compliance-check:
	@python3 scripts/compliance/check.py --inventory "$${INVENTORY:-build/compliance/inventory.json}" \
	  --write-decisions --decisions "$${OUT:-build/compliance}/decisions.yaml" \
	  --out "$${OUT:-build/compliance}/check.json" \
	  $(if $(SOURCES_INDEX),--sources-index "$(SOURCES_INDEX)",) \
	  $(if $(ROOTFS),--rootfs "$(ROOTFS)",) \
	  $(if $(ALLOW_MISSING_SOURCE),--allow-missing-source,); \
	rc=$$?; \
	mode=$$(python3 -c 'import sys; sys.path.insert(0,"scripts/compliance"); from common import enforce_mode; print(enforce_mode())'); \
	if [ $$rc -ne 0 ]; then \
	  if [ "$$mode" = report ]; then \
	    echo "WARN compliance-check rc=$$rc enforce=report; отчёт записан, релиз не останавливаем"; \
	  else \
	    exit $$rc; \
	  fi; \
	fi

compliance-bundle:
	python3 scripts/compliance/bundle.py --inventory "$${INVENTORY:-build/compliance/inventory.json}" \
	  --out "$${OUT:-build/compliance}/bundle"

compliance-verify: compliance-check compliance-bundle
	@test -s "$${OUT:-build/compliance}/bundle/THIRD_PARTY_NOTICES.txt"
	@test -s "$${OUT:-build/compliance}/bundle/sources-index.json"
	@python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); raise SystemExit(0 if not d.get("missing_license") else 1)' \
	  "$${OUT:-build/compliance}/bundle/sources-index.json"; \
	rc=$$?; \
	mode=$$(python3 -c 'import sys; sys.path.insert(0,"scripts/compliance"); from common import enforce_mode; print(enforce_mode())'); \
	if [ $$rc -ne 0 ]; then \
	  if [ "$$mode" = report ]; then \
	    echo "WARN compliance-verify missing_license enforce=report; отчёт записан, релиз не останавливаем"; \
	  else \
	    exit $$rc; \
	  fi; \
	fi

compliance-audit:
	python3 scripts/compliance/audit.py
	python3 scripts/compliance/audit.py --health
	python3 scripts/compliance/restore.py
	python3 scripts/compliance/issues.py

compliance-restore-copyrights:
	@python3 scripts/compliance/restore_copyrights.py \
	  --inventory "$${INVENTORY:-build/compliance/inventory.json}" \
	  --copyright-dir "$${COPYRIGHT_DIR:-build/compliance/copyrights}" \
	  $(if $(FETCH),--fetch,) \
	  $(if $(OUT_INVENTORY),--out-inventory "$(OUT_INVENTORY)",); \
	rc=$$?; \
	mode=$$(python3 -c 'import sys; sys.path.insert(0,"scripts/compliance"); from common import enforce_mode; print(enforce_mode())'); \
	if [ $$rc -ne 0 ]; then \
	  if [ "$$mode" = report ]; then \
	    echo "WARN compliance-restore-copyrights rc=$$rc enforce=report; отчёт записан, релиз не останавливаем"; \
	  else \
	    exit $$rc; \
	  fi; \
	fi

compliance-sources:
	@python3 scripts/compliance/sources.py \
	  --inventory "$${INVENTORY:-build/compliance/inventory.json}" \
	  --out "$${OUT:-build/compliance}/sources-urls.json"; \
	rc=$$?; \
	mode=$$(python3 -c 'import sys; sys.path.insert(0,"scripts/compliance"); from common import enforce_mode; print(enforce_mode())'); \
	if [ $$rc -ne 0 ]; then \
	  if [ "$$mode" = report ]; then \
	    echo "WARN compliance-sources rc=$$rc enforce=report; отчёт записан, релиз не останавливаем"; \
	  else \
	    exit $$rc; \
	  fi; \
	fi

compliance-debian-kit:
	@python3 scripts/compliance/debian_kit.py \
	  --inventory "$${INVENTORY:-build/compliance-debian/inventory.json}" \
	  --out "$${OUT:-build/compliance-debian/kit}" \
	  $(if $(ISO),--iso "$(ISO)",) \
	  $(if $(COPYRIGHT_DIR),--copyright-dir "$(COPYRIGHT_DIR)",) \
	  $(if $(LICENSE_MAP),--license-map "$(LICENSE_MAP)",) \
	  $(if $(ISO_SHA256),--iso-sha256 "$(ISO_SHA256)",) \
	  $(if $(FONT_LICENSES),--font-licenses "$(FONT_LICENSES)",); \
	rc=$$?; \
	mode=$$(python3 -c 'import sys; sys.path.insert(0,"scripts/compliance"); from common import enforce_mode; print(enforce_mode())'); \
	if [ $$rc -ne 0 ]; then \
	  if [ "$$mode" = report ]; then \
	    echo "WARN compliance-debian-kit rc=$$rc enforce=report; отчёт записан, релиз не останавливаем"; \
	  else \
	    exit $$rc; \
	  fi; \
	fi

compliance-alpine-kit:
	@python3 scripts/compliance/alpine_kit.py \
	  --inventory "$${INVENTORY:-build/compliance-alpine/inventory.json}" \
	  --out "$${OUT:-build/compliance-alpine/kit}" \
	  $(if $(FETCH),--fetch,) \
	  $(if $(ISO_SHA256),--iso-sha256 "$(ISO_SHA256)",) \
	  $(if $(FONT_LICENSES),--font-licenses "$(FONT_LICENSES)",); \
	rc=$$?; \
	mode=$$(python3 -c 'import sys; sys.path.insert(0,"scripts/compliance"); from common import enforce_mode; print(enforce_mode())'); \
	if [ $$rc -ne 0 ]; then \
	  if [ "$$mode" = report ]; then \
	    echo "WARN compliance-alpine-kit rc=$$rc enforce=report; отчёт записан, релиз не останавливаем"; \
	  else \
	    exit $$rc; \
	  fi; \
	fi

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
	@echo "  make unit        — tests/unit + cargo fmt/clippy/test (CI pr-check)"
	@echo "  make compliance-inventory ISO=dist/....iso — состав ISO для лицензий"
	@echo "  make compliance-check — политика лицензий по inventory.json"
	@echo "  make test        — тесты в QEMU/KVM (scripts/test-qemu.sh)"
	@echo "  make test-alpine — QEMU install для Alpine ISO"
	@echo "  make clean       — очистка сборочных каталогов (не трогает payload и tools)"
	@echo "  make clean-old   — после проверки: убрать ISO прошлых версий, текущую оставить"
	@echo ""
	@echo "Ключевые артефакты:"
	@echo "  build/payload/mikopbx.tar.zst — контейнерный образ MikoPBX"
	@echo "  dist/Nida-OS-<version>-amd64.iso — итоговый ISO"
