#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUTPUT_DIR="${HOME}/.local/share/corner-store/giwa-sepolia-rfq-v2"
DEPLOYER_ADDRESS=""
DEPLOYMENT_ID="giwa-sepolia-rfq-v2"

usage() {
  cat <<'EOF'
Usage:
  scripts/prepare-giwa-demo-accounts.sh \
    --deployer-address 0x... \
    [--output-dir PATH] \
    [--deployment-id ID]

Creates encrypted disposable GIWA demo keystores for the Maker, investors and
mock issuer. The output directory must not already exist and is never committed.
EOF
}

require_value() {
  [[ -n "${2-}" ]] || { echo "ERROR: $1 requires a value" >&2; exit 2; }
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --deployer-address) require_value "$1" "${2-}"; DEPLOYER_ADDRESS="$2"; shift 2 ;;
    --output-dir) require_value "$1" "${2-}"; OUTPUT_DIR="$2"; shift 2 ;;
    --deployment-id) require_value "$1" "${2-}"; DEPLOYMENT_ID="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ "$DEPLOYER_ADDRESS" =~ ^0x[0-9a-fA-F]{40}$ ]] || {
  echo "ERROR: --deployer-address must be a 20-byte hex address" >&2
  exit 2
}
[[ "$DEPLOYMENT_ID" =~ ^[A-Za-z0-9._-]+$ ]] || {
  echo "ERROR: --deployment-id may contain only letters, numbers, dot, underscore and dash" >&2
  exit 2
}
for command in cast openssl python3; do
  command -v "$command" >/dev/null || { echo "ERROR: $command is required" >&2; exit 1; }
done
if [[ -e "$OUTPUT_DIR" ]]; then
  echo "ERROR: output directory already exists: $OUTPUT_DIR" >&2
  echo "Choose a new --output-dir; this command never overwrites demo credentials." >&2
  exit 1
fi

umask 077
mkdir -p "$OUTPUT_DIR/keystores"
created_output=1
cleanup_on_failure() {
  local exit_code=$?
  if [[ "$exit_code" -ne 0 && "$created_output" -eq 1 ]]; then
    rm -rf -- "$OUTPUT_DIR"
  fi
  exit "$exit_code"
}
trap cleanup_on_failure EXIT

PASSWORD_FILE="$OUTPUT_DIR/keystore-password"
openssl rand -hex 32 > "$PASSWORD_FILE"
chmod 600 "$PASSWORD_FILE"
PASSWORD=$(cat "$PASSWORD_FILE")

create_wallet() {
  local role=$1
  local file="$OUTPUT_DIR/keystores/$role"
  CAST_PASSWORD="$PASSWORD" cast wallet new "$OUTPUT_DIR/keystores" "$role" >/dev/null
  chmod 600 "$file"
  cast wallet address --keystore "$file" --password-file "$PASSWORD_FILE" | tail -n 1
}

MAKER=$(create_wallet maker)
INVESTOR_A=$(create_wallet investor-a)
INVESTOR_B=$(create_wallet investor-b)
INELIGIBLE=$(create_wallet ineligible)
ISSUER=$(create_wallet mock-issuer)
unset PASSWORD

for address in "$MAKER" "$INVESTOR_A" "$INVESTOR_B" "$INELIGIBLE" "$ISSUER"; do
  [[ "$address" =~ ^0x[0-9a-fA-F]{40}$ ]] || { echo "ERROR: generated wallet address is invalid" >&2; exit 1; }
done

python3 - "$DEPLOYER_ADDRESS" "$MAKER" "$INVESTOR_A" "$INVESTOR_B" "$INELIGIBLE" "$ISSUER" \
  "$OUTPUT_DIR/addresses.json" <<'PY'
import json, sys
deployer, maker, investor_a, investor_b, ineligible, issuer, output = sys.argv[1:]
addresses = {
    "deployer": deployer,
    "governance": deployer,
    "operator": deployer,
    "maker": maker,
    "investorA": investor_a,
    "investorB": investor_b,
    "ineligibleInvestor": ineligible,
    "mockIssuer": issuer,
}
if len({value.lower() for value in addresses.values()}) != 6:
    raise SystemExit("generated participant addresses must be unique")
