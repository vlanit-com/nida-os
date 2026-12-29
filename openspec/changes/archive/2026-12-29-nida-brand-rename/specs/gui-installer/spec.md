## MODIFIED Requirements

### Requirement: Branding profiles

Визуальный бренд GUI (имя продукта, акцентный цвет, фон, логотип)
MUST загружаться из профиля брендинга. Активный профиль MUST
переключаться переменной окружения `NIDA_BRANDING` (compat один релиз:
`VLANIT_BRANDING`, если `NIDA_BRANDING` не задан) без пересборки логики
экранов. Смена профиля MUST менять логотип и цвета на всех экранах
мастера. Профиль по умолчанию MUST давать тёмную палитру Nida
(`--bg #0a0a0a`, surface `#141414`, text `#F6F7FA`, accent `#6D9B0A` /
`#BAD52A`) и `product_name` «Nida OS»; логотип — wordmark-on-dark.

#### Scenario: Default branding applied

- **WHEN** GUI стартует с профилем по умолчанию
- **THEN** страница содержит логотип Nida и тёмный фон профиля


#### Scenario: Alternate branding via env

- **WHEN** задан `NIDA_BRANDING=<name>` и каталог профиля существует
- **THEN** GUI использует логотип и цвета этого профиля

#### Scenario: Compat VLANIT_BRANDING

- **WHEN** `NIDA_BRANDING` не задан, а `VLANIT_BRANDING=<name>` задан и
  каталог профиля существует
- **THEN** GUI использует этот профиль
