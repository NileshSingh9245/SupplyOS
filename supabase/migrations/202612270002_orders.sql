-- Migration 0002: Orders tables

-- ============================================
-- orders
-- ============================================
CREATE TABLE orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  order_number TEXT NOT NULL,
  customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
  warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'confirmed', 'reserved', 'picked', 'packed', 'out_for_delivery', 'delivered', 'paid', 'completed', 'cancelled')),
  channel TEXT NOT NULL DEFAULT 'app',
  subtotal NUMERIC(14, 2) NOT NULL DEFAULT 0,
  tax_total NUMERIC(14, 2) NOT NULL DEFAULT 0,
  discount_total NUMERIC(14, 2) NOT NULL DEFAULT 0,
  grand_total NUMERIC(14, 2) NOT NULL DEFAULT 0,
  amount_paid NUMERIC(14, 2) NOT NULL DEFAULT 0,
  payment_mode TEXT NOT NULL DEFAULT 'cash' CHECK (payment_mode IN ('cash', 'credit')),
  credit_hold_amount NUMERIC(14, 2) NOT NULL DEFAULT 0,
  scheduled_delivery_date DATE,
  delivery_address TEXT,
  notes TEXT,
  created_by UUID REFERENCES profiles(id),
  confirmed_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  cancelled_at TIMESTAMPTZ,
  meta JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT orders_tenant_number_unique UNIQUE (tenant_id, order_number),
  CONSTRAINT orders_financial_totals CHECK (
    subtotal >= 0 AND subtotal <= 999999999999.99
    AND tax_total >= 0 AND tax_total <= 999999999999.99
    AND discount_total >= 0 AND discount_total <= 999999999999.99
    AND grand_total >= 0 AND grand_total <= 999999999999.99
    AND amount_paid >= 0 AND amount_paid <= grand_total
  ),
  CONSTRAINT orders_credit_hold CHECK (
    credit_hold_amount >= 0 AND credit_hold_amount <= grand_total
    AND (
      (payment_mode = 'credit' AND status IN ('pending', 'confirmed', 'reserved', 'picked', 'packed', 'out_for_delivery') AND credit_hold_amount = grand_total)
      OR (credit_hold_amount = 0 AND (payment_mode = 'cash' OR status IN ('delivered', 'paid', 'completed', 'cancelled')))
    )
  )
);

-- ============================================
-- order_items
-- ============================================
CREATE TABLE order_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  product_sku TEXT NOT NULL,
  product_name TEXT NOT NULL,
  quantity NUMERIC(16, 3) NOT NULL,
  unit_price NUMERIC(14, 2) NOT NULL,
  gst_rate NUMERIC(5, 2) NOT NULL DEFAULT 0,
  line_subtotal NUMERIC(14, 2) NOT NULL,
  line_tax NUMERIC(14, 2) NOT NULL DEFAULT 0,
  line_total NUMERIC(14, 2) NOT NULL,
  picked_qty NUMERIC(16, 3) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT order_items_financial_line CHECK (
    quantity > 0 AND quantity <= 9999999999999.999
    AND picked_qty >= 0 AND picked_qty <= quantity
    AND unit_price >= 0 AND unit_price <= 999999999999.99
    AND gst_rate >= 0 AND gst_rate <= 999.99
    AND line_subtotal >= 0 AND line_subtotal <= 999999999999.99
    AND line_tax >= 0 AND line_tax <= 999999999999.99
    AND line_total >= 0 AND line_total <= 999999999999.99
  )
);

-- ============================================
-- order_reservations
-- ============================================
CREATE TABLE order_reservations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  order_item_id UUID NOT NULL REFERENCES order_items(id) ON DELETE CASCADE,
  inventory_item_id UUID NOT NULL REFERENCES inventory_items(id) ON DELETE RESTRICT,
  quantity NUMERIC(16, 3) NOT NULL,
  released_at TIMESTAMPTZ,
  fulfilled_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT reservations_quantity CHECK (quantity > 0 AND quantity <= 9999999999999.999)
);

-- ============================================
-- order_status_history
-- ============================================
CREATE TABLE order_status_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  from_status TEXT,
  to_status TEXT NOT NULL,
  actor_id UUID REFERENCES profiles(id),
  note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================
-- Enable RLS
-- ============================================
ALTER TABLE orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE order_status_history ENABLE ROW LEVEL SECURITY;

-- ============================================
-- RLS Policies: orders
-- ============================================
CREATE POLICY "orders_select_own_tenant" ON orders
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant', 'customer')
);

CREATE POLICY "orders_insert_staff" ON orders
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "orders_update_staff" ON orders
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

-- ============================================
-- RLS Policies: order_items (inherit from orders)
-- ============================================
CREATE POLICY "order_items_select_own_tenant" ON order_items
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND EXISTS (
    SELECT 1 FROM orders o WHERE o.id = order_items.order_id AND o.tenant_id = order_items.tenant_id
  )
);

CREATE POLICY "order_items_insert_staff" ON order_items
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND EXISTS (
    SELECT 1 FROM orders o WHERE o.id = order_items.order_id AND o.tenant_id = order_items.tenant_id
  )
);

-- ============================================
-- RLS Policies: order_reservations
-- ============================================
CREATE POLICY "order_reservations_select_own_tenant" ON order_reservations
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND EXISTS (
    SELECT 1 FROM orders o WHERE o.id = order_reservations.order_id AND o.tenant_id = order_reservations.tenant_id
  )
);

CREATE POLICY "order_reservations_insert_service" ON order_reservations
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
);

-- ============================================
-- RLS Policies: order_status_history
-- ============================================
CREATE POLICY "order_status_history_select_own_tenant" ON order_status_history
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND EXISTS (
    SELECT 1 FROM orders o WHERE o.id = order_status_history.order_id AND o.tenant_id = order_status_history.tenant_id
  )
);

CREATE POLICY "order_status_history_insert_service" ON order_status_history
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
);

-- ============================================
-- Indexes
-- ============================================
CREATE INDEX ix_orders_tenant_number ON orders(tenant_id, order_number);
CREATE INDEX ix_orders_tenant_status ON orders(tenant_id, status);
CREATE INDEX ix_orders_customer ON orders(customer_id);
CREATE INDEX ix_order_items_order ON order_items(order_id);
CREATE INDEX ix_reservations_order ON order_reservations(order_id);
CREATE INDEX ix_osh_order ON order_status_history(order_id);

-- ============================================
-- Updated at triggers
-- ============================================
CREATE TRIGGER update_orders_updated_at BEFORE UPDATE ON orders FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_order_items_updated_at BEFORE UPDATE ON order_items FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_order_reservations_updated_at BEFORE UPDATE ON order_reservations FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();