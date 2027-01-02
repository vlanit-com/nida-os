# Подключается тестами, которым нужен nida-probe. Требует ROOT.
bash "$ROOT/scripts/build-rust.sh" dev || { echo "FAIL: нет бинаря nida-probe"; exit 1; }
