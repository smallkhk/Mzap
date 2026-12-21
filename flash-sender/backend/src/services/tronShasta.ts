import { Interface } from 'ethers';
import { LosslessNumber, stringify } from 'lossless-json';
import { TronWeb, utils } from 'tronweb';
import { AppError, badRequest } from '../lib/errors';

const host = 'https://api.shasta.trongrid.io';
export const network = {
  key: 'tron-shasta', name: 'TRON · Shasta', family: 'TRON', chainId: null, isTestnet: true,
  nativeSymbol: 'TRX', nativeDecimals: 6, explorerUrl: 'https://shasta.tronscan.org/#',
} as const;
const abi = new Interface([
  'function transfer(address to, uint256 value) returns (bool)',
  'function balanceOf(address owner) view returns (uint256)',
  'function decimals() view returns (uint8)',
  'event Transfer(address indexed from, address indexed to, uint256 value)',
]);
const selector = 'transfer(address,uint256)';
const chain = new TronWeb({ fullHost: host });
const maximumNativeAmount = 1_000_000_000n;
const maximumFee = 100_000_000n;
export const shastaAssetIDs = ['trx-shasta', 'nora-shasta-test'] as const;
export function isShastaAsset(assetId: string): boolean {
  return shastaAssetIDs.some((id) => id === assetId);
}

type Json = Record<string, any>;
export type TronAsset = {
  id: string;
  name: string;
  symbol: string;
  decimals: number;
  contractAddress: string | null;
  isNative: boolean;
  enabled: boolean;
  network: typeof network;
};

const unavailable = () => new AppError(503, 'PROVIDER_UNAVAILABLE', 'Shasta data is unavailable. Check status or try again later.');
const exact = (value: unknown): bigint => {
  if (typeof value === 'bigint' && value >= 0n) return value;
  if (typeof value === 'string' && /^\d+$/.test(value)) return BigInt(value);
  if (typeof value === 'number' && Number.isSafeInteger(value) && value >= 0) return BigInt(value);
  throw unavailable();
};
const optionalQuantity = (value: unknown) => value === undefined ? 0n : exact(value);
export function normalizeTron(value: string): string {
  if (!/^T[1-9A-HJ-NP-Za-km-z]{33}$/.test(value) || !TronWeb.isAddress(value)) {
    throw badRequest('INVALID_ADDRESS', 'Enter a valid TRON Base58Check address.');
  }
  return TronWeb.address.fromHex(TronWeb.address.toHex(value));
}
const hex = (address: string) => TronWeb.address.toHex(address).toLowerCase();
const evmHex = (address: string) => '0x' + hex(address).slice(2);

export async function shasta(path: string, body: Json): Promise<Json> {
  let response: Response;
  try {
    response = await fetch(host + '/' + path, {
      method: 'POST',
      redirect: 'error',
      signal: AbortSignal.timeout(6_000),
      headers: { 'content-type': 'application/json' },
      body: stringify(body),
    });
    if (!response.ok) throw unavailable();
    const data = await response.json() as Json;
    if (!data || typeof data !== 'object' || data.Error || data.error) throw unavailable();
    return data;
  } catch {
    throw unavailable();
  }
}

export function shastaOperator(clientId: string): boolean {
  return process.env.TESTNET_ONLY === 'true' && !!process.env.NORA_SHASTA_CLIENT_ID
    && process.env.NORA_SHASTA_CLIENT_ID === clientId;
}

export function configuredWallet(): { sender: string; sign: (transaction: Json) => Promise<Json> } | null {
  const privateKey = process.env.NORA_SHASTA_PRIVATE_KEY;
  if (!/^[a-fA-F0-9]{64}$/.test(privateKey ?? '')) return null;
  try {
    const sender = TronWeb.address.fromPrivateKey(privateKey!);
    if (!sender) return null;
    return {
      sender,
      sign: (transaction) => chain.trx.sign(transaction as never, privateKey!),
    };
  } catch { return null; }
}

export function configuredAssets(): TronAsset[] {
  const native = { id: shastaAssetIDs[0], name: 'Test TRX', symbol: 'TRX', decimals: 6,
    contractAddress: null, isNative: true, enabled: true, network };
  const contract = process.env.NORA_SHASTA_TEST_TOKEN;
  if (!contract) return [native];
  const decimals = process.env.NORA_SHASTA_TEST_TOKEN_DECIMALS ?? '';
  if (!/^(?:[0-9]|[12][0-9]|3[0-6])$/.test(decimals)) throw unavailable();
  const token = { id: shastaAssetIDs[1], name: 'Shasta test token', symbol: 'TST', decimals: Number(decimals),
    contractAddress: normalizeTron(contract), isNative: false, enabled: true, network };
  return [token, native];
}

