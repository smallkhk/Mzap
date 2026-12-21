# Nora Flash Sender for iOS

Open `Nora.xcodeproj` and select the shared **Nora** scheme. The deployment target is iOS 17. CI uses macOS 15, Xcode 16.4 and an iPhone 16 simulator with iOS 18.5. The app uses the existing Flash Sender backend and has no wallet import or mobile signing key.

## Build and screenshots

```sh
xcodebuild test -project Nora.xcodeproj -scheme Nora \
  -destination 'platform=iOS Simulator,name=iPhone 16,OS=18.5' \
  -parallel-testing-enabled NO -resultBundlePath Nora.xcresult CODE_SIGNING_ALLOWED=NO
xcrun xcresulttool export attachments --path Nora.xcresult --output-path screenshots
```

The **Nora native iOS** workflow packages `Payload/Nora.app` into an unsigned IPA and separately uploads the simulator result bundle and screenshot attachments. The unsigned IPA cannot be installed as delivered. Configure your Apple team, provisioning and bundle identifier on an authorized Mac for a signed device build. Review App Store and TestFlight requirements for the final custody model before distribution. Signing material belongs in the owner's signing system.

For design review on a simulator, launch a Debug build with `--nora-fixture` and optionally `--nora-populated` or `--nora-light`. Fixture screens and exported fixture receipts are labeled. Release builds exclude the fixture API. The fixture never makes a network request or signs a transfer. `Design/Nora-icon.svg` is the icon artwork and `Design/icon-grid.png` shows the icon at four sizes.

## Connect to the existing backend

The native client uses HTTPS with an installation API key in the Keychain. In **Settings**, enter the existing backend origin and dedicated installation credential. The connection test runs before activation. The server owns the test wallet and approves client scope and spending limits. The mobile device asks for system owner authentication immediately before confirmation. Changing backend starts a fresh local namespace.

The client opts into the additive contract with `X-Nora-Contract: 2`. Matching route names are `GET /api/config/version`, `GET /api/config`, `GET /api/wallet?assetId=…`, `POST /api/send/readiness`, `POST /api/send/prepare`, `POST /api/send/confirm`, `GET /api/transactions` and `GET /api/transactions/:id`. V2 catalog entries supply `canSend`; `safeConfirmation` is required for sending. Shasta network identity is `tron-shasta` with a null EVM chain ID. Quote expiry, Energy, Bandwidth, estimated burn, total fee bound and TVM cap are additive. V2 terminal success includes `chainVerified: true` only upon matching a solidity-node result. Legacy EVM entries are visible for reference and legacy history can be read, with EVM spending left on the existing clients.

Requests without the opt-in header continue through the existing routes. The Shasta ledger is additive and uses a separate DB gate. It is intentionally inaccessible to legacy transaction-write routes. The existing admin API and CLI can manage spending limits for the dedicated Shasta operator. Shasta asset and signer configuration are staging environment settings. The legacy Prisma Network and Asset models and existing admin network editor still cover EVM.

## Staging setup and rollback

1. Use a fresh, isolated staging database and a dedicated, funded Shasta wallet. Verify backups and existing migrations before applying code or migrations. From `flash-sender/backend`, run `npm ci`, `npm run build` and `npm run prisma:deploy` against staging.
2. Issue a dedicated active installation key with `npm run create-api-key`. Configure `TESTNET_ONLY=true`, `REQUIRE_HTTPS=true` and `NORA_SHASTA_CLIENT_ID` with that client ID. Use `TRUST_PROXY=true` only behind the existing trusted TLS proxy. Keep `NORA_SHASTA_SEND` unset during setup. The application has one hard-coded Shasta provider origin with no cross-network fallback.
3. Supply `NORA_SHASTA_PRIVATE_KEY` through the backend's secret environment for the isolated test wallet only. For TRC-20, set `NORA_SHASTA_TEST_TOKEN` to the exact staging contract in Base58Check format and `NORA_SHASTA_TEST_TOKEN_DECIMALS` to its actual decimals. It appears as **Shasta test token / TST**. Use an activated recipient. Inactive-account activation transfers fail closed in this implementation.
4. Grant the dedicated client small per-asset limits, for example `npm run grant-limit -- --client <id> --asset trx-shasta --per-tx 2 --per-day 4`. Repeat for `nora-shasta-test` if configured. Review the staging allowance before independently enabling `NORA_SHASTA_SEND=true`. No configuration in this patch enables sending.
5. Test readiness and review with a small amount, first for TRC-20 then for native test TRX. Compare the matching recipient, contract, base units, timestamp and fee in the ledger and the Shasta explorer. Record quote p50/p95 and app startup measurements on hardware. The fee bound reserves a conservative Bandwidth cost and an Energy buffer. Native TRX has no on-chain fee-cap field. TVM's fee limit covers Energy, separately from Bandwidth. This build sends to activated Shasta accounts and blocks if supported estimation is unavailable.
6. To pause, remove `NORA_SHASTA_SEND` and restart the service. Keep the DB and v2 status read endpoints available while reconciling. For a code rollback, back up the additive `tron_transfers` ledger and retain both new tables. An older binary can operate with the additive tables present. Remove them only after retention and reconciliation are approved. Never delete attempt rows to clear an ambiguous transfer.

Server confirmation claims the stored quote under a DB lock and persists the transaction ID before broadcasting. Retries return the original attempt and look for the same ID. Provider timeouts, rejected/ambiguous acknowledgments and mismatched solidified events keep the attempt reserved for reconciliation. A known pre-broadcast failure can resolve to rejected, while an unresolved broadcast requires operator reconciliation. Keep the installation scoped and revocable. This is an owner-testing credential model. Production needs isolated managed signing, a session and device authorization design, reviewed liability limits, alerting and an operator reconciliation runbook.

## Verification boundary

Linux verification covers TypeScript compilation, the Prisma migrations on disposable MariaDB, the existing backend suites, TRON payload and receipt tests, and a backend HTTP integration suite using real DB reservations with a mocked Shasta provider. The latter checks independent installation permissions, concurrent confirm, lost response, native and TRC-20 paths, fee insufficiency, provider failure and failed execution. Run it only against a disposable local `nora` database with `NORA_RUN_FIXTURE_DB=1 npm test`.

Real funded Shasta QA requires a dedicated funded signer, deployed staging backend, test contract and activated recipient. This repository contains no such credentials or deployment. Mainnet, Nile, recipient activation transfers, native-asset Max, native EVM broadcasting and editable TRON catalog entries in the existing admin UI remain outside the implemented paths. Manual VoiceOver and Increase Contrast review and on-device latency measurements are pending.
