const API = window.__API_BASE__ || '/api';

async function loadOrders() {
  const res = await fetch(API + '/orders');
  const orders = await res.json();
  if (!Array.isArray(orders)) {
    return;
  }
  const list = document.getElementById('orders');
  list.textContent = '';
  orders.forEach((o) => {
    const li = document.createElement('li');
    const id = document.createElement('b');
    id.textContent = '#' + o.id;
    li.appendChild(id);
    li.appendChild(document.createTextNode(' ' + o.customer + ' - ' + o.item + ' '));
    const status = document.createElement('em');
    status.textContent = o.status;
    li.appendChild(status);
    li.appendChild(document.createTextNode(' (' + o.eta_text + ')'));
    list.appendChild(li);
  });
}

document.getElementById('add').addEventListener('click', async () => {
  const customer = document.getElementById('customer').value;
  const item = document.getElementById('item').value;
  const res = await fetch(API + '/orders', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ customer, item }),
  });
  document.getElementById('msg').textContent = res.ok ? 'Order placed!' : 'Something went wrong';
  loadOrders();
});

loadOrders();
setInterval(loadOrders, 5000);
