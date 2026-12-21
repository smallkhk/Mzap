import { Interface } from 'ethers';
import { TronWeb, utils } from 'tronweb';
import { describe, expect, it } from 'vitest';
import { matchPayload, network, normalizeTron, verifySolidified, type TronAsset } from '../src/services/tronShasta';

const sender = 'TBXSw8fM4jpQkGc6zZjsVABFpVN7UvXPdV';
const recipient = 'TD5gsCwxykWsLN9aPrq2TAfNjByuZKYp4E';
const contract = 'TEdvoHEatmDKvTh3o9vBRB9Vdtbhn4QFhy';
const abi = new Interface([
  'function transfer(address to, uint256 value) returns (bool)',
  'event Transfer(address indexed from, address indexed to, uint256 value)',
]);
const address = (input: string) => TronWeb.address.toHex(input).slice(2).toLowerCase();
const token: TronAsset = { id: 'nora-shasta-test', name: 'Test token', symbol: 'TST',
  decimals: 6, network, contractAddress: contract, enabled: true, isNative: false };
const native: TronAsset = { ...token, id: 'trx-shasta', contractAddress: null, isNative: true };

function transactionFor(asset: TronAsset, amount: bigint, fee: number) {
  const type = asset.isNative ? 'TransferContract' : 'TriggerSmartContract';
  const owner_address = '41' + address(sender);
  const value = asset.isNative
    ? { owner_address, to_address: '41' + address(recipient), amount: amount.toString() }
    : { owner_address, contract_address: '41' + address(contract),
        data: abi.encodeFunctionData('transfer', ['0x' + address(recipient), amount]).slice(2) };
  const tx = {
    raw_data: { ref_block_bytes: '1234', ref_block_hash: 'ff00112233445566',
      timestamp: 1700000000000, expiration: 1700000060000,
      ...(asset.isNative ? {} : { fee_limit: fee }),
      contract: [{ type, parameter: { value, type_url: 'type.googleapis.com/protocol.' + type } }],
    }, raw_data_hex: '', txID: '', ret: [{ contractRet: 'SUCCESS' }],
  };
  const pb = utils.transaction.txJsonToPb(tx);
  tx.raw_data_hex = utils.transaction.txPbToRawDataHex(pb).toLowerCase();
  tx.txID = utils.transaction.txPbToTxID(pb).replace(/^0x/, '');
  return tx;
}

describe('isolated Shasta payload and receipt verification', () => {
  it('validates Base58Check and rejects cross-chain, malformed, and wrapped addresses', () => {
    expect(normalizeTron(sender)).toBe(sender);
    expect(() => normalizeTron(sender.slice(0, -1) + 'b')).toThrow();
    expect(() => normalizeTron('0x' + address(sender))).toThrow();
    expect(() => normalizeTron('tron:' + sender)).toThrow();
  });

  it('binds all token fields and verifies the node-supplied serialization', () => {
    const amount = 9007199254740993n;
    const tx = transactionFor(token, amount, 4_000_000);
    expect(matchPayload(tx, token, sender, recipient, amount, 4_000_000n)).toBe(true);
    expect(matchPayload(tx, token, sender, recipient, amount + 1n, 4_000_000n)).toBe(false);
    expect(matchPayload(tx, token, sender, recipient, amount, 3_000_000n)).toBe(false);
    expect(matchPayload(tx, token, sender, contract, amount, 4_000_000n)).toBe(false);
    expect(matchPayload({ ...tx, raw_data_hex: tx.raw_data_hex + '00' },
      token, sender, recipient, amount, 4_000_000n)).toBe(false);
  });

  it('only verifies a solidified successful matching token event', () => {
    const amount = 100_000n;
    const tx = transactionFor(token, amount, 4_000_000);
    const event = abi.encodeEventLog(abi.getEvent('Transfer')!, ['0x' + address(sender), '0x' + address(recipient), amount]);
    const log = { address: address(contract), topics: event.topics.map((topic) => topic.slice(2)), data: event.data.slice(2) };
    const info = { id: tx.txID, blockNumber: 1, blockTimeStamp: 1700000000010, fee: 21,
      receipt: { result: 'SUCCESS' }, log: [log] };
    const verify = (receipt: object, transfer = tx) =>
      verifySolidified(receipt, transfer, token, sender, recipient, amount, tx.txID);

    expect(verify(info)).toEqual({ success: true, fee: 21n });
    expect(verify({ ...info, log: [] })).toBeNull();
    expect(verify({ ...info, log: [{ ...log, address: address(sender) }] })).toBeNull();
    expect(verify({ ...info, log: [log, log] })).toBeNull();
    expect(verify({ ...info, id: 'another' })).toBeNull();
    expect(verify({ ...info, result: 'FAILED' }, { ...tx, ret: [{ contractRet: 'REVERT' }] }))
      .toEqual({ success: false, fee: 21n });
  });

  it('verifies native payloads independently of token logs', () => {
    const tx = transactionFor(native, 100n, 0);
    const info = { id: tx.txID, blockNumber: 1, blockTimeStamp: 1700000000010 };
    expect(verifySolidified(info, tx, native, sender, recipient, 100n, tx.txID))
      .toEqual({ success: true, fee: null });
    expect(verifySolidified(info, tx, native, sender, recipient, 101n, tx.txID)).toBeNull();
  });
});
