'use strict';

// Pure total calculation. The SERVER reads the product rates; the
// client-sent total is never trusted.

/// Computes the order total from the vendor's own product documents.
/// Returns {ok:true, lines, total, itemsCount} on success or
/// {ok:false, message} naming the first problem (product deleted, out
/// of stock, unknown variant...). Rates are the vendor's live rates.
/// Total is rounded to 2 decimals to kill float dust.
function computeTotals(items, productsById) {
  const lines = [];
  let total = 0;

  for (const it of items) {
    const product = productsById.get(it.productId);
    if (!product || product.deleted === true) {
      const label = (product && product.name) || 'A product';
      return { ok: false, message: `${label} is no longer available. Please remove it from your cart.` };
    }
    if (product.stockOut === true) {
      return { ok: false, message: `${product.name} is out of stock. Please remove it from your cart.` };
    }
    // Only validate a variant against a product that actually USES the
    // variant list - a product with an empty list accepts any label.
    if (
      it.variant &&
      Array.isArray(product.variants) &&
      product.variants.length > 0 &&
      !product.variants.includes(it.variant)
    ) {
      return { ok: false, message: `${product.name}: unknown variant "${it.variant}".` };
    }
    if (
      it.size &&
      Array.isArray(product.sizes) &&
      product.sizes.length > 0 &&
      !product.sizes.includes(it.size)
    ) {
      return { ok: false, message: `${product.name}: unknown size "${it.size}".` };
    }
    const rate = Number(product.rate) || 0;
    total += rate * it.qty;
    lines.push({
      productId: it.productId,
      name: String(product.name || ''),
      rate,
      size: it.size,
      variant: it.variant,
      qty: it.qty,
    });
  }

  return {
    ok: true,
    lines,
    total: Math.round(total * 100) / 100,
    itemsCount: lines.length,
  };
}

module.exports = { computeTotals };
