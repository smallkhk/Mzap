import { createHash, randomUUID } from 'node:crypto';
import { Router, type Request, type Response, type NextFunction } from 'express';
import { Prisma, type TronTransfer } from '@prisma/client';
import { z } from 'zod';
import { formatAmount, parseAmount } from '../lib/amount';
import { prisma } from '../lib/db';
import { AppError, badRequest, conflict, forbidden, notFound } from '../lib/errors';
import { requireClient } from '../middleware/auth';
import { writeLimiter } from '../middleware/rateLimit';
import { rejectKeyMaterial, validate } from '../middleware/validate';
import { recordAudit } from '../services/audit';
import { getConfigVersion } from '../services/configVersion';
import { serializeAsset } from '../services/serialize';
import * as tron from '../services/tronShasta';

export const tronRouter = Router();
const contract = '2';
const ttl = 75_000;
const busyStates = ['SIGNING', 'BROADCASTING', 'PENDING', 'VERIFYING'];
const stale = () => conflict('QUOTE_EXPIRED', 'Prepare and review a fresh transfer.');
const provider = () => new AppError(503, 'PROVIDER_UNAVAILABLE', 'Shasta is unavailable. Check status before sending again.');

function liveWallet(clientId: string) {
  return tron.shastaOperator(clientId) && process.env.NORA_SHASTA_SEND === 'true' && process.env.REQUIRE_HTTPS === 'true'
    ? tron.configuredWallet() : null;
}

function requireWallet(clientId: string) {
  const wallet = liveWallet(clientId);
  if (!wallet) throw forbidden('This installation is not authorized for Shasta sending.');
  return wallet;
}

function resolveAsset(assetId: string) {
  const asset = tron.configuredAssets().find((item) => item.id === assetId);
  if (!asset) throw badRequest('UNKNOWN_ASSET', 'The asset is unavailable for Shasta sending.');
  return asset;
}

function nativeEndpoint(req: Request, _res: Response, next: NextFunction) {
  if (req.header('X-Nora-Contract') !== contract) return next('route');
  return next();
}

function handle(fn: (req: Request, res: Response) => Promise<unknown>) {
  return async (req: Request, res: Response, next: NextFunction) => {
    try { await fn(req, res); }
    catch (error) {
      if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === 'P2034') {
        next(conflict('STATUS_UNKNOWN', 'Check the original transfer status.'));
        return;
      }
      next(error);
    }
  };
}

async function versionFor(clientId: string) {
  const version = await getConfigVersion();
  const wallet = liveWallet(clientId);
  return createHash('sha256').update(JSON.stringify([
    version, !!wallet, wallet?.sender, tron.shastaOperator(clientId) ? tron.configuredAssets() : [],
  ])).digest().readUInt32BE(0);
}

tronRouter.get('/config/version', nativeEndpoint, requireClient, handle(async (req, res) => {
  res.json({ version: await versionFor(req.client!.id) });
}));

tronRouter.get('/config', nativeEndpoint, requireClient, handle(async (req, res) => {
  const clientId = req.client!.id;
  const custodian = liveWallet(clientId);
  const legacy = await prisma.asset.findMany({
    where: { enabled: true, network: { enabled: true, isTestnet: true },
      OR: [{ clientId: null }, { clientId }] },
    include: { network: true },
    orderBy: [{ sortOrder: 'asc' }, { symbol: 'asc' }],
  });
  res.json({
    version: await versionFor(clientId), testnetOnly: true,
    signingMode: custodian ? 'custodial' : 'local', safeConfirmation: !!custodian,
    assets: [
      ...(tron.shastaOperator(clientId) ? tron.configuredAssets().map((asset) => ({
        ...asset, canSend: !!custodian,
      })) : []),
      ...legacy.map((asset) => ({ ...serializeAsset(asset), canSend: false })),
    ],
  });
}));