function tokenParams(asset: TronAsset, sender: string, signature: string, parameter: string) {
  if (!asset.contractAddress) throw unavailable();
  return { owner_address: hex(sender), contract_address: hex(asset.contractAddress),
    function_selector: signature, parameter, visible: false };
}
async function constant(asset: TronAsset, sender: string, method: 'decimals' | 'balanceOf', args: string[]) {
  const signature = method === 'decimals' ? 'decimals()' : 'balanceOf(address)';
  const argument = abi.encodeFunctionData(method, args).slice(10);
  const result = await shasta('wallet/triggerconstantcontract', tokenParams(asset, sender, signature, argument));
  const word = result.constant_result?.[0];
  if (result.result?.result !== true || typeof word !== 'string' || !/^[a-fA-F0-9]{64}$/.test(word)) {
    throw unavailable();
  }
  return BigInt('0x' + word);
}
async function account(address: string) {
  return shasta('wallet/getaccount', { address: hex(address), visible: false });
}
export async function balances(asset: TronAsset, sender: string) {
  const [wallet, tokenBalance, decimals] = await Promise.all([
    account(sender),
    asset.isNative ? null : constant(asset, sender, 'balanceOf', [evmHex(sender)]),
    asset.isNative ? null : constant(asset, sender, 'decimals', []),
  ]);
  if (!wallet.address || (decimals !== null && decimals !== BigInt(asset.decimals))) {
    throw badRequest('CONFIG_DRIFT', 'The Shasta wallet or token configuration changed.');
  }
  const native = optionalQuantity(wallet.balance);
  return { native, asset: tokenBalance ?? native };
}

const transferData = (recipient: string, amount: bigint) =>
  abi.encodeFunctionData('transfer', [evmHex(recipient), amount]).slice(2).toLowerCase();

function transactionSize(transaction: Json): bigint {
  if (typeof transaction.raw_data_hex !== 'string' || !/^(?:[0-9a-f]{2})+$/i.test(transaction.raw_data_hex)
      || transaction.raw_data_hex.length > 2000) throw unavailable();
  // Conservative envelope for protobuf framing, one signature and receipt overhead.
  return BigInt(transaction.raw_data_hex.length / 2) + 160n;
}

export function matchPayload(transaction: Json, asset: TronAsset, sender: string, recipient: string,
                             amount: bigint, cap: bigint): boolean {
  try {
    const raw = transaction.raw_data;
    const contract = raw?.contract?.[0];
    const value = contract?.parameter?.value;
    if (raw?.contract?.length !== 1 || raw.data || raw.auths || contract.Permission_id
        || !value || value.owner_address?.toLowerCase() !== hex(sender)
        || !/^[a-f0-9]{64}$/.test(transaction.txID) || !utils.transaction.txCheck(transaction)) return false;
    if (asset.isNative) {
      return contract.type === 'TransferContract'
        && (raw.fee_limit === undefined || exact(raw.fee_limit) === 0n)
        && value.to_address?.toLowerCase() === hex(recipient) && exact(value.amount) === amount;
    }
    return contract.type === 'TriggerSmartContract' && exact(raw.fee_limit) === cap
      && value.contract_address?.toLowerCase() === hex(asset.contractAddress!)
      && !value.call_value && !value.call_token_value && !value.token_id
      && value.data?.toLowerCase() === transferData(recipient, amount);
  } catch { return false; }
}

async function build(asset: TronAsset, sender: string, recipient: string, amount: bigint, cap: bigint) {
  if (asset.isNative) {
    if (amount > maximumNativeAmount) throw badRequest('AMOUNT_LIMIT', 'The Shasta native transfer cap is 1,000 TRX.');
    // Serialize exact protobuf integer fields as numeric JSON tokens.
    return shasta('wallet/createtransaction', {
      owner_address: hex(sender), to_address: hex(recipient), amount: new LosslessNumber(amount.toString()), visible: false,
    });
  }
  const params = tokenParams(asset, sender, selector, transferData(recipient, amount).slice(8));
  const result = await shasta('wallet/triggersmartcontract', { ...params, fee_limit: new LosslessNumber(cap.toString()) });
  if (result.result?.result !== true || !result.transaction) throw unavailable();
  return result.transaction as Json;
}

