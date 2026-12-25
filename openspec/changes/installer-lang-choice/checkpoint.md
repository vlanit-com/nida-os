# Checkpoint: installer-lang-choice

| Поле | Значение |
|---|---|
| OpenSpec change | installer-lang-choice |
| Stage | implement / language choice visible |
| Done (кратко) | Дефолт English; Русский остаётся. GUI: оба пункта видны сразу. GRUB: English первым, Русский вторым. MOTD следует языку. Каталог `ru.json` на месте. |
| Remaining (кратко) | archive не делать; issues не закрывать |
| Files touched | GUI radios, GRUB, MOTD en/ru, i18n catalog, deploy MOTD, docs, shots |
| Last verify | unit; Debian/Alpine ISO+QEMU install; Alpine walk GRUB/язык/TPM/WG/финиш/login |
| Blockers | нет для исходников; ISO в git не кладём |
| Next action | commit/push ветки |
