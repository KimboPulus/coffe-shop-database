INSERT INTO inventory_items (sku, name, category, unit, quantity_on_hand, reorder_threshold, unit_cost)
VALUES
    ('BEAN-HOUSE', 'House espresso beans', 'coffee', 'g', 9000, 1800, 0.0180),
    ('MILK-WHOLE', 'Whole milk', 'dairy', 'carton', 28, 8, 2.1000),
    ('MILK-OAT', 'Oat milk', 'dairy-free', 'carton', 14, 10, 3.2000),
    ('SYRUP-CARAMEL', 'Caramel syrup', 'syrup', 'ml', 1800, 500, 0.0150),
    ('SYRUP-VANILLA', 'Vanilla syrup', 'syrup', 'ml', 1400, 400, 0.0140),
    ('SAUCE-CHOC', 'Chocolate sauce', 'sauce', 'ml', 1200, 350, 0.0180),
    ('CUP-12OZ', '12 oz paper cups', 'paper goods', 'cup', 240, 60, 0.0900)
ON CONFLICT (sku) DO NOTHING;

INSERT INTO products (sku, name, category, price)
VALUES
    ('ESP', 'Espresso', 'coffee', 3.00),
    ('LATTE', 'Classic Latte', 'milk drinks', 5.25),
    ('OAT-FLAT', 'Oat Flat White', 'milk drinks', 5.75),
    ('CARAMEL-MAC', 'Caramel Macchiato', 'sweet drinks', 6.25),
    ('MOCHA', 'Mocha', 'sweet drinks', 5.95),
    ('COLD-BREW', 'Cold Brew', 'coffee', 4.75)
ON CONFLICT (sku) DO NOTHING;

INSERT INTO recipes (product_id, inventory_item_id, quantity_required)
SELECT p.product_id, i.inventory_item_id, r.quantity_required
FROM (
    VALUES
        ('ESP', 'BEAN-HOUSE', 18.000),
        ('ESP', 'CUP-12OZ', 1.000),
        ('LATTE', 'BEAN-HOUSE', 18.000),
        ('LATTE', 'MILK-WHOLE', 0.300),
        ('LATTE', 'CUP-12OZ', 1.000),
        ('OAT-FLAT', 'BEAN-HOUSE', 18.000),
        ('OAT-FLAT', 'MILK-OAT', 0.250),
        ('OAT-FLAT', 'CUP-12OZ', 1.000),
        ('CARAMEL-MAC', 'BEAN-HOUSE', 18.000),
        ('CARAMEL-MAC', 'MILK-WHOLE', 0.250),
        ('CARAMEL-MAC', 'SYRUP-CARAMEL', 22.000),
        ('CARAMEL-MAC', 'CUP-12OZ', 1.000),
        ('MOCHA', 'BEAN-HOUSE', 18.000),
        ('MOCHA', 'MILK-WHOLE', 0.250),
        ('MOCHA', 'SAUCE-CHOC', 25.000),
        ('MOCHA', 'CUP-12OZ', 1.000),
        ('COLD-BREW', 'BEAN-HOUSE', 22.000),
        ('COLD-BREW', 'CUP-12OZ', 1.000)
) AS r(product_sku, inventory_sku, quantity_required)
JOIN products p ON p.sku = r.product_sku
JOIN inventory_items i ON i.sku = r.inventory_sku
ON CONFLICT (product_id, inventory_item_id) DO UPDATE
SET quantity_required = EXCLUDED.quantity_required;

WITH new_sale AS (
    INSERT INTO sales (sold_at, barista, channel, notes)
    SELECT now() - INTERVAL '5 hours', 'Mina', 'counter', 'seed:morning-rush-001'
    WHERE NOT EXISTS (SELECT 1 FROM sales WHERE notes = 'seed:morning-rush-001')
    RETURNING sale_id
)
INSERT INTO sale_items (sale_id, product_id, quantity)
SELECT new_sale.sale_id, products.product_id, item.quantity
FROM new_sale
JOIN (
    VALUES
        ('OAT-FLAT', 10),
        ('CARAMEL-MAC', 6),
        ('LATTE', 7)
) AS item(product_sku, quantity) ON TRUE
JOIN products ON products.sku = item.product_sku;

WITH new_sale AS (
    INSERT INTO sales (sold_at, barista, channel, notes)
    SELECT now() - INTERVAL '2 hours', 'Theo', 'mobile', 'seed:late-morning-mobile-002'
    WHERE NOT EXISTS (SELECT 1 FROM sales WHERE notes = 'seed:late-morning-mobile-002')
    RETURNING sale_id
)
INSERT INTO sale_items (sale_id, product_id, quantity)
SELECT new_sale.sale_id, products.product_id, item.quantity
FROM new_sale
JOIN (
    VALUES
        ('MOCHA', 5),
        ('COLD-BREW', 4),
        ('OAT-FLAT', 9)
) AS item(product_sku, quantity) ON TRUE
JOIN products ON products.sku = item.product_sku;

WITH new_sale AS (
    INSERT INTO sales (sold_at, barista, channel, notes)
    SELECT now() - INTERVAL '40 minutes', 'Ari', 'counter', 'seed:afternoon-counter-003'
    WHERE NOT EXISTS (SELECT 1 FROM sales WHERE notes = 'seed:afternoon-counter-003')
    RETURNING sale_id
)
INSERT INTO sale_items (sale_id, product_id, quantity)
SELECT new_sale.sale_id, products.product_id, item.quantity
FROM new_sale
JOIN (
    VALUES
        ('ESP', 12),
        ('CARAMEL-MAC', 4),
        ('LATTE', 6)
) AS item(product_sku, quantity) ON TRUE
JOIN products ON products.sku = item.product_sku;
