'use strict';

// CORS helpers + HTTP handler factories. The handlers are plain
// (req, res) functions so they can be unit-tested with fake
// request/response objects - no emulator needed.

function setCors(res) {
  res.setHeader('Access-Control-Allow-Origin', '*');
  res.setHeader('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
  res.setHeader('Access-Control-Allow-Headers', 'Content-Type');
  res.setHeader('Access-Control-Max-Age', '3600');
}

function sendJson(res, status, body) {
  res.statusCode = status;
  res.setHeader('Content-Type', 'application/json');
  res.end(JSON.stringify(body));
}

function clientIp(req) {
  // Behind Firebase Hosting / the functions runtime the caller IP is in
  // the Fastly-forwarded headers. Best effort - rate limiting does not
  // need a perfect IP.
  return (
    (req.headers && (req.headers['fastly-client-ip'] || req.headers['x-forwarded-for'] || '')) ||
    (req.socket && req.socket.remoteAddress) ||
    'unknown'
  ).toString().split(',')[0].trim() || 'unknown';
}

function readBody(req) {
  return new Promise((resolve) => {
    if (req.body != null) return resolve(req.body || {});
    let data = '';
    req.on('data', (c) => {
      data += c;
      if (data.length > 512 * 1024) req.destroy(); // hard cap: 512 KB
    });
    req.on('end', () => {
      if (!data) return resolve({});
      try {
        resolve(JSON.parse(data));
      } catch (_) {
        resolve(null);
      }
    });
    req.on('error', () => resolve(null));
  });
}

/// Maps coded business errors to clean JSON responses - a customer
/// never sees a raw stack trace or Firebase error text.
function sendError(res, err) {
  const status = err.httpStatus || 500;
  const code = err.code || 'error';
  const message = status === 500
    ? 'Something went wrong. Please try again.'
    : err.message || 'Something went wrong. Please try again.';
  sendJson(res, status, { error: { code, message, field: err.field } });
}

function makeGetCatalogHandler({ db, bucketName, now }) {
  return async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') {
      res.statusCode = 204;
      return res.end();
    }
    try {
      const body = await readBody(req);
      if (body === null) {
        return sendJson(res, 400, { error: { code: 'invalid', message: 'Bad request.' } });
      }
      const token = (body && body.token) || (req.query && req.query.token) || '';
      const catalog = await require('./orders').getCatalogForToken({
        db,
        bucketName,
        token: String(token),
        ip: clientIp(req),
        now: now(),
      });
      return sendJson(res, 200, catalog);
    } catch (err) {
      return sendError(res, err);
    }
  };
}

function makeSubmitOrderHandler({ db, now }) {
  return async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') {
      res.statusCode = 204;
      return res.end();
    }
    try {
      const body = await readBody(req);
      if (body === null) {
        return sendJson(res, 400, { error: { code: 'invalid', message: 'Bad request.' } });
      }
      const token = (body && body.token) || '';
      const result = await require('./orders').submitCustomerOrder({
        db,
        token: String(token),
        body: body || {},
        ip: clientIp(req),
        now: now(),
      });
      if (result && result.honeypot) {
        // Silent success for bots: no order is created and nothing in
        // the response distinguishes this from a real order.
        return sendJson(res, 200, { ok: true });
      }
      return sendJson(res, 200, { ok: true, orderNumber: result.orderNumber });
    } catch (err) {
      return sendError(res, err);
    }
  };
}

module.exports = {
  setCors,
  sendJson,
  clientIp,
  sendError,
  makeGetCatalogHandler,
  makeSubmitOrderHandler,
};
