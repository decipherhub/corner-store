#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/corner-store-giwa-accounts-test.XXXXXX")
trap 'rm -rf -- "$TMP_DIR"' EXIT
OUTPUT_DIR="$TMP_DIR/credentials with space"
DEPLOYER=0x0000000000000000000000000000000000000001

file_mode() {
  if stat -f '%Lp' "$1" >/dev/null 2>&1; then
    stat -f '%Lp' "$1"
  else
    stat -c '%a' "$1"
  fi
}

output=$("$ROOT/scripts/prepare-giwa-demo-accounts.sh" \
  --deployer-address "$DEPLOYER" \
  --output-dir "$OUTPUT_DIR" \
  --deployment-id test-giwa-rfq)
if grep -Eq '0x[0-9a-fA-F]{64}' <<<"$output"; then
  echo "ERROR: credential preparation printed a private key" >&2
  exit 1
fi

test "$(file_mode "$OUTPUT_DIR")" = 700
for file in keystore-password maker.key mock-issuer.key giwa-demo.env; do
  test "$(file_mode "$OUTPUT_DIR/$file")" = 600
done

python3 - "$OUTPUT_DIR" <<'PY'
import json, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
addresses = json.loads((root / "addresses.json").read_text())
assert len({value.lower() for value in addresses.values()}) == 6
assert addresses["deployer"] == addresses["governance"] == addresses["operator"]
for value in addresses.values():
    assert re.fullmatch(r"0x[0-9A-Fa-f]{40}", value)
env = (root / "giwa-demo.env").read_text()
assert "CHAIN_ID=91342" in env
assert "CORNER_STORE_DEPLOYMENT_ID=test-giwa-rfq" in env
assert "CORNER_STORE_TESTNET_MAKER_KEY_FILE=" in env
assert "CORNER_STORE_TESTNET_ISSUER_KEY=0x" in env
assert "keystore-password" not in env
PY

(
  set -a
  # shellcheck disable=SC1091
  source "$OUTPUT_DIR/giwa-demo.env"
  set +a
  test "$CORNER_STORE_TESTNET_TOKEN_NAME" = "Demo Restricted Security"
  test "$CORNER_STORE_TESTNET_WALLET_NETWORK_NAME" = "GIWA Sepolia"
  test "$CORNER_STORE_TESTNET_MAKER" != "$DEPLOYER"
)

set +e
"$ROOT/scripts/prepare-giwa-demo-accounts.sh" \
  --deployer-address "$DEPLOYER" \
  --output-dir "$OUTPUT_DIR" >/dev/null 2>&1
exit_code=$?
set -e
test "$exit_code" -ne 0

echo "GIWA disposable account preparation smoke ok"