async function withinLimits(db: Prisma.TransactionClient, clientId: string, assetId: string, amount: bigint) {
  const limit = await db.spendingLimit.findUnique({ where: { clientId_assetId: { clientId, assetId } } });
  if (!limit?.enabled) throw forbidden('This installation has no enabled spending limit for the asset.');
  const today = new Date();
  today.setUTCHours(0, 0, 0, 0);
  const rows = await db.tronTransfer.findMany({
    where: { clientId, assetId, claimedAt: { gte: today }, status: { not: 'REJECTED' } },
    select: { amountRaw: true },
  });
  const spent = rows.reduce((sum, row) => sum + BigInt(row.amountRaw), 0n);
  const daily = BigInt(limit.maxPerDayRaw) - spent;
  const perTx = BigInt(limit.maxPerTxRaw);
  if (amount > daily || amount > perTx) throw badRequest('SPENDING_LIMIT', 'The installation spending limit is insufficient.');
  return { remaining: daily > 0n ? daily : 0n, perTx };
}

tronRouter.get('/wallet', nativeEndpoint, requireClient, handle(async (req, res) => {
  const clientId = req.client!.id;
  const wallet = liveWallet(clientId);
  const asset = tron.configuredAssets().find((entry) => entry.id === req.query.assetId);
  if (!wallet || !asset) {
    res.json({ custodial: false, address: null, asset: null, native: null, limit: null });
    return;
  }
  const authorized = await prisma.spendingLimit.findUnique({
    where: { clientId_assetId: { clientId, assetId: asset.id } },
  });
  if (!authorized?.enabled) throw forbidden('This installation cannot use the selected asset.');
  const [funds, limit] = await Promise.all([
    tron.balances(asset, wallet.sender), withinLimits(prisma, clientId, asset.id, 0n),
  ]);
  const balance = (raw: bigint, symbol: string, decimals: number) => ({
    raw: raw.toString(), formatted: formatAmount(raw, decimals), symbol, decimals,
  });
  res.json({ custodial: true, address: wallet.sender,
    asset: balance(funds.asset, asset.symbol, asset.decimals), native: balance(funds.native, 'TRX', 6),
    limit: { maxPerTx: formatAmount(limit.perTx, asset.decimals), maxPerDay: formatAmount(limit.remaining, asset.decimals) },
  });
}));

const input = z.object({
  assetId: z.string().min(1).max(80),
  recipient: z.string().length(34),
  amount: z.string().max(80).regex(/^\d+(?:\.\d+)?$/),
}).strict();

async function preflightRequest(req: Request) {
  const clientId = req.client!.id;
  const wallet = requireWallet(clientId);
  const asset = resolveAsset(req.body.assetId);
  const to = tron.normalizeTron(req.body.recipient);
  if (to === wallet.sender) throw badRequest('RECIPIENT_IS_SENDER', 'Choose a different recipient.');
  const amount = parseAmount(req.body.amount, asset.decimals);
  await withinLimits(prisma, clientId, asset.id, amount);
  const fee = await tron.preflight(asset, wallet.sender, to, amount);
  return { clientId, wallet, asset, to, amount, fee };
}

tronRouter.post('/send/readiness', nativeEndpoint, requireClient, writeLimiter, rejectKeyMaterial, validate(input),
  handle(async (req, res) => {
    const { fee } = await preflightRequest(req);
    res.json({ estimatedFeeDisplay: formatAmount(fee.burn, 6), feeCapDisplay: formatAmount(fee.cap, 6) });
  }),
);

tronRouter.post('/send/prepare', nativeEndpoint, requireClient, writeLimiter, rejectKeyMaterial, validate(input),
  handle(async (req, res) => {
    const { clientId, wallet, asset, to, amount, fee } = await preflightRequest(req);
    const row = await prisma.tronTransfer.create({ data: {
      clientId, clientRef: randomUUID(), networkKey: tron.network.key, status: 'QUOTED',
      assetId: asset.id, contract: asset.contractAddress, symbol: asset.symbol, decimals: asset.decimals,
      sender: wallet.sender, recipient: to, amountRaw: amount.toString(), feeCapRaw: fee.cap.toString(),
      expiresAt: new Date(Date.now() + ttl),
    } });
    res.json({
      clientRef: row.clientRef, assetId: asset.id, contractAddress: row.contract, isNative: asset.isNative,
      network: tron.network, symbol: row.symbol, decimals: row.decimals,
      from: row.sender, to, amountRaw: row.amountRaw, amountDisplay: formatAmount(amount, asset.decimals),
      estimatedFeeDisplay: formatAmount(fee.burn, 6), feeCapDisplay: formatAmount(fee.cap, 6),
      contractFeeCapDisplay: asset.isNative ? null : formatAmount(fee.energyCap, 6),
      nativeSymbol: 'TRX', expiresAt: row.expiresAt, energy: fee.energy.toString(), bandwidth: fee.bandwidth.toString(),
      warnings: ['Shasta test assets have no redeemable value.'],
    });
  }),
);

