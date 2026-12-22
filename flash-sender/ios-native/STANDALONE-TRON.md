# Nora on-device TRON wallet

The Send tab combines TRON Mainnet and backend assets in one picker. TRON signs locally, and other supported assets continue to use the existing Flash Sender config, wallet, prepare, confirm and history endpoints. A backend update is optional for the new interface. The updated server includes explicit EVM quote expiry, checks that sender and asset configuration still match, and honors the staging-only setting.

In **Settings → TRON Wallet**, import a 32-byte hex private key or a valid 12-word BIP39 phrase for the first standard TRON account at `m/44'/195'/0'/0/0`. The import uses an empty BIP39 passphrase. Compare the displayed address with the original wallet before using it. Only the derived private key is retained, in a device-only Keychain item protected by device passcode and user presence. Seed phrases and raw keys never go to the backend or to TronGrid. Enter keys only in the signed, trusted app on your iPhone.

TRX is built in. Use **Add token by contract** in **Settings → TRON Wallet** for an exact Mainnet TRC-20 contract. Existing wallet and token data use the same Keychain and preferences identifiers as the previous build. Nora queries its decimals and balance, shows the contract at review and marks custom tokens as unverified. Token transfers require a successful simulation and enough TRX for a conservative fee reserve. The capability covers standard TRC-20 transfers within the app’s supported amount range. The app builds the reviewed transfer on-device with pinned Trust Wallet Core 4.2.9. It sends the signed transaction directly to TronGrid and reconciles against the solidity endpoints. Unknown submissions remain blocked from resending while their outcome is uncertain.

The Send and Review screens use the mint airplane artwork from the design direction. Send uses the native decimal keyboard and shares amount, recipient, paste and scan controls across assets. History includes local TRON and backend records.

The GitHub Actions workflow archives an unsigned IPA on Xcode 16.4. The unsigned output requires Apple signing before it can be installed. Configure your team, provisioning profile and bundle identifier in Xcode for a signed device build. There are no test steps in the revised build workflow. Mainnet transfers have not been conducted as part of implementation.

### Connection and fees

Set an optional TronGrid API key under **Settings → TRON Wallet**. This is a provider credential, separate from the private key or recovery phrase. A Chainstack HTTPS endpoint can be a read fallback or the primary node for reads and broadcast. Nora checks that its genesis block matches TRON Mainnet before use. Broadcast is attempted once on the selected primary node. Unknown results keep the original transaction ID. Once acknowledged, a transfer can remain pending in History while you start another.

The review separates expected TRX burn, the funding reserve, and the on-chain contract Energy limit. The reserve allows for resources changing before inclusion. Receipt fees come from the solidified transaction. Nora adds no service fee. Token name, symbol and decimals are read by contract, and custom token metadata is unverified.

Reference documentation
- https://developers.tron.network/reference/rate-limits
- https://developers.tron.network/reference/select-network
- https://developers.tron.network/docs/set-feelimit
- https://developers.tron.network/reference/broadcasttransaction
- https://chainstack.com/build-better-with-tron/
- https://www.quicknode.com/docs/tron/api-overview
- https://docs.getblock.dev/api-reference/tron-trx/tron-rest-api/
