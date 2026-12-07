'use strict';

// ---------------------------------------------------------------------------
// OUTLET web catalog - deployment config.
//
// Fill these with YOUR project's values, then deploy:
//   firebase deploy --only functions,hosting
//
// The URLs follow this pattern (region default = us-central1):
//   https://us-central1-<PROJECT_ID>.cloudfunctions.net/getCatalog
//   https://us-central1-<PROJECT_ID>.cloudfunctions.net/submitOrder
//
// TODO (App Check): once reCAPTCHA Enterprise is set up for the Web app
// (Firebase console -> App Check -> apps -> Web), enable enforcement for
// getCatalog / submitOrder and send the X-Firebase-AppCheck header from
// here. Until then the honeypot + per-IP / per-token rate limits in the
// functions are the abuse protection.
// ---------------------------------------------------------------------------
window.OUTLET_WEB_CONFIG = {
  getCatalogUrl: 'https://us-central1-YOUR_PROJECT_ID.cloudfunctions.net/getCatalog',
  submitOrderUrl: 'https://us-central1-YOUR_PROJECT_ID.cloudfunctions.net/submitOrder',
};
