#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/corner-store-testnet-runner-test.XXXXXX")
trap 'rm -rf -- "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/bin" "$TMP_DIR/repo/scripts" "$TMP_DIR/repo/services/testnet-rfq-demo/node_modules/.bin"
cp "$ROOT/scripts/run-testnet-rfq-demo.sh" "$TMP_DIR/repo/scripts/run-testnet-rfq-demo.sh"
chmod +x "$TMP_DIR/repo/scripts/run-testnet-rfq-demo.sh"

cat > "$TMP_DIR/repo/artifact.json" <<'EOF'
{"chainId":91342}
EOF
printf 'test-maker-key\n' > "$TMP_DIR/maker.key"

cat > "$TMP_DIR/bin/cast" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
test "$1" = chain-id
echo 91342
EOF
cat > "$TMP_DIR/bin/forge" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$FAKE_RUN_LOG"
EOF
cat > "$TMP_DIR/bin/npm" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'npm %s key=%s file=%s\n' "$*" "${CORNER_STORE_TESTNET_MAKER_KEY:+set}" "${CORNER_STORE_TESTNET_MAKER_KEY_FILE:-}" >> "$FAKE_RUN_LOG"
EOF
chmod +x "$TMP_DIR/bin/cast" "$TMP_DIR/bin/forge" "$TMP_DIR/bin/npm"

run_demo() {
  local label=$1
  shift
  (
    cd "$TMP_DIR/repo"
    env -u CORNER_STORE_TESTNET_MAKER_KEY -u CORNER_STORE_TESTNET_MAKER_KEY_FILE \
      PATH="$TMP_DIR/bin:$PATH" \
      FAKE_RUN_LOG="$TMP_DIR/$label.log" \
      CORNER_STORE_TESTNET_ARTIFACT="$TMP_DIR/repo/artifact.json" \
      CORNER_STORE_TESTNET_RPC_URL="mock://rpc" \
      "$@" scripts/run-testnet-rfq-demo.sh
  )
}

run_demo key-file env CORNER_STORE_TESTNET_MAKER_KEY_FILE="$TMP_DIR/maker.key" >/dev/null
grep -F -- '--threads 1 --fork-retries 20 --fork-retry-backoff 2000' "$TMP_DIR/key-file.log" >/dev/null
grep -F "file=$TMP_DIR/maker.key" "$TMP_DIR/key-file.log" >/dev/null

run_demo direct-key env CORNER_STORE_TESTNET_MAKER_KEY=test-only-key >/dev/null
grep -F 'key=set file=' "$TMP_DIR/direct-key.log" >/dev/null

set +e
run_demo both env \
  CORNER_STORE_TESTNET_MAKER_KEY=test-only-key \
  CORNER_STORE_TESTNET_MAKER_KEY_FILE="$TMP_DIR/maker.key" >/dev/null 2>&1
both_exit=$?
run_demo neither env >/dev/null 2>&1
neither_exit=$?
set -e
test "$both_exit" -ne 0
test "$neither_exit" -ne 0

echo "Public-testnet RFQ demo runner smoke ok"
