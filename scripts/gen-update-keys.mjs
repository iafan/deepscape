#!/usr/bin/env node
//
// gen-update-keys.mjs — one-time generation of the Ed25519 key pair used to sign Deepscape updates.
//
// The PRIVATE key signs each release (scripts/sign-update.mjs) and must stay secret — it is written
// outside the repo and never committed. The PUBLIC key is embedded in the app (Updater.swift) and
// verifies downloads with CryptoKit.
//
// Usage: node scripts/gen-update-keys.mjs
//
import { generateKeyPairSync } from "node:crypto";
import { writeFileSync, mkdirSync, existsSync, chmodSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const dir = join(homedir(), ".deepscape-release");
const keyPath = join(dir, "update-private-key.pem");

if (existsSync(keyPath)) {
  console.error(`Refusing to overwrite an existing key at:\n  ${keyPath}\n`);
  console.error("Delete it manually first if you really intend to rotate keys (this invalidates all");
  console.error("shipped apps' ability to verify new updates until they're rebuilt with the new key).");
  process.exit(1);
}

const { publicKey, privateKey } = generateKeyPairSync("ed25519");

// Private key: PKCS8 PEM, 0600, outside the repo.
const privPem = privateKey.export({ type: "pkcs8", format: "pem" });
mkdirSync(dir, { recursive: true });
writeFileSync(keyPath, privPem, { mode: 0o600 });
chmodSync(keyPath, 0o600);

// Public key: the raw 32 bytes are the trailing 32 bytes of the SPKI DER encoding — that's what
// CryptoKit's Curve25519.Signing.PublicKey(rawRepresentation:) expects.
const spki = publicKey.export({ type: "spki", format: "der" });
const rawPub = spki.subarray(spki.length - 32);
const pubBase64 = rawPub.toString("base64");

console.log(`✅ Private key written to: ${keyPath}`);
console.log("   (keep secret — never commit; back it up somewhere safe)\n");
console.log("Paste this into Deepscape/Update/Updater.swift, replacing the placeholder:\n");
console.log(`    private static let publicKeyBase64 = "${pubBase64}"\n`);