export async function preflight(asset: TronAsset, sender: string, recipient: string, amount: bigint) {
  if (amount >= 2n ** 256n) throw badRequest('AMOUNT_LIMIT', 'The transfer amount exceeds the contract integer range.');
  const estimate = asset.isNative ? null : shasta('wallet/estimateenergy', tokenParams(
    asset, sender, selector, transferData(recipient, amount).slice(8),
  ));
  const simulation = asset.isNative ? null : shasta('wallet/triggerconstantcontract', tokenParams(
    asset, sender, selector, transferData(recipient, amount).slice(8),
  ));
  const [funds, target, resources, parameters, result, simulated, sample] = await Promise.all([
    balances(asset, sender), account(recipient), shasta('wallet/getaccountresource', { address: hex(sender) }),
    shasta('wallet/getchainparameters', {}), estimate, simulation, build(asset, sender, recipient, amount, maximumFee),
  ]);
  if (!target.address) throw badRequest('RECIPIENT_INACTIVE', 'The recipient’s Shasta account must be activated before sending.');
  if (!matchPayload(sample, asset, sender, recipient, amount, maximumFee)) throw unavailable();
  if (funds.asset < amount) throw badRequest('INSUFFICIENT_BALANCE', 'The sending wallet has insufficient tokens.');
  const param = (name: string) => {
    const value = exact(parameters.chainParameter?.find((item: Json) => item.key === name)?.value);
    if (value === 0n) throw unavailable();
    return value;
  };
  const energyPrice = asset.isNative ? 0n : param('getEnergyFee');
  const bytePrice = param('getTransactionFee');
  const bandwidth = transactionSize(sample);
  if (result && (result.result?.result !== true || optionalQuantity(result.energy_required) === 0n ||
      simulated?.result?.result !== true || simulated.constant_result?.[0] !== '0'.repeat(63) + '1')) {
    throw unavailable();
  }
  const energy = result ? exact(result.energy_required) : 0n;
  const available = (limit: unknown, used: unknown) => {
    const remainder = optionalQuantity(limit) - optionalQuantity(used);
    return remainder > 0n ? remainder : 0n;
  };
  const energyFree = available(resources.EnergyLimit, resources.EnergyUsed);
  const bandwidthFree = [available(resources.NetLimit, resources.NetUsed),
    available(resources.freeNetLimit, resources.freeNetUsed)].reduce((a, b) => a > b ? a : b);
  const burn = (energy > energyFree ? (energy - energyFree) * energyPrice : 0n)
    + (bandwidth > bandwidthFree ? bandwidth * bytePrice : 0n);
  const energyCap = asset.isNative ? 0n : energy * energyPrice * 125n / 100n + 1n;
  const cap = energyCap + bandwidth * bytePrice;
  if (cap <= 0n || cap > maximumFee) throw unavailable();
  const needed = cap + (asset.isNative ? amount : 0n);
  if (funds.native < needed) {
    throw new AppError(400, 'INSUFFICIENT_TRX', 'The sending wallet cannot cover the transfer and fee bound.',
      { missingSun: (needed - funds.native).toString() });
  }
  return { funds, energy, bandwidth, burn, cap, energyCap };
}

export async function buildApproved(asset: TronAsset, sender: string, recipient: string, amount: bigint,
                                    energyCap: bigint, maxBytes: bigint) {
  const transaction = await build(asset, sender, recipient, amount, energyCap);
  if (!matchPayload(transaction, asset, sender, recipient, amount, energyCap)
      || transactionSize(transaction) > maxBytes) throw unavailable();
  return transaction;
}

export function verifySolidified(info: Json, tx: Json, asset: TronAsset, sender: string, recipient: string,
                                 amount: bigint, txId: string): { success: boolean; fee: bigint | null } | null {
  if (info.id !== txId || tx.txID !== txId || !Number.isSafeInteger(info.blockNumber)
      || !Number.isSafeInteger(info.blockTimeStamp)
      || !matchPayload(tx, asset, sender, recipient, amount, optionalQuantity(tx.raw_data?.fee_limit))) return null;
  const execution = tx.ret?.[0]?.contractRet;
  const fee = info.fee === undefined ? null : exact(info.fee);
  if (info.result === 'FAILED' || (execution && execution !== 'SUCCESS')) return { success: false, fee };
  if (execution !== 'SUCCESS') return null;
  if (asset.isNative) return { success: true, fee };
  if (info.receipt?.result !== 'SUCCESS') return null;
  const matches = (Array.isArray(info.log) ? info.log : []).filter((log: Json) => {
    try {
      if (log.address?.toLowerCase().replace(/^41(?=[a-f0-9]{40}$)/, '') !== hex(asset.contractAddress!).slice(2)) return false;
      const event = abi.parseLog({ topics: log.topics.map((topic: string) => '0x' + topic), data: '0x' + log.data });
      return event?.name === 'Transfer' && event.args[0].toLowerCase() === evmHex(sender)
        && event.args[1].toLowerCase() === evmHex(recipient) && event.args[2] === amount;
    } catch { return false; }
  });
  return matches.length === 1 ? { success: true, fee } : null;
}
