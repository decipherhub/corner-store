#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/corner-store-giwa-funding-test.XXXXXX")
trap 'rm -rf -- "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/bin" "$TMP_DIR/accounts" "$TMP_DIR/state"

DEPLOYER=0x0000000000000000000000000000000000000001
MAKER=0x0000000000000000000000000000000000000002
INVESTOR_A=0x0000000000000000000000000000000000000003
INVESTOR_B=0x0000000000000000000000000000000000000004
INELIGIBLE=0x0000000000000000000000000000000000000005
TARGET=200000000000000

lower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

cat > "$TMP_DIR/accounts/addresses.json" <<EOF
{
  "deployer": "$DEPLOYER",
  "maker": "$MAKER",
  "investorA": "$INVESTOR_A",
  "investorB": "$INVESTOR_B",
  "ineligibleInvestor": "$INELIGIBLE"
}
EOF

printf '1000000000000000\n' > "$TMP_DIR/state/$(lower "$DEPLOYER")"
printf '0\n' > "$TMP_DIR/state/$(lower "$MAKER")"
printf '%s\n' "$TARGET" > "$TMP_DIR/state/$(lower "$INVESTOR_A")"
printf '100000000000000\n' > "$TMP_DIR/state/$(lower "$INVESTOR_B")"
printf '0\n' > "$TMP_DIR/state/$(lower "$INELIGIBLE")"

cat > "$TMP_DIR/bin/cast" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
command=$1
shift
case "$command" in
  chain-id) echo 91342 ;;
  to-wei) echo 200000000000000 ;;
  balance)
    address=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
    cat "$FAKE_CAST_STATE/$address"
    ;;
  wallet)
    test "$1" = address
    echo "$FAKE_CAST_DEPLOYER"
    ;;
  send)
    address=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
    shift
    value=""
    password_file=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --value) value=${2%wei}; shift 2 ;;
        --password-file) password_file=$2; shift 2 ;;
        *) shift ;;
      esac
    done
    test -n "$password_file"
    test "$(cat "$password_file")" = test-password
    current=$(cat "$FAKE_CAST_STATE/$address")
    printf '%s\n' "$((current + value))" > "$FAKE_CAST_STATE/$address"
    printf '%s %s\n' "$address" "$value" >> "$FAKE_CAST_LOG"
    echo "transactionHash 0xtest"
    ;;
  *) echo "unexpected fake cast command: $command" >&2; exit 1 ;;
esac
EOF
chmod +x "$TMP_DIR/bin/cast"

output=$(printf 'test-password\n' | \
  PATH="$TMP_DIR/bin:$PATH" \
  FAKE_CAST_STATE="$TMP_DIR/state" \
  FAKE_CAST_DEPLOYER="$DEPLOYER" \
  FAKE_CAST_LOG="$TMP_DIR/cast.log" \
  "$ROOT/scripts/fund-giwa-demo-accounts.sh" \
    --accounts-dir "$TMP_DIR/accounts" \
    --account test-deployer \
    --delay-seconds 0)

test "$(wc -l < "$TMP_DIR/cast.log" | tr -d ' ')" = 3
grep -Fx "$(lower "$MAKER") 200000000000000" "$TMP_DIR/cast.log" >/dev/null
grep -Fx "$(lower "$INVESTOR_B") 100000000000000" "$TMP_DIR/cast.log" >/dev/null
grep -Fx "$(lower "$INELIGIBLE") 200000000000000" "$TMP_DIR/cast.log" >/dev/null
if grep -Fq 'test-password' <<<"$output"; then
  echo "ERROR: funding helper printed the keystore password" >&2
  exit 1
fi

output=$(PATH="$TMP_DIR/bin:$PATH" \
  FAKE_CAST_STATE="$TMP_DIR/state" \
  FAKE_CAST_DEPLOYER="$DEPLOYER" \
  FAKE_CAST_LOG="$TMP_DIR/cast.log" \
  "$ROOT/scripts/fund-giwa-demo-accounts.sh" \
    --accounts-dir "$TMP_DIR/accounts" \
    --account test-deployer \
    --delay-seconds 0)
grep -Fq 'already meet the target balance' <<<"$output"
test "$(wc -l < "$TMP_DIR/cast.log" | tr -d ' ')" = 3

echo "GIWA disposable account funding smoke ok"
