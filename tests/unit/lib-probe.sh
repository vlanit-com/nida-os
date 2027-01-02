# Подключается тестами, которым нужны nida-probe, nida-validate или nida-gui. Требует ROOT.
bash "$ROOT/scripts/build-rust.sh" dev || { echo "FAIL: нет бинарей rust/"; exit 1; }