function assetSnapshot(row: TronTransfer): tron.TronAsset {
  return {
    id: row.assetId, name: row.symbol, symbol: row.symbol, decimals: row.decimals, isNative: !row.contract,
    contractAddress: row.contract, enabled: true, network: tron.network,
  };
}

function serialize(row: TronTransfer) {
  return {
    id: row.clientRef, clientRef: row.clientRef, txHash: row.txId, status: row.status,
    network: tron.network, chainId: null, assetId: row.assetId, symbol: row.symbol,
    contractAddress: row.contract, fromAddress: row.sender, toAddress: row.recipient,
    amountDisplay: formatAmount(row.amountRaw, row.decimals), feeRaw: row.feeRaw,
    submittedAt: row.claimedAt ?? row.createdAt, confirmedAt: row.confirmedAt,
    chainVerified: row.status === 'CONFIRMED',
    explorerUrl: row.txId && ['PENDING', 'CONFIRMED', 'FAILED'].includes(row.status)
      ? 'https://shasta.tronscan.org/#/transaction/' + row.txId : null,
  };
}

async function settle(row: TronTransfer): Promise<TronTransfer> {
  if (['QUOTED', 'SIGNING'].includes(row.status) && row.expiresAt <= new Date()) {
    await prisma.tronTransfer.updateMany({
      where: { clientRef: row.clientRef, status: row.status },
      data: { status: 'REJECTED', txId: null },
    });
    return prisma.tronTransfer.findUniqueOrThrow({ where: { clientRef: row.clientRef } });
  }
  if (!row.txId || !busyStates.includes(row.status)) return row;
  try {
    const [info, tx] = await Promise.all([
      tron.shasta('walletsolidity/gettransactioninfobyid', { value: row.txId }),
      tron.shasta('walletsolidity/gettransactionbyid', { value: row.txId }),
    ]);
    const receipt = tron.verifySolidified(info, tx, assetSnapshot(row), row.sender, row.recipient,
      BigInt(row.amountRaw), row.txId);
    if (!receipt) {
      if (info.id === row.txId && tx.txID === row.txId && Number.isSafeInteger(info.blockNumber)) {
        await prisma.tronTransfer.updateMany({
          where: { clientRef: row.clientRef, status: { in: ['BROADCASTING', 'PENDING'] } },
          data: { status: 'VERIFYING' },
        });
        return prisma.tronTransfer.findUniqueOrThrow({ where: { clientRef: row.clientRef } });
      }
      return row;
    }
    const status = receipt.success ? 'CONFIRMED' : 'FAILED';
    await prisma.tronTransfer.updateMany({
      where: { clientRef: row.clientRef, status: { in: busyStates } },
      data: { status, feeRaw: receipt.fee?.toString(),
        confirmedAt: receipt.success ? new Date(info.blockTimeStamp) : null },
    });
    return prisma.tronTransfer.findUniqueOrThrow({ where: { clientRef: row.clientRef } });
  } catch {
    return row;
  }
}

