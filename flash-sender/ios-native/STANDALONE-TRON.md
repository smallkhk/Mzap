# Nora on-device TRON wallet

The TRON tab is a separate Mainnet wallet. The Backend tab uses the existing Flash Sender config, wallet, prepare, confirm and history endpoints for custodial EVM assets. A backend update is optional for the new interface. The updated server includes explicit EVM quote expiry, checks that sender and asset configuration still match, and honors the staging-only setting.

In TRON, import a 32-byte hex private key or a valid 12-word BIP39 phrase for the first standard TRON account at `m/44'/195'/0'/0/0`. The import uses an empty BIP39 passphrase. Compare the displayed address with the original wallet before using it. Only the derived private key is retained, in a device-only Keychain item protected by device passcode and user presence. Seed phrases and raw keys never go to the backend or to TronGrid. Enter keys only in the signed, trusted app on your iPhone.

TRX is built in. Use **Add token by contract** for an exact Mainnet TRC-20 contract. Nora queries its decimals and balance, shows the contract at review and marks custom tokens as unverified. Token transfers require a successful simulation and enough TRX for a conservative fee reserve. The capability covers standard TRC-20 transfers within the app’s supported amount range. The app builds the reviewed transfer on-device with pinned Trust Wallet Core 4.2.9. It sends the signed transaction directly to TronGrid and reconciles against the solidity endpoints. Unknown submissions remain blocked from resending while their outcome is uncertain.

The standalone UI uses a paper background, ink wallet panel and dedicated TRON recipient and amount controls. The existing appearance toggle remains under Settings.

The GitHub Actions workflow archives an unsigned IPA on Xcode 16.4. The unsigned output requires Apple signing before it can be installed. Configure your team, provisioning profile and bundle identifier in Xcode for a signed device build. There are no test steps in the revised build workflow. Mainnet transfers have not been conducted as part of implementation.
