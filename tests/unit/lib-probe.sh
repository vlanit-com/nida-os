# Подключается тестами, которым нужен nida-probe. Требует ROOT.
bash "$ROOT/scripts/build-probe.sh" dev || { echo "FAIL: нет бинаря nida-probe"; exit 1; }
