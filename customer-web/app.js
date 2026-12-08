'use strict';

// OUTLET web catalog - reads /c/<token> and renders the vendor's
// public catalog, cart and checkout. Mirrors the Flutter app flow:
// categories (9:5) -> subcategories (1:1) -> products (16:9) with
// per-variant -/+ cart steppers. The order total is re-computed by the
// SERVER on submit; the value shown here is only a live preview.
//
// The API endpoints are SAME-ORIGIN Hosting rewrites (/api/getCatalog
// and /api/submitOrder -> the Cloud Functions, see firebase.json).
// No project-specific URL config, no CORS, and a custom domain keeps
// working unchanged.

(function () {
  const GET_CATALOG_URL = '/api/getCatalog';
  const SUBMIT_ORDER_URL = '/api/submitOrder';

  // ------------------------- state -------------------------

  let token = '';
  let catalog = null;
  let level = 0; // 0 categories | 1 subcategories | 2 products
  let activeCategory = null;
  let activeSubcategory = null;

  // Cart lines: key = productId|size|variant -> {productId, name, rate,
  // size, variant, qty}
  const cart = new Map();
  // Idempotency key: one per page load. It makes submit safe against
  // double taps and retries - the server returns the SAME order.
  const idempotencyKey = (crypto.randomUUID && crypto.randomUUID()) ||
    ('web-' + Date.now() + '-' + Math.random().toString(36).slice(2));
  let submitting = false;

  // ------------------------- helpers -------------------------

  const $ = (id) => document.getElementById(id);

  function money(v) {
    const d = Number(v) || 0;
    const s = d === Math.round(d) ? String(Math.round(d)) : d.toFixed(2);
    return '\u20B9' + s;
  }

  function show(id) {
    for (const p of ['page-loading', 'page-catalog', 'page-expired', 'page-error', 'page-success']) {
      $(p).classList.toggle('hidden', p !== id);
    }
  }

  function showError(title, message, retry) {
    $('error-title').textContent = title;
    $('error-message').textContent = message;
    $('error-retry').classList.toggle('hidden', !retry);
    show('page-error');
  }

  // Any dead link (404), expired (410) or revoked (410) link shows the
  // SAME friendly page - no raw error text ever reaches the customer.
  function linkExpired() {
    show('page-expired');
  }

  function fetchJson(url, body) {
    return fetch(url, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body || {}),
    }).then(async (r) => {
      let data = null;
      try { data = await r.json(); } catch (_) { data = null; }
      return { status: r.status, data };
    });
  }

  function loadCatalog() {
    show('page-loading');
    fetchJson(GET_CATALOG_URL, { token })
      .then(({ status, data }) => {
        if (status === 200 && data) {
          catalog = data;
          render();
          show('page-catalog');
        } else if (status === 404 || status === 410) {
          linkExpired();
        } else if (status === 429) {
          showError(
            'Too many requests',
            'Please wait a few minutes and reload this page.',
            false,
          );
        } else {
          showError(
            'Something went wrong',
            'Could not load the catalog. Please try again.',
            true,
          );
        }
      })
      .catch(() => {
        showError(
          'No connection',
          'Could not reach the catalog. Check your internet and try again.',
          true,
        );
      });
  }

  // ------------------------- rendering -------------------------

  // A photo tile. Photos are <img> elements (lazy, async decode) so a
  // broken/missing photo is DETECTABLE: onerror swaps in the clean
  // no-photo placeholder instead of a silent black box. Sources are
  // same-origin /api/photo proxy URLs returned by getCatalog.
  function photoEl(url, cls) {
    const wrap = document.createElement('div');
    wrap.className = 'photo ' + cls;
    if (url) {
      const img = document.createElement('img');
      img.loading = 'lazy';
      img.decoding = 'async';
      img.alt = '';
      img.addEventListener('error', () => {
        img.remove();
        wrap.classList.add('no-photo');
      });
      img.src = url;
      wrap.appendChild(img);
    } else {
      wrap.classList.add('no-photo');
    }
    return wrap;
  }

  // Photo tile with the name label overlaid at the bottom on a soft
  // dark gradient - the SAME tile style as the Flutter app catalog
  // (lib/screens/catalog/catalog_screen.dart _ImageTile).
  function labelTile(url, aspectCls, name) {
    const tile = document.createElement('div');
    tile.className = 'tile';
    const stack = document.createElement('div');
    stack.className = 'tile-photo ' + aspectCls;
    stack.appendChild(photoEl(url, aspectCls));
    const shade = document.createElement('div');
    shade.className = 'tile-shade';
    stack.appendChild(shade);
    const label = document.createElement('span');
    label.className = 'tile-label';
    label.textContent = name;
    stack.appendChild(label);
    tile.appendChild(stack);
    return tile;
  }

  function render() {
    // STRICT OUTLET branding: the header NEVER shows the vendor's shop
    // name or its initial ("Beauty Store" / "B") - only the OUTLET mark
    // (in index.html) and the OUTLET wordmark here. The vendor's city
    // stays as a small subtitle (delivery context, not a brand).
    $('vendor-name').textContent = 'OUTLET';
    $('vendor-city').textContent =
      (catalog.business && catalog.business.city) || '';
    renderLevel();
    updateCartBar();
  }

  function setCrumb(text) {
    const bc = $('breadcrumb');
    const btn = $('crumb-back');
    if (!text) {
      bc.classList.add('hidden');
    } else {
      btn.textContent = '\u2039  ' + text;
      bc.classList.remove('hidden');
    }
  }

  function renderLevel() {
    const content = $('content');
    content.innerHTML = '';

    if (level === 0) {
      setCrumb(null);
      // Categories: 16:9 photo tiles in a responsive grid, name on a
      // bottom gradient - same as the app's catalog level 1.
      const grid = document.createElement('div');
      grid.className = 'cat-grid';
      for (const c of catalog.categories) {
        const tile = labelTile(c.photoUrl, 'thumb-16-9', c.name);
        tile.onclick = () => {
          activeCategory = c;
          level = 1;
          renderLevel();
        };
        grid.appendChild(tile);
      }
      content.appendChild(grid);
      return;
    }

    if (level === 1) {
      setCrumb('All Categories');
      const subs = catalog.subcategories.filter(
        (s) => s.categoryId === activeCategory.id,
      );
      // Subcategories: 1:1 photo tiles with the name on a bottom
      // gradient - same as the app's catalog level 2.
      const grid = document.createElement('div');
      grid.className = 'sub-grid';
      for (const s of subs) {
        const tile = labelTile(s.photoUrl, 'thumb-1-1', s.name);
        tile.onclick = () => {
          activeSubcategory = s;
          level = 2;
          renderLevel();
        };
        grid.appendChild(tile);
      }
      content.appendChild(grid);
      return;
    }

    // level 2: products of the active subcategory - a Pinterest-style
    // PHOTO-ONLY gallery exactly like the app's catalog level 3: every
    // tile is the product's photo at its NATURAL aspect ratio (no
    // labels, no steppers on the tiles). Tapping a photo opens the
    // app-style product viewer: full-screen swipeable pages with the
    // variant -/+ rows (see openProductViewer).
    setCrumb(activeCategory.name);
    const prods = catalog.products.filter(
      (p) => p.subcategoryId === activeSubcategory.id,
    );
    if (prods.length) {
      const grid = document.createElement('div');
      grid.className = 'gallery';
      prods.forEach((p, idx) => {
        const tile = document.createElement('div');
        tile.className = 'gallery-tile' + (p.stockOut ? ' sold-out' : '');
        if (p.stockOut) {
          const flag = document.createElement('div');
          flag.className = 'sold-out-flag';
          flag.textContent = 'OUT OF STOCK';
          tile.appendChild(flag);
        }
        tile.appendChild(photoEl(p.photoUrl, 'gallery-photo'));
        tile.onclick = () => openProductViewer(prods, idx);
        grid.appendChild(tile);
      });
      content.appendChild(grid);
    }
    if (!prods.length) {
      const empty = document.createElement('p');
      empty.className = 'dim';
      empty.textContent = 'No products in this subcategory.';
      content.appendChild(empty);
    }
  }

  // --------------------- product viewer (app-style) ---------------------
  // Mirrors the app's ProductDetailScreen: full-screen swipeable pages,
  // one product per page - big photo, name + price, then the vendor's
  // variant rows with -/+ steppers. Swiping (or the scroll-snap strip)
  // moves to the next/previous product of the same subcategory.

  let viewerProds = [];
  let viewerIdx = 0;

  function openProductViewer(prods, idx) {
    viewerProds = prods;
    viewerIdx = idx;
    const pages = $('pv-pages');
    pages.innerHTML = '';
    prods.forEach((p, i) => pages.appendChild(pvPage(p, i)));
    // Jump straight to the tapped product (no smooth scroll delay).
    pages.scrollLeft = idx * pages.clientWidth;
    updateViewerHead();
    $('product-viewer').classList.remove('hidden');
    document.body.style.overflow = 'hidden';
  }

  function closeProductViewer() {
    $('product-viewer').classList.add('hidden');
    document.body.style.overflow = '';
    // The cart lines may have changed while the viewer was open.
    renderCartPanel();
  }

  function updateViewerHead() {
    $('pv-count').textContent =
      (viewerIdx + 1) + ' / ' + viewerProds.length;
  }

  // One full-screen page of the viewer: photo + variant steppers.
  function pvPage(p, i) {
    const page = document.createElement('div');
    page.className = 'pv-page';
    page.dataset.index = String(i);

    const photoWrap = document.createElement('div');
    photoWrap.className = 'pv-photo-wrap' + (p.stockOut ? ' sold-out-badge' : '');
    photoWrap.appendChild(photoEl(p.photoUrl, 'pv-photo'));
    if (p.stockOut) {
      const flag = document.createElement('div');
      flag.className = 'sold-out-flag';
      flag.textContent = 'OUT OF STOCK';
      photoWrap.appendChild(flag);
    }
    page.appendChild(photoWrap);

    const body = document.createElement('div');
    body.className = 'pv-body';
    const title = document.createElement('div');
    title.className = 'prod-title' + (p.stockOut ? ' sold-out' : '');
    const h3 = document.createElement('h3');
    h3.textContent = p.name;
    title.appendChild(h3);
    if (p.rate > 0) {
      const price = document.createElement('span');
      price.className = 'prod-price';
      price.textContent = money(p.rate);
      title.appendChild(price);
    }
    body.appendChild(title);

    const labels = (p.variants && p.variants.length)
      ? p.variants
      : ((p.sizes && p.sizes.length) ? p.sizes : ['']);
    for (const label of labels) {
      const out = p.stockOut || (p.stockOutVariants || []).includes(label);
      body.appendChild(variantRow(p, label, out));
    }
    page.appendChild(body);
    return page;
  }

  // Debounced scroll handler: the scroll-snap strip reports which
  // product page is in view.
  let pvScrollTimer = null;
  function onViewerScroll() {
    if (pvScrollTimer) clearTimeout(pvScrollTimer);
    pvScrollTimer = setTimeout(() => {
      const pages = $('pv-pages');
      const w = pages.clientWidth || 1;
      const i = Math.round(pages.scrollLeft / w);
      if (i !== viewerIdx && i >= 0 && i < viewerProds.length) {
        viewerIdx = i;
        updateViewerHead();
      }
    }, 60);
  }

  function variantRow(p, label, out) {
    const row = document.createElement('div');
    row.className = 'variant-row' + (out ? ' out' : '');

    if (label) {
      const chip = document.createElement('span');
      chip.className = 'chip';
      chip.textContent = label;
      row.appendChild(chip);
    }

    const qtyBadge = document.createElement('span');
    qtyBadge.className = 'qty-badge';
    row.appendChild(qtyBadge);

    const stepper = document.createElement('div');
    stepper.className = 'stepper';

    const minus = document.createElement('button');
    minus.className = 'step-btn minus';
    minus.type = 'button';
    minus.textContent = '\u2212';
    const plus = document.createElement('button');
    plus.className = 'step-btn';
    plus.type = 'button';
    plus.textContent = '+';

    const key = cartKey(p.id, label);
    const refresh = () => {
      const line = cart.get(key);
      qtyBadge.textContent = line ? line.qty : '';
      minus.disabled = !line;
      plus.disabled = out;
    };
    minus.onclick = () => { step(p, label, -1); refresh(); };
    plus.onclick = () => {
      if (!cart.has(key)) {
        const def = (p.variantQty && p.variantQty[label]) || 1;
        step(p, label, Math.max(1, def));
      } else {
        step(p, label, 1);
      }
      refresh();
    };
    stepper.appendChild(minus);
    stepper.appendChild(plus);
    row.appendChild(stepper);
    refresh();
    return row;
  }

  function cartKey(productId, label) {
    return `${productId}|\u0000${label}`;
  }

  function step(p, label, delta) {
    const key = cartKey(p.id, label);
    const line = cart.get(key);
    if (!line) {
      if (delta > 0) {
        cart.set(key, {
          productId: p.id, name: p.name, rate: p.rate,
          variant: label, size: '', qty: delta,
        });
      }
    } else {
      line.qty += delta;
      if (line.qty <= 0) cart.delete(key);
    }
    updateCartBar();
    renderCartPanel();
  }

  // ------------------------- cart -------------------------

  function cartTotal() {
    let t = 0;
    for (const l of cart.values()) t += l.qty * l.rate;
    return t;
  }

  function updateCartBar() {
    const count = [...cart.values()].reduce((a, l) => a + l.qty, 0);
    // Header cart button (same job as the app's AppBar cart): the
    // count badge appears as soon as the cart holds anything.
    const hCount = $('header-cart-count');
    hCount.textContent = count;
    hCount.classList.toggle('hidden', count === 0);
    const bar = $('cart-bar');
    if (count === 0) {
      bar.classList.add('hidden');
      return;
    }
    bar.classList.remove('hidden');
    $('cart-bar-count').textContent =
      count + (count === 1 ? ' item' : ' items');
    $('cart-bar-total').textContent = money(cartTotal());
  }

  function openCart() {
    renderCartPanel();
    $('cart-overlay').classList.remove('hidden');
  }

  function closeCart() {
    $('cart-overlay').classList.add('hidden');
    hideAllFieldErrors();
  }

  function renderCartPanel() {
    const box = $('cart-lines');
    box.innerHTML = '';
    for (const [key, l] of cart.entries()) {
      const line = document.createElement('div');
      line.className = 'cart-line';

      const names = document.createElement('div');
      names.className = 'names';
      const b = document.createElement('b');
      b.textContent = l.name;
      names.appendChild(b);
      if (l.variant) {
        const s = document.createElement('span');
        s.textContent = l.variant;
        names.appendChild(s);
      }
      line.appendChild(names);

      const stepper = document.createElement('div');
      stepper.className = 'stepper';
      const minus = document.createElement('button');
      minus.className = 'step-btn minus';
      minus.textContent = '\u2212';
      const qty = document.createElement('span');
      qty.className = 'qty-badge';
      qty.textContent = l.qty;
      const plus = document.createElement('button');
      plus.className = 'step-btn';
      plus.textContent = '+';
      minus.onclick = () => { stepByKey(key, -1); renderCartPanel(); };
      plus.onclick = () => { stepByKey(key, 1); renderCartPanel(); };
      stepper.appendChild(minus);
      stepper.appendChild(qty);
      stepper.appendChild(plus);
      line.appendChild(stepper);

      const price = document.createElement('span');
      price.className = 'price';
      price.textContent = money(l.qty * l.rate);
      line.appendChild(price);

      const trash = document.createElement('button');
      trash.className = 'trash';
      trash.type = 'button';
      trash.innerHTML = '&#128465;';
      trash.onclick = () => { cart.delete(key); updateCartBar(); renderCartPanel(); };
      line.appendChild(trash);

      box.appendChild(line);
    }
    if (!cart.size) {
      const empty = document.createElement('p');
      empty.className = 'dim';
      empty.textContent = 'Cart is empty. Browse the catalog and add products.';
      box.appendChild(empty);
    }
    $('cart-total').textContent = money(cartTotal());
    $('place-order-total').textContent = cart.size
      ? '\u2022  ' + money(cartTotal())
      : '';
  }

  function stepByKey(key, delta) {
    const l = cart.get(key);
    if (!l) return;
    l.qty += delta;
    if (l.qty <= 0) cart.delete(key);
    updateCartBar();
  }

  // ------------------------- checkout -------------------------

  function fieldError(name, message) {
    const el = document.querySelector(`.field-error[data-error="${name}"]`);
    if (el) {
      el.textContent = message;
      el.classList.remove('hidden');
    }
    const input = document.getElementById('f-' + name);
    if (input) input.classList.add('invalid');
    // An error inside the collapsed "More details" section must be
    // VISIBLE - open the section automatically when it holds the
    // problem field.
    if (name === 'name' || name === 'mobile' || name === 'address' ||
        name === 'note') {
      openMore();
    }
  }

  function hideAllFieldErrors() {
    for (const el of document.querySelectorAll('.field-error')) {
      el.classList.add('hidden');
      el.textContent = '';
    }
    for (const el of document.querySelectorAll('#checkout-form input')) {
      el.classList.remove('invalid');
    }
    $('submit-error').classList.add('hidden');
  }

  // ---------------- fast checkout "More" section ----------------

  // The collapsible optional section (name / mobile / address / note).
  // City + Shop name are the ONLY fields on the main form.
  function openMore() {
    $('more-fields').classList.remove('hidden');
    $('more-toggle').setAttribute('aria-expanded', 'true');
  }

  function toggleMore() {
    const fields = $('more-fields');
    const open = fields.classList.toggle('hidden') === false;
    $('more-toggle').setAttribute('aria-expanded', open ? 'true' : 'false');
  }

  function validateLocally() {
    hideAllFieldErrors();
    let ok = true;
    const need = (id, label) => {
      const v = $(id).value.trim();
      if (!v) {
        fieldError(label, 'Please enter your ' + label + '.');
        ok = false;
        return '';
      }
      return v;
    };
    const city = need('f-city', 'city');
    const shop = need('f-shop', 'shop');
    // Everything below is OPTIONAL: mobile is validated only when the
    // customer typed something; an empty name rides along as the shop
    // name (the vendor always sees a clear "who ordered this").
    const name = $('f-name').value.trim();
    const mobile = $('f-mobile').value.trim();
    if (mobile !== '' && !/^\d{10}$/.test(mobile)) {
      fieldError('mobile', 'Please enter a valid 10-digit mobile number.');
      ok = false;
    }
    const address = $('f-address').value.trim();
    return ok ? {
      name: name || shop,
      shop,
      city,
      address,
      mobile,
    } : null;
  }

  function setSubmitting(busy) {
    submitting = busy;
    const btn = $('place-order');
    btn.disabled = busy;
    $('place-order-label').textContent = busy ? 'Placing order\u2026' : 'Place Order';
    $('place-order-spinner').classList.toggle('hidden', !busy);
  }

  function onSubmit(event) {
    event.preventDefault();
    if (submitting) return; // double-tap guard (plus idempotency key)
    if (!cart.size) {
      const el = $('submit-error');
      el.textContent = 'Your cart is empty.';
      el.classList.remove('hidden');
      return;
    }
    const form = validateLocally();
    if (!form) return;

    setSubmitting(true);
    hideAllFieldErrors();

    const body = {
      token,
      name: form.name,
      shop: form.shop,
      city: form.city,
      address: form.address,
      mobile: form.mobile,
      note: $('f-note').value.trim(),
      items: [...cart.values()].map((l) => ({
        productId: l.productId,
        name: l.name,
        rate: l.rate,
        size: l.size,
        variant: l.variant,
        qty: l.qty,
      })),
      idempotencyKey,
      website: $('website').value, // honeypot
    };

    fetchJson(SUBMIT_ORDER_URL, body)
      .then(({ status, data }) => {
        if (status === 200 && data && data.ok && data.orderNumber) {
          $('order-number').textContent = data.orderNumber;
          closeCart();
          show('page-success');
          return;
        }
        if (status === 404 || status === 410) {
          closeCart();
          linkExpired();
          return;
        }
        setSubmitting(false);
        const err = (data && data.error) || {};
        if (err.field) {
          fieldError(err.field, err.message || 'Please check this field.');
        } else {
          const el = $('submit-error');
          el.textContent = err.message ||
            'Order could not be placed. Please try again.';
          el.classList.remove('hidden');
        }
      })
      .catch(() => {
        setSubmitting(false);
        const el = $('submit-error');
        el.textContent = 'No connection. Please try again.';
        el.classList.remove('hidden');
      });
  }

  // ------------------------- boot -------------------------

  $('crumb-back').onclick = () => {
    level = Math.max(0, level - 1);
    renderLevel();
  };
  $('cart-bar').onclick = openCart;
  $('header-cart').onclick = openCart;
  $('cart-close').onclick = closeCart;
  $('cart-overlay').onclick = (e) => {
    if (e.target === $('cart-overlay')) closeCart();
  };
  $('pv-close').onclick = closeProductViewer;
  $('pv-pages').addEventListener('scroll', onViewerScroll, { passive: true });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' &&
        !$('product-viewer').classList.contains('hidden')) {
      closeProductViewer();
    }
  });
  $('checkout-form').addEventListener('submit', onSubmit);
  $('more-toggle').addEventListener('click', toggleMore);
  $('error-retry').onclick = loadCatalog;
  $('f-note').maxLength = 500;

  token = (location.pathname.match(/\/c\/([A-Za-z0-9-]+)/) || [])[1] ||
    (new URLSearchParams(location.search).get('token') || '');
  if (!token) {
    linkExpired();
  } else {
    loadCatalog();
  }
})();
