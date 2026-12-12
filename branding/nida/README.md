# Nida brand kit for Nida OS

The product is now **Nida OS**: the operating system of **Nida Edge**, the telephony server in the client's office. One line to use under the name: «The phone system runs in your office, managed from the cloud.» («Телефонная система работает у вас в офисе, управляется из облака.») Call the device «Nida Edge» or «edge».

What to rename: the ISO file, os-release, the GRUB menu and boot splash, the installer and doctor screens, and every «Nida OS» string. The old `branding/nida-logo-on-dark.svg` gives way to the Nida wordmark below.

## Files

| Path | What |
|-|-|
| `logo/nida-wordmark-on-light.svg`, `logo/nida-wordmark-on-dark.svg` | The Nida wordmark, for light and dark backgrounds |
| `nida.css` | Colour and type tokens and base components, as the Nida client portal uses them |
| `fonts/` | Inter 400, 600, 700 and Bebas Neue 400 (WOFF), both under the SIL Open Font License 1.1 |

The full design reference (Figma spec and frames, portal prototype screens at phone and desktop width) is in the private repository `vlanit-com/nida-os-design`; you have access.

## 2. Colours

Product GUIs (installer / doctor / update) use a **dark** adaptation:
bg `#0a0a0a`, surface `#141414`, text `#F6F7FA`, accent `#6D9B0A` /
`#BAD52A`, logo `nida-wordmark-on-dark.svg`. See `docs/branding.md`.

The table below is the light portal kit (Figma / nida.css) for reference:

| Token | Hex | Use |
|-|-|-|
| `--bg` | #F6F7FA | Page background (Figma bg-page) |

| `--surface` | #FFFFFF | Cards, tiles, inputs, step bar |
| `--ink` | #141414 | Text, primary button fill (Figma text) |
| `--ink-2` | #333333 | Secondary text, hints (Figma text-2) |
| `--ink-3` | #64676E | Steps ahead, small upper-case states; 5.7:1 on white |
| `--line` | #E2E5EB | Borders and row rules |
| `--accent` | #4A6A06 | Green for text and links: 6.3:1 on white |
| `--accent-2` | #6D9B0A | Figma green: fills, selected borders, focus ring, the green second line of a headline, numerals. 3.3:1 on white, so only for fills, borders and text of 18 px bold or larger |
| `--accent-light` | #BAD52A | Gradient start; halo `rgba(186, 213, 42, .45)` on an accepted paper and the current status step |
| `--accent-soft` | #EEF4DC | Notes («Signed in again with your passkey») |
| `--err` | #A3261B | Error text |
| `--grad` | `linear-gradient(90deg, #BAD52A 0%, #6D9B0A 100%)` | 1 px underline under labels (Figma brand gradient) |
| `--panel` | `linear-gradient(270deg, #EFF2E6 16.08%, #EFEFEF 74.76%)` | Path panel, payment panel, result panel (Figma CTA panel) |

Fixed colours outside the tokens: paper tiers must #C62828, good to have #E07B00, optional #9AA0A8 (left border #C9CDD4); input and chip border #9AA0A8; selected tile and chip background #FBFDF6. The yellow line at the top of every capture (#FFF6D6) and the «Prototype:» links belong to the prototype walk.

## 3. Type

Two families: Inter (400, 600, 700) and Bebas Neue (400). Inputs use 16 px so phones do not zoom on focus.

| Role | Class | Font |
|-|-|-|
| Body | `body` | Inter 400, 16 px, line 1.45 |
| Headline | `h1` | Inter 700, 26 px, line 1.15; second line `.g` in `--accent-2` |
| Section heading | `h2` | Inter 700, 18 px, line 1.25 |
| Label above a heading | `.label` | Bebas Neue 400, 16 px, upper case, 1 px gradient underline 4 px below |
| Company space name | `.space` | Bebas Neue 400, 20 px, `--accent` |
| Sub-label in a panel | `.sub` | Bebas Neue 400, 15 px, `--accent` |
| Step numerals | `.num` | Bebas Neue 400, 34 px (28 px in lists), `--accent-2` |
| Price | `.price` | Inter 700, 22 px; unit in 13 px `--ink-2` |
| Hint | `.hint` | Inter 400, 13 px, `--ink-2` |
| State and page label | `.state`, `.bar .page` | Inter 500, 12 px, upper case |
| Step bar | `.stepper button` | Inter 500, 13 px; current step 700 |
| Button | `.btn` | Inter 600, 16 px |
