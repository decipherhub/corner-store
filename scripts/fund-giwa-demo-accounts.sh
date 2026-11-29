#!/usr/bin/env bash
set -euo pipefail

ACCOUNTS_DIR="${HOME}/.local/share/corner-store/giwa-sepolia-rfq-v2"
RPC_URL="https://sepolia-rpc.giwa.io"
CHAIN_ID="91342"
ACCOUNT="corner-store-giwa-v2-deployer"
TARGET_BALANCE="0.0002"
DELAY_SECONDS="2"

usage() {
  cat <<'EOF'
Usage:
  scripts/fund-giwa-demo-accounts.sh \
    [--accounts-dir PATH] \
    [--rpc-url URL] \
    [--chain-id ID] \
    [--account NAME] \
    [--target-balance ETH] \
    [--delay-seconds N]

Funds the disposable Maker and investor wallets up to a target native-token
balance. The deployer keystore password is read once without echo, stored only
in a mode-600 temporary file and deleted on exit. Re-running is idempotent:
accounts already at or above the target are skipped.
EOF
}

require_value() {
  [[ -n "${2-}" ]] || { echo "ERROR: $1 requires a value" >&2; exit 2; }
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --accounts-dir) require_value "$1" "${2-}"; ACCOUNTS_DIR="$2"; shift 2 ;;
    --rpc-url) require_value "$1" "${2-}"; RPC_URL="$2"; shift 2 ;;
    --chain-id) require_value "$1" "${2-}"; CHAIN_ID="$2"; shift 2 ;;
    --account) require_value "$1" "${2-}"; ACCOUNT="$2"; shift 2 ;;
    --target-balance) require_value "$1" "${2-}"; TARGET_BALANCE="$2"; shift 2 ;;
    --delay-seconds) require_value "$1" "${2-}"; DELAY_SECONDS="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ "$CHAIN_ID" =~ ^[1-9][0-9]*$ ]] || { echo "ERROR: --chain-id must be a positive integer" >&2; exit 2; }
[[ "$TARGET_BALANCE" =~ ^[0-9]+([.][0-9]+)?$ ]] || {
  echo "ERROR: --target-balance must be an ETH decimal" >&2
  exit 2
}
[[ "$DELAY_SECONDS" =~ ^[0-9]+$ ]] || { echo "ERROR: --delay-seconds must be a non-negative integer" >&2; exit 2; }
for command in cast python3 mktemp; do
  command -v "$command" >/dev/null || { echo "ERROR: $command is required" >&2; exit 1; }
done

ADDRESSES_FILE="$ACCOUNTS_DIR/addresses.json"
[[ -f "$ADDRESSES_FILE" ]] || { echo "ERROR: addresses file not found: $ADDRESSES_FILE" >&2; exit 1; }

RPC_CHAIN_ID=$(cast chain-id --rpc-url "$RPC_URL")
[[ "$RPC_CHAIN_ID" = "$CHAIN_ID" ]] || {
  echo "ERROR: RPC chain id $RPC_CHAIN_ID does not match --chain-id $CHAIN_ID" >&2
  exit 1
}
TARGET_WEI=$(cast to-wei "$TARGET_BALANCE" ether)
[[ "$TARGET_WEI" =~ ^[0-9]+$ && "$TARGET_WEI" -gt 0 ]] || {
  echo "ERROR: target balance did not convert to positive wei" >&2
  exit 1
}

{
  IFS= read -r EXPECTED_DEPLOYER
  IFS= read -r MAKER
  IFS= read -r INVESTOR_A
  IFS= read -r INVESTOR_B
  IFS= read -r INELIGIBLE
} < <(python3 - "$ADDRESSES_FILE" <<'PY'
import json, re, sys

with open(sys.argv[1], encoding="utf-8") as handle:
    addresses = json.load(handle)
keys = ("deployer", "maker", "investorA", "investorB", "ineligibleInvestor")
values = [addresses.get(key, "") for key in keys]
if any(not re.fullmatch(r"0x[0-9a-fA-F]{40}", value) for value in values):
    raise SystemExit("addresses.json contains an invalid required address")
if len({value.lower() for value in values}) != len(values):
    raise SystemExit("deployer and funded participants must be distinct")
print(*values, sep="\n")
PY
)

