// small helpers, kept separate so they are easy to test

const ORDER_STATUSES = ['placed', 'preparing', 'out_for_delivery', 'delivered'];
const MAX_CUSTOMER_LENGTH = 100;
const MAX_ITEM_LENGTH = 200;

function isValidStatus(value) {
  return typeof value === 'string' && ORDER_STATUSES.includes(value);
}

function validateOrder(body) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    return { ok: false, error: 'body must be an object' };
  }
  if (typeof body.customer !== 'string' || body.customer.trim() === '') {
    return { ok: false, error: 'customer is required' };
  }
  if (body.customer.trim().length > MAX_CUSTOMER_LENGTH) {
    return { ok: false, error: 'customer must be at most ' + MAX_CUSTOMER_LENGTH + ' characters' };
  }
  if (typeof body.item !== 'string' || body.item.trim() === '') {
    return { ok: false, error: 'item is required' };
  }
  if (body.item.trim().length > MAX_ITEM_LENGTH) {
    return { ok: false, error: 'item must be at most ' + MAX_ITEM_LENGTH + ' characters' };
  }
  return { ok: true };
}

function formatOrder(row) {
  return {
    ...row,
    eta_text: row.eta_minutes == null ? 'calculating...' : row.eta_minutes + ' min',
  };
}

module.exports = {
  validateOrder,
  formatOrder,
  isValidStatus,
  ORDER_STATUSES,
  MAX_CUSTOMER_LENGTH,
  MAX_ITEM_LENGTH,
};
