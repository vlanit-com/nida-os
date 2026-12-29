"""nida_quadlet.py — общая работа с quadlet-файлом MikoPBX.

Используются установщиком (installer/lib/deploy.sh) и provisioning
(provisioning/nida-provision). Одна реализация — чтобы правки не
расходились (ponytail #25).
"""
import ipaddress
import re

ENV_BEGIN, ENV_END = "# NIDA-ENV-BEGIN", "# NIDA-ENV-END"
DNS_DEFAULT = "9.9.9.9"


def _valid_ipv4(token: str) -> bool:
    try:
        return str(ipaddress.IPv4Address(token)) == token
    except ipaddress.AddressValueError:
        return False


def normalize_dns(raw: str) -> list:
    tokens = [t for t in re.split(r"[\s,]+", str(raw or "").strip()) if t]
    if not tokens or not all(_valid_ipv4(t) for t in tokens):
        return [DNS_DEFAULT]
    return list(dict.fromkeys(tokens))[:2]


def write_dns(path: str, servers: list) -> None:
    servers = list(dict.fromkeys(str(s) for s in servers))[:2] or [DNS_DEFAULT]
    if not all(_valid_ipv4(s) for s in servers):
        raise ValueError(f"nida_quadlet: некорректный IPv4 DNS в {servers!r}")
    with open(path, encoding="utf-8") as fh:
        lines = [l for l in fh.read().splitlines() if not l.startswith("DNS=")]
    dns_lines = [f"DNS={s}" for s in servers]
    for i, line in enumerate(lines):
        if line.strip() == "[Container]":
            lines[i + 1:i + 1] = dns_lines
            with open(path, "w", encoding="utf-8") as fh:
                fh.write("\n".join(lines) + "\n")
            return
    raise SystemExit(f"nida_quadlet: секция [Container] не найдена в {path}")


def env_value(v: str) -> str:
    """Значение для Environment= в systemd/quadlet-формате.

    Пробелы/кавычки/обратные слэши — только в кавычках (иначе quadlet
    обрезает значение, подтверждено quadlet -dryrun).
    """
    v = str(v)
    if any(c.isspace() for c in v) or '"' in v:
        return '"' + v.replace('\\', '\\\\').replace('"', '\\"') + '"'
    return v


def write_env_block(path: str, env_pairs: list) -> None:
    """Записать блок NIDA-ENV (маркеры) в quadlet, идемпотентно.

    Блок размещается в секции [Container] — Quadlet передаёт Environment=
    в контейнер (--env) только оттуда (дефект 1.2.4).
    """
    content = "\n".join(f"Environment={k}={env_value(v)}" for k, v in env_pairs)
    with open(path, encoding="utf-8") as fh:
        text = fh.read()
    if ENV_BEGIN in text:
        text = re.sub(
            re.escape(ENV_BEGIN) + r".*?" + re.escape(ENV_END),
            ENV_BEGIN + "\n" + content.rstrip() + "\n" + ENV_END,
            text, flags=re.S,
        )
    elif "[Container]" in text:
        text = text.replace(
            "[Container]",
            f"[Container]\n{ENV_BEGIN}\n{content.rstrip()}\n{ENV_END}\n",
            1,
        )
    else:
        raise SystemExit(f"nida_quadlet: секция [Container] не найдена в {path}")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(text)
