import express from 'express';
import fs from 'node:fs';
import path from 'node:path';
import helmet from 'helmet';
import cors from 'cors';
import pinoHttp from 'pino-http';
import { config } from './config';
import { logger } from './lib/logger';
import { apiLimiter } from './middleware/rateLimit';
import { errorHandler, notFoundHandler } from './middleware/errorHandler';
import { rejectKeyMaterial } from './middleware/validate';
import { authRouter } from './routes/auth.routes';
import { configRouter } from './routes/config.routes';
import { transactionsRouter } from './routes/transactions.routes';
import { adminRouter } from './routes/admin.routes';
import { sendRouter } from './routes/send.routes';
import { tronRouter } from './routes/tron.routes';
import { portalRouter } from './routes/portal.routes';
import { getConfigVersion } from './services/configVersion';

export function createApp() {
  const app = express();

  if (config.TRUST_PROXY) app.set('trust proxy', 1);
  app.disable('x-powered-by');

  // When this process also serves the dashboard and/or the customer portal,
  // the policy must allow that page's own bundle. A pure API keeps the
  // tighter "deny everything" policy.
  const cspDirectives: Record<string, string[]> = config.ADMIN_DIST_PATH || config.PORTAL_DIST_PATH
    ? {
        defaultSrc: ["'self'"],
        scriptSrc: ["'self'"],
        styleSrc: ["'self'", "'unsafe-inline'"], // Vite inlines critical CSS
        imgSrc: ["'self'", 'data:'],
        connectSrc: ["'self'"], // same-origin API calls only
        objectSrc: ["'none'"],
        baseUri: ["'none'"],
        frameAncestors: ["'none'"],
      }
    : { defaultSrc: ["'none'"], frameAncestors: ["'none'"] };

  app.use(
    helmet({
      contentSecurityPolicy: { directives: cspDirectives },
      hsts: config.REQUIRE_HTTPS
        ? { maxAge: 31_536_000, includeSubDomains: true, preload: true }
        : false,
      crossOriginResourcePolicy: { policy: 'same-site' },
      referrerPolicy: { policy: 'no-referrer' },
    }),
  );

  /**
   * HTTPS enforcement. The desktop client also refuses to talk to a non-https
   * base URL unless it is loopback, so this is defence in depth rather than
   * the only guard.
   */
  if (config.REQUIRE_HTTPS) {
    app.use((req, res, next) => {
      const proto = req.header('x-forwarded-proto') ?? req.protocol;
      if (proto !== 'https') {
        return res.status(426).json({
          error: {
            code: 'HTTPS_REQUIRED',
            message: 'This API only accepts requests over HTTPS.',
          },
        });
      }
      return next();
    });
  }

  app.use(
    cors((req, callback) => {
      const origin = req.headers.origin;

      // A request from the page this process is itself serving is not a
      // cross-origin request at all. It still arrives with an Origin header —
      // the dashboard's own bundle is marked `crossorigin` — and rejecting it
      // would 500 the very files being served, so match it explicitly rather
      // than relying on the deployer having listed their own domain.
      const sameOrigin = origin === `${req.protocol}://${req.headers.host}`;

      // Desktop clients send no Origin header; other browsers must be listed.
      const permitted = !origin || sameOrigin || config.adminOrigins.includes(origin);

      callback(permitted ? null : new Error(`Origin ${origin} is not permitted to call this API.`), {
        origin: true,
        credentials: false,
        methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS'],
        allowedHeaders: ['Content-Type', 'Authorization', 'X-API-Key'],
        maxAge: 600,
      });
    }),
  );

  app.use(express.json({ limit: '256kb' }));
  app.use(pinoHttp({ logger, autoLogging: { ignore: (req) => req.url === '/health' } }));
  app.use(rejectKeyMaterial);

  app.get('/health', async (_req, res) => {
    try {
      res.json({
        status: 'ok',
        version: await getConfigVersion(),
        testnetOnly: config.TESTNET_ONLY,
        time: new Date().toISOString(),
      });
    } catch {
      res.status(503).json({ status: 'degraded', message: 'Database is not reachable.' });
    }
  });

  app.use('/api', apiLimiter);
  app.use('/api/auth', authRouter);
  app.use('/api', tronRouter);
  app.use('/api', configRouter);
  app.use('/api', transactionsRouter);
  app.use('/api', sendRouter);
  app.use('/api/admin', adminRouter);
  app.use('/api/portal', portalRouter);

  // Optionally serve the customer portal under /portal, same origin as the
  // API. A subpath rather than the root — the admin dashboard, if also
  // served from this process, owns the root — so both can be mounted
  // together without one swallowing the other's deep links.
  if (config.PORTAL_DIST_PATH) {
    const distPath = path.resolve(config.PORTAL_DIST_PATH);
    const indexFile = path.join(distPath, 'index.html');

    if (fs.existsSync(indexFile)) {
      app.use('/portal', express.static(distPath, { index: false, maxAge: '1h' }));
      app.get(/^\/portal(\/.*)?$/, (_req, res) => res.sendFile(indexFile));

      logger.info({ distPath }, 'Serving the customer portal from this process at /portal');
    } else {
      logger.warn(
        { distPath },
        'PORTAL_DIST_PATH is set but no index.html was found there; the portal is not being served',
      );
    }
  }

  // Optionally serve the admin dashboard from this same process. Doing so
  // makes the dashboard same-origin with the API, so no CORS entry is needed
  // and a single certificate covers both. Mounted after the API routes and
  // the portal, so it can never shadow either — its catch-all only claims
  // whatever is left.
  if (config.ADMIN_DIST_PATH) {
    const distPath = path.resolve(config.ADMIN_DIST_PATH);
    const indexFile = path.join(distPath, 'index.html');

    if (fs.existsSync(indexFile)) {
      app.use(express.static(distPath, { index: false, maxAge: '1h' }));

      // The dashboard is a single-page app: any non-API, non-portal path
      // falls back to index.html so a deep link or a refresh still loads it.
      app.get(/^(?!\/api\/|\/health|\/portal(\/|$)).*/, (_req, res) => res.sendFile(indexFile));

      logger.info({ distPath }, 'Serving the admin dashboard from this process');
    } else {
      logger.warn(
        { distPath },
        'ADMIN_DIST_PATH is set but no index.html was found there; the dashboard is not being served',
      );
    }
  }

  app.use(notFoundHandler);
  app.use(errorHandler);

  return app;
}
