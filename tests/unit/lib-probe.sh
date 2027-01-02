# Подключается тестами, которым нужны nida-probe или nida-validate. Требует ROOT.
bash "$ROOT/scripts/build-rust.sh" dev || { echo "FAIL: нет бинарей rust/"; exit 1; }
