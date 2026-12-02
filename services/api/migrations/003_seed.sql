INSERT INTO orders (customer, item, status, eta_minutes)
SELECT seed.customer, seed.item, seed.status, seed.eta_minutes
FROM (VALUES
  ('Asha', 'Veg biryani', 'delivered', 0),
  ('Ravi', 'Masala dosa', 'preparing', 12),
  ('Meena', 'Cold coffee', 'placed', NULL)
) AS seed(customer, item, status, eta_minutes)
WHERE NOT EXISTS (
  SELECT 1 FROM orders o
  WHERE o.customer = seed.customer AND o.item = seed.item
);