declare -a NAMES=("Maker" "Investor A" "Investor B" "Ineligible investor")
declare -a ADDRESSES=("$MAKER" "$INVESTOR_A" "$INVESTOR_B" "$INELIGIBLE")
declare -a DEFICITS=()
TOTAL_DEFICIT=0

echo "Funding plan for chain $CHAIN_ID (target: $TARGET_BALANCE native token each)"
for index in "${!ADDRESSES[@]}"; do
  current=$(cast balance "${ADDRESSES[$index]}" --rpc-url "$RPC_URL")
  [[ "$current" =~ ^[0-9]+$ ]] || { echo "ERROR: invalid balance response" >&2; exit 1; }
  if (( current >= TARGET_WEI )); then
    deficit=0
    printf '  %-20s already funded (%s wei)\n' "${NAMES[$index]}" "$current"
  else
    deficit=$((TARGET_WEI - current))
    printf '  %-20s needs %s wei\n' "${NAMES[$index]}" "$deficit"
  fi
  DEFICITS+=("$deficit")
  TOTAL_DEFICIT=$((TOTAL_DEFICIT + deficit))
done

if (( TOTAL_DEFICIT == 0 )); then
  echo "All disposable participant accounts already meet the target balance."
  exit 0
fi

DEPLOYER_BALANCE=$(cast balance "$EXPECTED_DEPLOYER" --rpc-url "$RPC_URL")
[[ "$DEPLOYER_BALANCE" =~ ^[0-9]+$ ]] || { echo "ERROR: invalid deployer balance response" >&2; exit 1; }
if (( DEPLOYER_BALANCE <= TOTAL_DEFICIT )); then
  echo "ERROR: deployer balance is not sufficient for transfers plus gas" >&2
  exit 1
fi

umask 077
PASSWORD_DIR=$(mktemp -d "${TMPDIR:-/tmp}/corner-store-giwa-funding.XXXXXX")
PASSWORD_FILE="$PASSWORD_DIR/deployer-password"
cleanup() {
  unset DEPLOYER_PASSWORD
  rm -rf -- "$PASSWORD_DIR"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

printf 'Deployer keystore password: '
IFS= read -r -s DEPLOYER_PASSWORD
printf '\n'
[[ -n "$DEPLOYER_PASSWORD" ]] || { echo "ERROR: password must not be empty" >&2; exit 1; }
printf '%s' "$DEPLOYER_PASSWORD" > "$PASSWORD_FILE"
chmod 600 "$PASSWORD_FILE"
unset DEPLOYER_PASSWORD

ACTUAL_DEPLOYER=$(cast wallet address --account "$ACCOUNT" --password-file "$PASSWORD_FILE" | tail -n 1)
ACTUAL_DEPLOYER_LOWER=$(printf '%s' "$ACTUAL_DEPLOYER" | tr '[:upper:]' '[:lower:]')
EXPECTED_DEPLOYER_LOWER=$(printf '%s' "$EXPECTED_DEPLOYER" | tr '[:upper:]' '[:lower:]')
if [[ "$ACTUAL_DEPLOYER_LOWER" != "$EXPECTED_DEPLOYER_LOWER" ]]; then
  echo "ERROR: account $ACCOUNT does not match addresses.json deployer" >&2
  exit 1
fi

for index in "${!ADDRESSES[@]}"; do
  deficit=${DEFICITS[$index]}
  (( deficit > 0 )) || continue
  echo "==> Funding ${NAMES[$index]} (${ADDRESSES[$index]})"
  cast send "${ADDRESSES[$index]}" \
    --value "${deficit}wei" \
    --rpc-url "$RPC_URL" \
    --chain "$CHAIN_ID" \
    --account "$ACCOUNT" \
    --password-file "$PASSWORD_FILE" \
    --confirmations 1
  (( DELAY_SECONDS == 0 )) || sleep "$DELAY_SECONDS"
  updated=$(cast balance "${ADDRESSES[$index]}" --rpc-url "$RPC_URL")
  if (( updated < TARGET_WEI )); then
    echo "ERROR: ${NAMES[$index]} balance remained below target after transfer" >&2
    exit 1
  fi
done

echo "GIWA disposable participant funding complete."
