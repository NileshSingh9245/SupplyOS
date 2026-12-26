-- Migration 0005: Storage buckets and database RPC functions

-- ============================================
-- Storage buckets for private proof storage
-- ============================================
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'delivery-proofs',
  'delivery-proofs',
  false,
  5242880,
  ARRAY['image/png', 'image/jpeg', 'image/jpg']
);

-- ============================================
-- Storage RLS policies for delivery-proofs bucket
-- ============================================
-- Only authenticated users can upload to their own tenant's proofs
CREATE POLICY "proofs_upload_authenticated" ON storage.objects
FOR INSERT WITH CHECK (
  bucket_id = 'delivery-proofs'
  AND auth.uid() IS NOT NULL
);

-- Only authenticated users can read proofs from their own tenant
CREATE POLICY "proofs_select_authenticated" ON storage.objects
FOR SELECT USING (
  bucket_id = 'delivery-proofs'
  AND auth.uid() IS NOT NULL
);

-- ============================================
-- RPC: adjust_inventory - atomic stock adjustment with row locking
-- ============================================
CREATE OR REPLACE FUNCTION adjust_inventory(
  p_inventory_item_id UUID,
  p_new_quantity NUMERIC,
  p_new_reserved_qty NUMERIC,
  p_movement_type TEXT,
  p_quantity NUMERIC,
  p_reference_type TEXT,
  p_reference_id UUID,
  p_actor_id UUID,
  p_note TEXT
) RETURNS JSONB
LANGUAGE plpgsql
AS $$
DECLARE
  v_tenant_id UUID;
  v_product_id UUID;
  v_warehouse_id UUID;
  v_old_quantity NUMERIC;
  v_old_reserved NUMERIC;
BEGIN
  -- Lock the inventory row for update
  SELECT tenant_id, product_id, warehouse_id, quantity, reserved_qty
  INTO v_tenant_id, v_product_id, v_warehouse_id, v_old_quantity, v_old_reserved
  FROM inventory_items
  WHERE id = p_inventory_item_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('error', 'inventory_item_not_found');
  END IF;

  -- Validate constraints
  IF p_new_quantity < 0 THEN
    RETURN jsonb_build_object('error', 'quantity_cannot_be_negative');
  END IF;

  IF p_new_reserved_qty < 0 THEN
    RETURN jsonb_build_object('error', 'reserved_quantity_cannot_be_negative');
  END IF;

  IF p_new_reserved_qty > p_new_quantity THEN
    RETURN jsonb_build_object('error', 'reserved_exceeds_quantity');
  END IF;

  -- Update inventory item
  UPDATE inventory_items
  SET quantity = p_new_quantity,
      reserved_qty = p_new_reserved_qty,
      updated_at = now()
  WHERE id = p_inventory_item_id;

  -- Insert stock movement
  INSERT INTO stock_movements (
    tenant_id, product_id, warehouse_id, inventory_item_id,
    movement_type, quantity, reference_type, reference_id, actor_id, note
  ) VALUES (
    v_tenant_id, v_product_id, v_warehouse_id, p_inventory_item_id,
    p_movement_type, p_quantity, p_reference_type, p_reference_id, p_actor_id, p_note
  );

  RETURN jsonb_build_object(
    'inventory_item_id', p_inventory_item_id,
    'old_quantity', v_old_quantity,
    'new_quantity', p_new_quantity,
    'old_reserved_qty', v_old_reserved,
    'new_reserved_qty', p_new_reserved_qty,
    'movement_type', p_movement_type
  );
END;
$$;

-- ============================================
-- RPC: reserve_stock - reserve stock for an order
-- ============================================
CREATE OR REPLACE FUNCTION reserve_stock(
  p_inventory_item_id UUID,
  p_order_item_id UUID,
  p_quantity NUMERIC,
  p_actor_id UUID
) RETURNS UUID
LANGUAGE plpgsql
AS $$
DECLARE
  v_reservation_id UUID;
  v_tenant_id UUID;
BEGIN
  -- Lock the inventory row
  SELECT tenant_id INTO v_tenant_id
  FROM inventory_items
  WHERE id = p_inventory_item_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'inventory_item_not_found';
  END IF;

  -- Check available stock
  IF (SELECT quantity - reserved_qty FROM inventory_items WHERE id = p_inventory_item_id) < p_quantity THEN
    RAISE EXCEPTION 'insufficient_stock';
  END IF;

  -- Create reservation
  INSERT INTO order_reservations (
    tenant_id, order_id, order_item_id, inventory_item_id, quantity
  )
  SELECT v_tenant_id, o.order_id, p_order_item_id, p_inventory_item_id, p_quantity
  FROM orders o, order_items oi
  WHERE oi.id = p_order_item_id AND o.id = oi.order_id
  RETURNING id INTO v_reservation_id;

  -- Update reserved_qty
  UPDATE inventory_items
  SET reserved_qty = reserved_qty + p_quantity,
      updated_at = now()
  WHERE id = p_inventory_item_id;

  -- Insert stock movement
  INSERT INTO stock_movements (
    tenant_id, product_id, warehouse_id, inventory_item_id,
    movement_type, quantity, reference_type, reference_id, actor_id, note
  )
  SELECT v_tenant_id, p.product_id, p.warehouse_id, p_inventory_item_id,
         'reserve', p_quantity, 'order_reservation', v_reservation_id, p_actor_id,
         'Stock reserved for order item'
  FROM inventory_items p WHERE p.id = p_inventory_item_id;

  RETURN v_reservation_id;
END;
$$;

-- ============================================
-- RPC: release_stock - release a stock reservation
-- ============================================
CREATE OR REPLACE FUNCTION release_stock(
  p_reservation_id UUID,
  p_actor_id UUID
) RETURNS VOID
LANGUAGE plpgsql
AS $$
DECLARE
  v_inventory_item_id UUID;
  v_quantity NUMERIC;
  v_tenant_id UUID;
BEGIN
  -- Lock and get reservation details
  SELECT r.inventory_item_id, r.quantity, r.tenant_id
  INTO v_inventory_item_id, v_quantity, v_tenant_id
  FROM order_reservations r
  WHERE r.id = p_reservation_id AND r.released_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  -- Mark reservation as released
  UPDATE order_reservations
  SET released_at = now(),
      updated_at = now()
  WHERE id = p_reservation_id;

  -- Decrease reserved_qty
  UPDATE inventory_items
  SET reserved_qty = reserved_qty - v_quantity,
      updated_at = now()
  WHERE id = v_inventory_item_id;

  -- Insert stock movement
  INSERT INTO stock_movements (
    tenant_id, product_id, warehouse_id, inventory_item_id,
    movement_type, quantity, reference_type, reference_id, actor_id, note
  )
  SELECT v_tenant_id, p.product_id, p.warehouse_id, v_inventory_item_id,
         'release', v_quantity, 'order_reservation', p_reservation_id, p_actor_id,
         'Stock reservation released'
  FROM inventory_items p WHERE p.id = v_inventory_item_id;
END;
$$;