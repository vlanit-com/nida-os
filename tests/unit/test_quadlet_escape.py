#!/usr/bin/env python3
"""test_quadlet_escape.py — unit-тесты nida_quadlet (ponytail #25)."""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent / "provisioning"))
import nida_quadlet as vq

failures = 0

def check(name, cond):
    global failures
    print(("PASS " if cond else "FAIL ") + name)
    if not cond:
        failures += 1

# env_value: простые значения без кавычек
check("plain value unchanged", vq.env_value("admin12345") == "admin12345")
# пробелы -> кавычки
check("space quoted", vq.env_value("secret value") == '"secret value"')
# кавычки и слэши экранируются
check("quote escaped", vq.env_value('a"b') == '"a\\"b"')
# backslash без пробелов/кавычек — без изменений (экранируется только в кавычках)
check("backslash plain unchanged", vq.env_value("a\\b") == "a\\b")
check("backslash escaped in quotes",
      vq.env_value("a\\b c") == '"a\\\\b c"')

# write_env_block: вставка в [Container], идемпотентность, кавычкование
quadlet = tempfile.NamedTemporaryFile(
    "w", suffix=".container", delete=False).name
Path(quadlet).write_text("""[Unit]
Description=t

[Container]
Image=x
StopTimeout=120

[Service]
Restart=always
""")

pairs = [("PBX_NAME", "Nida"), ("WEB_ADMIN_PASSWORD", "sec ret")]
vq.write_env_block(quadlet, pairs)
text = Path(quadlet).read_text()
check("block in Container section",
      text.index("[Container]") < text.index(vq.ENV_BEGIN)
      < text.index("[Service]"))
check("quoted password written",
      'Environment=WEB_ADMIN_PASSWORD="sec ret"' in text)
check("plain name written", "Environment=PBX_NAME=Nida" in text)

vq.write_env_block(quadlet, pairs)
text2 = Path(quadlet).read_text()
check("idempotent rewrite", text2.count(vq.ENV_BEGIN) == 1
      and text2.count("PBX_NAME") == 1)

vq.write_env_block(quadlet, [("PBX_NAME", "New")])
text3 = Path(quadlet).read_text()
check("block replaced not duplicated", text3.count("PBX_NAME") == 1
      and "PBX_NAME=New" in text3)

# DNS: строгая нормализация IPv4 и безопасный дефолт при инъекциях
check("normalize single dns", vq.normalize_dns("149.112.112.112") == ["149.112.112.112"])
check("normalize two space/comma dns", vq.normalize_dns("1.1.1.1, 1.0.0.1") == ["1.1.1.1", "1.0.0.1"])
check("normalize empty -> default", vq.normalize_dns("") == ["9.9.9.9"])
check("normalize invalid octet -> default", vq.normalize_dns("999.1.1.1 1.0.0.1") == ["9.9.9.9"])
check("normalize leading zero rejected", vq.normalize_dns("09.9.9.9") == ["9.9.9.9"])
check("normalize newline injection -> default",
      vq.normalize_dns("9.9.9.9\nExecStart=/evil") == ["9.9.9.9"])

# write_dns: замена существующего DNS= в [Container] и сохранение вне NIDA-ENV
vq.write_env_block(quadlet, [("PBX_NAME", "BeforeDns")])
vq.write_dns(quadlet, ["149.112.112.112"])
text_dns1 = Path(quadlet).read_text()
check("write_dns writes single DNS line", text_dns1.count("DNS=") == 1
      and "DNS=149.112.112.112\n" in text_dns1)

vq.write_dns(quadlet, ["1.1.1.1", "1.0.0.1"])
vq.write_env_block(quadlet, [("PBX_NAME", "AfterDns")])
vq.write_env_block(quadlet, [("PBX_NAME", "AfterDns2")])
text_dns2 = Path(quadlet).read_text()
container_body = text_dns2.split("[Container]", 1)[1].split("[Service]", 1)[0]
check("write_dns replaces old DNS without duplicates",
      text_dns2.count("DNS=") == 2 and "149.112.112.112" not in container_body)
check("DNS= lines survive repeated write_env_block",
      "DNS=1.1.1.1\nDNS=1.0.0.1\n" in text_dns2
      and container_body.index("DNS=1.0.0.1") < container_body.index(vq.ENV_BEGIN))
vq.write_dns(quadlet, ["1.1.1.1", "1.0.0.1"])
check("write_dns idempotent", Path(quadlet).read_text() == text_dns2)

bad_dns_rejected = False
try:
    vq.write_dns(quadlet, ["9.9.9.9\nExecStart=/evil"])
except ValueError:
    bad_dns_rejected = True
check("write_dns rejects injection list", bad_dns_rejected
      and Path(quadlet).read_text() == text_dns2)

check("normalize caps 3+ dns to first 2 unique",
      vq.normalize_dns("9.9.9.9 149.112.112.112 1.1.1.1") == ["9.9.9.9", "149.112.112.112"])
check("normalize dedups repeated dns",
      vq.normalize_dns("9.9.9.9,9.9.9.9 9.9.9.9") == ["9.9.9.9"])
vq.write_dns(quadlet, ["1.1.1.1", "1.1.1.1", "1.0.0.1"])
text_dns3 = Path(quadlet).read_text()
check("write_dns dedups and caps direct list at 2",
      text_dns3.count("DNS=") == 2 and "DNS=1.1.1.1\nDNS=1.0.0.1\n" in text_dns3)

Path(quadlet).unlink()
sys.exit(1 if failures else 0)
