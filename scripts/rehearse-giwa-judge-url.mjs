#!/usr/bin/env node

import {fileURLToPath} from "node:url";
import {resolve} from "node:path";

import {
  rehearsePublicTestnetUrl,
  validateSettlementEvidence as validatePublicSettlementEvidence
} from "./rehearse-public-testnet-url.mjs";

const GIWA_SEPOLIA_WALLET_NETWORK = {
  name: "GIWA Sepolia",
  chainId: 91342,
  rpcUrl: "https://sepolia-rpc.giwa.io",
  nativeCurrency: "ETH",
  explorerUrl: "https://sepolia-explorer.giwa.io"
};

export function rehearseJudgeUrl(baseUrl, options = {}) {
  return rehearsePublicTestnetUrl(baseUrl, {
    evidencePath: options.evidencePath,
    expectedChainId: GIWA_SEPOLIA_WALLET_NETWORK.chainId,
    expectedNetworkName: GIWA_SEPOLIA_WALLET_NETWORK.name,
    expectedWalletNetwork: GIWA_SEPOLIA_WALLET_NETWORK,
    deploymentCheck: "giwa-deployment-and-readiness"
  });
}

export function validateSettlementEvidence(evidence, state, health) {
  return validatePublicSettlementEvidence(evidence, state, health, GIWA_SEPOLIA_WALLET_NETWORK.chainId);
}

function parseArgs(argv) {
  const options = {};
  for (let index = 0; index < argv.length; index += 1) {
    const argument = argv[index];
    if (argument === "--url") options.url = argv[++index];
    else if (argument === "--evidence") options.evidencePath = argv[++index];
    else if (argument === "-h" || argument === "--help") options.help = true;
    else throw new Error(`unknown argument: ${argument}`);
  }
  return options;
}

function usage() {
  return "Usage: node scripts/rehearse-giwa-judge-url.mjs --url URL [--evidence FILE]\n\nValidates the hosted GIWA Sepolia judge surface and optionally a downloaded settlement evidence file. Public URLs must use HTTPS; loopback HTTP is accepted for local rehearsal.";
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) {
  try {
    const options = parseArgs(process.argv.slice(2));
    if (options.help) {
      console.log(usage());
    } else {
      if (!options.url) throw new Error("--url is required");
      console.log(JSON.stringify(await rehearseJudgeUrl(options.url, options), null, 2));
    }
  } catch (error) {
    console.error(`GIWA judge rehearsal failed: ${error instanceof Error ? error.message : String(error)}`);
    process.exitCode = 1;
  }
}
