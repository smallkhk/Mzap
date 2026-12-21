import { randomBytes, randomUUID } from 'node:crypto';
import { Interface } from 'ethers';
import type { Express } from 'express';
import request from 'supertest';
import { TronWeb, utils } from 'tronweb';
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import type { PrismaClient } from '@prisma/client';

const enabled = process.env.NORA_RUN_FIXTURE_DB === '1';

describe.skipIf(!enabled)('native API with disposable local MariaDB and mocked Shasta', () => {
  const key = 'nora-fixture-' + randomUUID();
  const otherKey = 'nora-fixture-' + randomUUID();
  const signer = randomBytes(32).toString('hex');
  const sender = TronWeb.address.fromPrivateKey(signer) as string;
  const recipient = TronWeb.address.fromHex('41' + '22'.repeat(20));
  const contract = TronWeb.address.fromHex('41' + '33'.repeat(20));
  const abi = new Interface(['event Transfer(address indexed from, address indexed to, uint256 value)']);
  const word = (raw: bigint) => raw.toString(16).padStart(64, '0');
  const address = (value: string) => TronWeb.address.toHex(value).toLowerCase();
  let server: Express;
  let db: PrismaClient;
  let clientId: string;
  let otherId: string;
  let broadcasts = 0;
  let loseResponse = false;
  let failProvider = false;
  let revert = false;
  let rawBalance = 50_000_000;
  let sequence = 0;
  const included = new Map<string, Record<string, any>>();

  beforeAll(async () => {
    const database = new URL(process.env.DATABASE_URL ?? 'mysql://invalid');
    if (database.hostname !== '127.0.0.1' || database.pathname !== '/nora') {
      throw new Error('Fixture integration requires the disposable loopback nora database.');
    }
    vi.stubEnv('JWT_SECRET', 'local-test-fixture-jwt-secret-never-reused');
    vi.stubEnv('TESTNET_ONLY', 'true');
    vi.stubEnv('REQUIRE_HTTPS', 'true');
    vi.stubEnv('TRUST_PROXY', 'true');
    vi.stubEnv('LOG_LEVEL', 'fatal');
    vi.stubEnv('NORA_SHASTA_SEND', 'true');
    vi.stubEnv('NORA_SHASTA_PRIVATE_KEY', signer);
    vi.stubEnv('NORA_SHASTA_TEST_TOKEN', contract);
    vi.stubEnv('NORA_SHASTA_TEST_TOKEN_DECIMALS', '6');
    db = (await import('../src/lib/db')).prisma;
    const { sha256 } = await import('../src/lib/crypto');
    const account = async (credential: string) => db.apiClient.create({
      data: { name: 'isolated integration fixture', keyHash: sha256(credential), keyPrefix: credential.slice(0, 8) },
    });
    clientId = (await account(key)).id;
    otherId = (await account(otherKey)).id;
    vi.stubEnv('NORA_SHASTA_CLIENT_ID', clientId);
    for (const assetId of ['trx-shasta', 'nora-shasta-test']) {
      await db.spendingLimit.create({ data: { clientId, assetId, maxPerDayRaw: '10000000', maxPerTxRaw: '5000000' } });
    }
    vi.stubGlobal('fetch', vi.fn(async (url: string, init: RequestInit) => {
      const endpoint = new URL(url);
      if (endpoint.origin !== 'https://api.shasta.trongrid.io') throw new Error('Unexpected fixture network request.');
      if (failProvider) throw new Error('Injected provider outage');
      const body = JSON.parse(String(init.body));
      const reply = (value: object) => Response.json(value);
      switch (endpoint.pathname) {
        case '/wallet/getaccount':
          return reply({ address: body.address, balance: rawBalance });
        case '/wallet/getaccountresource':
          return reply({ freeNetLimit: 1000, EnergyLimit: 1000 });
        case '/wallet/getchainparameters':
          return reply({ chainParameter: [{ key: 'getTransactionFee', value: 1000 }, { key: 'getEnergyFee', value: 100 }] });
        case '/wallet/estimateenergy':
          return reply({ result: { result: true }, energy_required: 25000 });
        case '/wallet/triggerconstantcontract':
          return reply({ result: { result: true }, constant_result: [
            word(body.function_selector === 'decimals()' ? 6n : body.function_selector === 'balanceOf(address)' ? 50_000_000n : 1n),
          ] });
        case '/wallet/createtransaction':
        case '/wallet/triggersmartcontract': {
          const native = endpoint.pathname.endsWith('createtransaction');
          const type = native ? 'TransferContract' : 'TriggerSmartContract';
          const value = native ? { owner_address: body.owner_address, to_address: body.to_address, amount: body.amount }
            : { owner_address: body.owner_address, contract_address: body.contract_address, data: 'a9059cbb' + body.parameter };
          const tx = { raw_data: { contract: [{ type, parameter: { type_url: 'type.googleapis.com/protocol.' + type, value } }],
            ref_block_bytes: '1234', ref_block_hash: 'ff00112233445566', timestamp: Date.now() + sequence++,
            expiration: Date.now() + 60_000, ...(native ? {} : { fee_limit: body.fee_limit }) },
            txID: '', raw_data_hex: '' };
          const pb = utils.transaction.txJsonToPb(tx);
          tx.txID = utils.transaction.txPbToTxID(pb).replace(/^0x/, '');
          tx.raw_data_hex = utils.transaction.txPbToRawDataHex(pb).toLowerCase();
          return reply(native ? tx : { result: { result: true }, transaction: tx });
        }
        case '/wallet/broadcasttransaction':
          broadcasts++;
          expect(body.signature).toHaveLength(1);
          included.set(body.txID, { ...body, ret: [{ contractRet: revert ? 'REVERT' : 'SUCCESS' }] });
          if (loseResponse) throw new Error('Injected lost response after node acceptance');
          return reply({ result: true, txid: body.txID });
        case '/walletsolidity/gettransactionbyid':
          return reply(included.get(body.value) ?? {});
        case '/walletsolidity/gettransactioninfobyid': {
          const tx = included.get(body.value);
          if (!tx) return reply({});
          const payload = tx.raw_data.contract[0].parameter.value;
          const event = payload.data ? abi.encodeEventLog(abi.getEvent('Transfer')!,
            ['0x' + address(sender).slice(2), '0x' + address(recipient).slice(2), BigInt('0x' + payload.data.slice(-64))]) : null;
          return reply({
            id: body.value, blockNumber: 42, blockTimeStamp: Date.now(), fee: 123,
            receipt: { result: revert ? 'REVERT' : 'SUCCESS' }, ...(revert ? { result: 'FAILED' } : {}),
            log: event ? [{ address: address(contract).slice(2), topics: event.topics.map((topic) => topic.slice(2)),
              data: event.data.slice(2) }] : [],
          });
        }
        default: throw new Error('Unexpected fixture endpoint ' + endpoint.pathname);
      }
    }));
    server = (await import('../src/app')).createApp();
  });

  afterAll(async () => {
    if (db && clientId && otherId) {
      await db.tronTransfer.deleteMany({ where: { clientId: { in: [clientId, otherId] } } });
      await db.apiClient.deleteMany({ where: { id: { in: [clientId, otherId] } } });
      await db.$disconnect();
    }
    vi.unstubAllGlobals();
    vi.unstubAllEnvs();
  });

  const headers = (credential = key) => ({
    'x-forwarded-proto': 'https', 'x-nora-contract': '2', 'x-api-key': credential,
  });
  const prepare = (assetId: string, amount = '1') => request(server).post('/api/send/prepare').set(headers())
    .send({ assetId, recipient, amount });
  const confirm = (clientRef: string, credential = key) => request(server).post('/api/send/confirm')
    .set(headers(credential)).send({ clientRef });

  it('filters catalog by contract and permission and leaves legacy config unchanged', async () => {
    const native = await request(server).get('/api/config').set(headers()).expect(200);
    expect(native.body.assets.map((asset: { id: string }) => asset.id)).toContain('nora-shasta-test');
    expect(native.body.safeConfirmation).toBe(true);
    const other = await request(server).get('/api/config').set(headers(otherKey)).expect(200);
    expect(other.body.safeConfirmation).toBe(false);
    const legacy = await request(server).get('/api/config').set({ 'x-forwarded-proto': 'https', 'x-api-key': key }).expect(200);
    expect(legacy.body.safeConfirmation).toBeUndefined();
    expect(legacy.body.assets.every((asset: { chainId: number }) => Number.isInteger(asset.chainId))).toBe(true);
  });

  it('reconciles one token broadcast after concurrent confirms and a lost response', async () => {
    loseResponse = true;
    const quote = (await prepare('nora-shasta-test', '1.000001').expect(200)).body;
    await confirm(quote.clientRef, otherKey).expect(404);
    const responses = await Promise.all([confirm(quote.clientRef), confirm(quote.clientRef)]);
    expect(responses.every((result) => [200, 201].includes(result.status))).toBe(true);
    expect(broadcasts).toBe(1);
    const ledger = await request(server).get('/api/transactions').set(headers()).expect(200);
    expect(ledger.body.transactions[0]).toMatchObject({
      clientRef: quote.clientRef, status: 'CONFIRMED', amountDisplay: '1.000001', chainVerified: true, feeRaw: '123',
    });
    await confirm(quote.clientRef).expect(200);
    expect(broadcasts).toBe(1);
    await request(server).get('/api/transactions/' + quote.clientRef).set(headers(otherKey)).expect(404);
  });

  it('uses the native path and keeps broadcast acknowledgment pending until verified', async () => {
    loseResponse = false;
    const quote = (await prepare('trx-shasta').expect(200)).body;
    expect(quote.contractAddress).toBeNull();
    const response = await confirm(quote.clientRef).expect(201);
    expect(response.body.status).toBe('PENDING');
    const checked = await request(server).get('/api/transactions/' + quote.clientRef).set(headers()).expect(200);
    expect(checked.body.transaction).toMatchObject({ status: 'CONFIRMED', amountDisplay: '1', chainVerified: true });
    expect(broadcasts).toBe(2);
  });

  it('records failed execution and blocks insufficient fee funds and unavailable providers', async () => {
    revert = true;
    const quote = (await prepare('nora-shasta-test').expect(200)).body;
    await confirm(quote.clientRef).expect(201);
    const checked = await request(server).get('/api/transactions/' + quote.clientRef).set(headers()).expect(200);
    expect(checked.body.transaction).toMatchObject({ status: 'FAILED', chainVerified: false, feeRaw: '123' });
    rawBalance = 1;
    expect((await prepare('nora-shasta-test').expect(400)).body.error.code).toBe('INSUFFICIENT_TRX');
    failProvider = true;
    await prepare('nora-shasta-test').expect(503);
    expect(broadcasts).toBe(3);
  });
});
