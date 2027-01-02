#!/usr/bin/env bash
# scripts/run-unit.sh — fmt/clippy/test rust/, все tests/unit, cargo test onboard и tui-cursive.
# Потребители: make unit, CI .github/workflows/pr-check.yml.
# Не требует docker. Live HTTPS-тест onboard ходит на портал.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

fail=0
ran=0

run_one() {
    local label="$1"
    shift
    ran=$((ran + 1))
    echo "=== $label ==="
    if "$@"; then
        echo "OK $label"
    else
        echo "FAIL $label"
        fail=1
    fi
}

# rust/ проверяется первым: тестам нужны собранные nida-probe и nida-doctor.
if command -v cargo >/dev/null 2>&1; then
    run_one "rust cargo fmt" bash -c 'cd rust && cargo fmt --all --check'
    run_one "rust cargo clippy" bash -c 'cd rust && cargo clippy --locked --all-targets -- -D warnings'
    run_one "rust cargo test" bash -c 'cd rust && cargo test --locked'
else
    echo "=== rust cargo test ==="
    echo "FAIL rust cargo test: нет cargo"
    fail=1
fi

shopt -s nullglob
for t in tests/unit/test-*.sh; do
    run_one "$t" bash "$t"
done

if [ -f tests/unit/test_quadlet_escape.py ]; then
    run_one "tests/unit/test_quadlet_escape.py" python3 tests/unit/test_quadlet_escape.py
fi

if command -v cargo >/dev/null 2>&1; then
    run_one "onboard cargo test" bash -c 'cd onboard && cargo test'
else
    echo "=== onboard cargo test ==="
    echo "FAIL onboard cargo test: нет cargo"
    fail=1
fi

if command -v cargo >/dev/null 2>&1; then
    run_one "tui cargo test" bash -c 'cd installer/tui-cursive && cargo test'
else
    echo "=== tui cargo test ==="
    echo "FAIL tui cargo test: нет cargo"
    fail=1
fi

if [ "$ran" -eq 0 ]; then
    echo "FAIL: нет unit-тестов"
    exit 1
fi

if [ "$fail" -ne 0 ]; then
    echo "UNIT FAILED"
    exit 1
fi
echo "UNIT PASSED ($ran)"