with open(output, "x", encoding="utf-8") as handle:
    json.dump(addresses, handle, indent=2)
    handle.write("\n")
PY

MAKER_KEY_FILE="$OUTPUT_DIR/maker.key"
ISSUER_KEY_FILE="$OUTPUT_DIR/mock-issuer.key"
cast wallet private-key --keystore "$OUTPUT_DIR/keystores/maker" --password-file "$PASSWORD_FILE" > "$MAKER_KEY_FILE"
cast wallet private-key --keystore "$OUTPUT_DIR/keystores/mock-issuer" --password-file "$PASSWORD_FILE" > "$ISSUER_KEY_FILE"
chmod 600 "$MAKER_KEY_FILE" "$ISSUER_KEY_FILE"

ENV_FILE="$OUTPUT_DIR/giwa-demo.env"
ISSUER_KEY=$(cat "$ISSUER_KEY_FILE")
write_env() {
  local name=$1
  local value=$2
  printf '%s=%q\n' "$name" "$value" >> "$ENV_FILE"
}

: > "$ENV_FILE"
write_env RPC_URL "https://sepolia-rpc.giwa.io"
write_env CHAIN_ID "91342"
write_env BLOCKSCOUT_API_URL "https://sepolia-explorer.giwa.io/api"
write_env CORNER_STORE_TESTNET_DEPLOYER "$DEPLOYER_ADDRESS"
write_env CORNER_STORE_GOVERNANCE "$DEPLOYER_ADDRESS"
write_env CORNER_STORE_OPERATOR "$DEPLOYER_ADDRESS"
write_env CORNER_STORE_TESTNET_MAKER "$MAKER"
write_env CORNER_STORE_TESTNET_INVESTOR "$INVESTOR_A"
write_env CORNER_STORE_TESTNET_INVESTOR_B "$INVESTOR_B"
write_env CORNER_STORE_TESTNET_INELIGIBLE_INVESTOR "$INELIGIBLE"
write_env CORNER_STORE_TESTNET_ISSUER_KEY "$ISSUER_KEY"
write_env CORNER_STORE_DEPLOYMENT_ID "$DEPLOYMENT_ID"
write_env CORNER_STORE_TESTNET_TOKEN_NAME "Demo Restricted Security"
write_env CORNER_STORE_TESTNET_TOKEN_SYMBOL "DRS"
write_env CORNER_STORE_TESTNET_INVESTOR_B_HOLDING_PERIOD_PENDING "true"
write_env CORNER_STORE_TESTNET_ARTIFACT "$ROOT/deployments/public/$DEPLOYMENT_ID-91342.json"
write_env CORNER_STORE_TESTNET_RPC_URL "https://sepolia-rpc.giwa.io"
write_env CORNER_STORE_TESTNET_EXPLORER_URL "https://sepolia-explorer.giwa.io"
write_env CORNER_STORE_TESTNET_WALLET_NETWORK_NAME "GIWA Sepolia"
write_env CORNER_STORE_TESTNET_WALLET_RPC_URL "https://sepolia-rpc.giwa.io"
write_env CORNER_STORE_TESTNET_WALLET_NATIVE_CURRENCY "ETH"
write_env CORNER_STORE_TESTNET_WALLET_EXPLORER_URL "https://sepolia-explorer.giwa.io"
write_env CORNER_STORE_TESTNET_MAKER_KEY_FILE "$MAKER_KEY_FILE"
unset ISSUER_KEY
chmod 600 "$ENV_FILE"

created_output=0
trap - EXIT
cat <<EOF
Disposable GIWA demo accounts created.
Secrets directory: $OUTPUT_DIR
Non-secret addresses: $OUTPUT_DIR/addresses.json
Private runtime env: $ENV_FILE
Deployer: $DEPLOYER_ADDRESS
Maker: $MAKER
Investor A: $INVESTOR_A
Investor B: $INVESTOR_B
Ineligible investor: $INELIGIBLE
Mock issuer: $ISSUER

Back up the encrypted directory and password securely. Never commit or send
keystore-password, *.key or giwa-demo.env.
EOF
