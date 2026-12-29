## Context

На `spike/alpine-dual-track` после merge `origin/master` есть kit
`branding/nida/` (wordmark SVG, WOFF, `nida.css`). Alpine dual-track
правки сохранены. Remote origin → `vlanit-com/nida-os`.

## Goals / Non-Goals

**Goals:** тёмный UI на всех этапах (installer/doctor/update/dialog) с
зелёными акцентами Nida; тёмный GRUB/Plymouth; полный rename
идентификаторов; labels compat; полный regress обоих треков.
(Светлый portal из Figma kit — справочник сайта; product GUI — dark.)


**Non-goals:** rename GitHub org; смена LVM VG/`vg0`; rewrite release tags;
симлинки `nida-*`→`nida-*` (кроме disk-label/cmdline compat где указано).

## Decisions

1. **UI dark / boot dark** — dark Nida tokens для GUI (`#0a0a0a` /
   `#141414` / `#F6F7FA`, accent `#6D9B0A` / `#BAD52A`); boot
   wordmark-on-dark + тот же зелёный (не золото `#e6b800`).

2. **Env** — `NIDA_BRANDING` primary; один релиз читать `VLANIT_BRANDING`.
   QEMU markers только `NIDA_*` (cmdline compat не обязателен).
3. **Labels** — писать `NIDA_OS` / `NIDA_EFI` / `NIDA-ESPB`; live/agent
   принимать и старые `NIDA_OS` / `NIDA_EFI` / `NIDA-ESPB`.
4. **Fonts** — WOFF в kit; в rootfs при сборке TTF/OTF или fallback DejaVu.
5. **PNG logos** — генерировать при сборке из SVG; в git только SVG/скрипты.
6. **Alpine Plymouth** — если GAP (нет plymouth в alpine live), зафиксировать
   в as-built; Debian path не ломать.

## Risks / Trade-offs

- NetSurf + custom fonts → fallback DejaVu в той же волне.
- Полный rename ломает внешние runbook → wiki/docs в той же волне.
- Merge master↔Alpine: большой diff; verify только после всех фаз.

## Migration Plan

Новые ISO/установки — только Nida идентификаторы. Полевые стики со
старыми labels ISO читаются один релиз. Старые теги/артефакты не трогать.

## Open Questions

- Нет: решения зафиксированы в plan file.
