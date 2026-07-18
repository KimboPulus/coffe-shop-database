CREATE TABLE IF NOT EXISTS inventory_items (
    inventory_item_id BIGSERIAL PRIMARY KEY,
    sku TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL,
    category TEXT NOT NULL,
    unit TEXT NOT NULL,
    quantity_on_hand NUMERIC(12, 3) NOT NULL CHECK (quantity_on_hand >= 0),
    reorder_threshold NUMERIC(12, 3) NOT NULL CHECK (reorder_threshold >= 0),
    unit_cost NUMERIC(10, 4) NOT NULL CHECK (unit_cost >= 0),
    is_low_stock BOOLEAN NOT NULL DEFAULT FALSE,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS products (
    product_id BIGSERIAL PRIMARY KEY,
    sku TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL UNIQUE,
    category TEXT NOT NULL,
    price NUMERIC(10, 2) NOT NULL CHECK (price > 0),
    active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS recipes (
    product_id BIGINT NOT NULL REFERENCES products(product_id) ON DELETE CASCADE,
    inventory_item_id BIGINT NOT NULL REFERENCES inventory_items(inventory_item_id),
    quantity_required NUMERIC(12, 3) NOT NULL CHECK (quantity_required > 0),
    PRIMARY KEY (product_id, inventory_item_id)
);

CREATE TABLE IF NOT EXISTS sales (
    sale_id BIGSERIAL PRIMARY KEY,
    sold_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    barista TEXT NOT NULL DEFAULT 'House',
    channel TEXT NOT NULL DEFAULT 'counter' CHECK (channel IN ('counter', 'mobile', 'catering')),
    notes TEXT
);

ALTER TABLE sales ADD COLUMN IF NOT EXISTS request_id TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS uq_sales_request_id ON sales(request_id) WHERE request_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS sale_items (
    sale_item_id BIGSERIAL PRIMARY KEY,
    sale_id BIGINT NOT NULL REFERENCES sales(sale_id) ON DELETE CASCADE,
    product_id BIGINT NOT NULL REFERENCES products(product_id),
    quantity INTEGER NOT NULL CHECK (quantity > 0),
    unit_price NUMERIC(10, 2) CHECK (unit_price > 0),
    line_total NUMERIC(10, 2) GENERATED ALWAYS AS ((quantity::NUMERIC * unit_price)) STORED
);

CREATE TABLE IF NOT EXISTS inventory_movements (
    movement_id BIGSERIAL PRIMARY KEY,
    inventory_item_id BIGINT NOT NULL REFERENCES inventory_items(inventory_item_id),
    sale_item_id BIGINT REFERENCES sale_items(sale_item_id) ON DELETE SET NULL,
    movement_type TEXT NOT NULL CHECK (movement_type IN ('sale', 'restock', 'adjustment')),
    quantity_delta NUMERIC(12, 3) NOT NULL CHECK (quantity_delta <> 0),
    note TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS stock_alerts (
    alert_id BIGSERIAL PRIMARY KEY,
    inventory_item_id BIGINT NOT NULL REFERENCES inventory_items(inventory_item_id),
    alert_type TEXT NOT NULL DEFAULT 'low_stock',
    message TEXT NOT NULL,
    previous_quantity NUMERIC(12, 3) NOT NULL,
    current_quantity NUMERIC(12, 3) NOT NULL,
    threshold_quantity NUMERIC(12, 3) NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    acknowledged_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_sales_sold_at ON sales(sold_at);
CREATE INDEX IF NOT EXISTS idx_sale_items_sale_id ON sale_items(sale_id);
CREATE INDEX IF NOT EXISTS idx_inventory_movements_item_time ON inventory_movements(inventory_item_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_stock_alerts_open ON stock_alerts(created_at DESC) WHERE acknowledged_at IS NULL;

CREATE OR REPLACE FUNCTION set_inventory_low_stock_flag()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.is_low_stock := NEW.quantity_on_hand <= NEW.reorder_threshold;
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS inventory_low_stock_flag_before_write ON inventory_items;
CREATE TRIGGER inventory_low_stock_flag_before_write
BEFORE INSERT OR UPDATE ON inventory_items
FOR EACH ROW
EXECUTE FUNCTION set_inventory_low_stock_flag();

CREATE OR REPLACE FUNCTION create_low_stock_alert()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.quantity_on_hand <= NEW.reorder_threshold
       AND OLD.quantity_on_hand > OLD.reorder_threshold THEN
        INSERT INTO stock_alerts (
            inventory_item_id,
            message,
            previous_quantity,
            current_quantity,
            threshold_quantity
        )
        VALUES (
            NEW.inventory_item_id,
            format('%s is low: %s %s left, threshold is %s %s.',
                   NEW.name,
                   NEW.quantity_on_hand,
                   NEW.unit,
                   NEW.reorder_threshold,
                   NEW.unit),
            OLD.quantity_on_hand,
            NEW.quantity_on_hand,
            NEW.reorder_threshold
        );
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS inventory_low_stock_alert_after_update ON inventory_items;
CREATE TRIGGER inventory_low_stock_alert_after_update
AFTER UPDATE OF quantity_on_hand ON inventory_items
FOR EACH ROW
EXECUTE FUNCTION create_low_stock_alert();

CREATE OR REPLACE FUNCTION set_sale_item_unit_price()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.unit_price IS NULL THEN
        SELECT price
        INTO NEW.unit_price
        FROM products
        WHERE product_id = NEW.product_id;
    END IF;

    IF NEW.unit_price IS NULL THEN
        RAISE EXCEPTION 'Could not find a menu price for product_id %', NEW.product_id;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sale_items_before_insert_price ON sale_items;
CREATE TRIGGER sale_items_before_insert_price
BEFORE INSERT ON sale_items
FOR EACH ROW
EXECUTE FUNCTION set_sale_item_unit_price();

CREATE OR REPLACE FUNCTION consume_recipe_inventory()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    ingredient RECORD;
    needed NUMERIC(12, 3);
    available NUMERIC(12, 3);
BEGIN
    FOR ingredient IN
        SELECT
            r.inventory_item_id,
            r.quantity_required,
            i.name,
            i.unit
        FROM recipes r
        JOIN inventory_items i ON i.inventory_item_id = r.inventory_item_id
        WHERE r.product_id = NEW.product_id
    LOOP
        needed := ingredient.quantity_required * NEW.quantity;

        SELECT quantity_on_hand
        INTO available
        FROM inventory_items
        WHERE inventory_item_id = ingredient.inventory_item_id
        FOR UPDATE;

        IF available < needed THEN
            RAISE EXCEPTION 'Not enough % for this sale. Need % %, have % %.',
                ingredient.name,
                needed,
                ingredient.unit,
                available,
                ingredient.unit;
        END IF;

        UPDATE inventory_items
        SET quantity_on_hand = quantity_on_hand - needed
        WHERE inventory_item_id = ingredient.inventory_item_id;

        INSERT INTO inventory_movements (
            inventory_item_id,
            sale_item_id,
            movement_type,
            quantity_delta,
            note
        )
        VALUES (
            ingredient.inventory_item_id,
            NEW.sale_item_id,
            'sale',
            -needed,
            format('Recipe usage for sale item %s', NEW.sale_item_id)
        );
    END LOOP;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sale_items_after_insert_inventory ON sale_items;
CREATE TRIGGER sale_items_after_insert_inventory
AFTER INSERT ON sale_items
FOR EACH ROW
EXECUTE FUNCTION consume_recipe_inventory();

CREATE OR REPLACE VIEW sale_item_profit AS
WITH item_costs AS (
    SELECT
        si.sale_item_id,
        COALESCE(SUM(r.quantity_required * si.quantity * i.unit_cost), 0)::NUMERIC(10, 2) AS ingredient_cost
    FROM sale_items si
    LEFT JOIN recipes r ON r.product_id = si.product_id
    LEFT JOIN inventory_items i ON i.inventory_item_id = r.inventory_item_id
    GROUP BY si.sale_item_id
)
SELECT
    si.sale_item_id,
    s.sale_id,
    s.sold_at,
    s.barista,
    s.channel,
    p.product_id,
    p.name AS product_name,
    p.category,
    si.quantity,
    si.unit_price,
    si.line_total,
    ic.ingredient_cost,
    (si.line_total - ic.ingredient_cost)::NUMERIC(10, 2) AS gross_profit
FROM sale_items si
JOIN sales s ON s.sale_id = si.sale_id
JOIN products p ON p.product_id = si.product_id
JOIN item_costs ic ON ic.sale_item_id = si.sale_item_id;

CREATE OR REPLACE VIEW daily_sales_summary AS
SELECT
    sold_at::DATE AS sale_date,
    COUNT(DISTINCT sale_id) AS orders,
    SUM(quantity) AS drinks_sold,
    SUM(line_total)::NUMERIC(10, 2) AS revenue,
    SUM(ingredient_cost)::NUMERIC(10, 2) AS ingredient_cost,
    SUM(gross_profit)::NUMERIC(10, 2) AS gross_profit,
    ROUND((SUM(gross_profit) / NULLIF(SUM(line_total), 0)) * 100, 1) AS gross_margin_percent
FROM sale_item_profit
GROUP BY sold_at::DATE;

CREATE OR REPLACE VIEW menu_mix_summary AS
SELECT
    product_id,
    product_name,
    category,
    SUM(quantity) AS drinks_sold,
    SUM(line_total)::NUMERIC(10, 2) AS revenue,
    SUM(gross_profit)::NUMERIC(10, 2) AS gross_profit
FROM sale_item_profit
GROUP BY product_id, product_name, category;

CREATE OR REPLACE VIEW inventory_snapshot AS
SELECT
    inventory_item_id,
    sku,
    name,
    category,
    unit,
    quantity_on_hand,
    reorder_threshold,
    unit_cost,
    (quantity_on_hand * unit_cost)::NUMERIC(10, 2) AS inventory_value,
    is_low_stock,
    CASE
        WHEN quantity_on_hand <= reorder_threshold THEN 'low'
        WHEN quantity_on_hand <= reorder_threshold * 1.5 THEN 'watch'
        ELSE 'ok'
    END AS stock_state,
    updated_at
FROM inventory_items;