tronRouter.post('/send/confirm', nativeEndpoint, requireClient, writeLimiter,
  validate(z.object({ clientRef: z.string().uuid() }).strict()),
  handle(async (req, res) => {
    const clientId = req.client!.id;
    const clientRef: string = req.body.clientRef;
    const row = await prisma.tronTransfer.findFirst({ where: { clientId, clientRef } });
    if (!row) throw notFound('Transfer');
    if (row.status !== 'QUOTED') { res.json(serialize(await settle(row))); return; }
    const wallet = requireWallet(clientId);
    if (row.expiresAt <= new Date()) throw stale();
    const asset = resolveAsset(row.assetId);
    if (row.networkKey !== asset.network.key || row.contract !== asset.contractAddress
        || row.decimals !== asset.decimals || row.symbol !== asset.symbol || row.sender !== wallet.sender) throw stale();

    const amount = BigInt(row.amountRaw);
    const fees = await tron.preflight(asset, row.sender, row.recipient, amount);
    if (fees.cap > BigInt(row.feeCapRaw)) throw stale();
    const transaction = await tron.buildApproved(asset, row.sender, row.recipient, amount, fees.energyCap, fees.bandwidth);

    const claimed = await prisma.$transaction(async (db) => {
      // Serialize spend reservations across processes and installations.
      await db.tronSendGate.update({ where: { networkKey: row.networkKey }, data: { revision: { increment: 1 } } });
      const current = await db.tronTransfer.findFirstOrThrow({ where: { clientId, clientRef } });
      if (current.status !== 'QUOTED') return false;
      if (current.expiresAt <= new Date()) throw stale();
      const active = await db.apiClient.findUnique({ where: { id: clientId }, select: { isActive: true } });
      if (!active?.isActive || !liveWallet(clientId)) throw forbidden();
      const pending = await db.tronTransfer.findFirst({
        where: { networkKey: row.networkKey, sender: row.sender, status: { in: busyStates } },
        select: { clientRef: true },
      });
      if (pending) throw conflict('STATUS_UNKNOWN', 'Check the previous transfer before sending again.');
      await withinLimits(db, clientId, row.assetId, amount);
      const claimedAt = new Date();
      await db.tronTransfer.update({ where: { clientRef }, data: {
        status: 'SIGNING', claimedAt, txId: transaction.txID,
      } });
      return true;
    }, { isolationLevel: Prisma.TransactionIsolationLevel.ReadCommitted });
    if (!claimed) {
      res.json(serialize(await prisma.tronTransfer.findUniqueOrThrow({ where: { clientRef } })));
      return;
    }

    let signed: Record<string, unknown>;
    try {
      if (!liveWallet(clientId) || row.expiresAt <= new Date()) throw stale();
      signed = await wallet.sign(transaction);
      if (signed.txID !== transaction.txID) throw provider();
    } catch {
      await prisma.tronTransfer.updateMany({ where: { clientRef, status: 'SIGNING' }, data: { status: 'REJECTED', txId: null } });
      throw provider();
    }
    const broadcast = await prisma.tronTransfer.updateMany({
      where: { clientRef, status: 'SIGNING', expiresAt: { gt: new Date() } },
      data: { status: 'BROADCASTING' },
    });
    if (broadcast.count !== 1) throw stale();
    await recordAudit({ actorType: 'client', action: 'tron.broadcast.attempt',
      entity: 'TronTransfer', entityId: clientRef, after: { txId: transaction.txID }, req });
    try {
      const ack = await tron.shasta('wallet/broadcasttransaction', signed);
      if (ack.result === true && ack.txid === transaction.txID) {
        await prisma.tronTransfer.updateMany({ where: { clientRef, status: 'BROADCASTING' }, data: { status: 'PENDING' } });
      }
    } catch {
      // The node might have accepted the signed transaction before the response was lost.
    }
    res.status(201).json(serialize(await prisma.tronTransfer.findUniqueOrThrow({ where: { clientRef } })));
  }),
);

const historyQuery = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(50),
  cursor: z.string().uuid().optional(),
});
tronRouter.get('/transactions', nativeEndpoint, requireClient, validate(historyQuery, 'query'), handle(async (req, res) => {
  const clientId = req.client!.id;
  const query = req.query as unknown as { limit: number; cursor?: string };
  const rows = await prisma.tronTransfer.findMany({
    where: { clientId, status: { not: 'QUOTED' } },
    take: query.limit + 1, orderBy: [{ claimedAt: 'desc' }, { clientRef: 'desc' }],
    ...(query.cursor ? { cursor: { clientRef: query.cursor }, skip: 1 } : {}),
  });
  const page = rows.slice(0, query.limit);
  // At most one outstanding reservation is allowed per active signer.
  const candidate = page.find((row) => busyStates.includes(row.status));
  const reconciled = candidate ? await settle(candidate) : null;
  res.json({ transactions: page.map((row) => serialize(reconciled?.clientRef === row.clientRef ? reconciled : row)),
    nextCursor: rows.length > query.limit ? page.at(-1)?.clientRef : null });
}));

tronRouter.get('/transactions/:id', nativeEndpoint, requireClient, handle(async (req, res) => {
  const row = await prisma.tronTransfer.findFirst({
    where: { clientRef: req.params.id, clientId: req.client!.id },
  });
  if (!row) throw notFound('Transfer');
  res.json({ transaction: serialize(await settle(row)) });
}));
