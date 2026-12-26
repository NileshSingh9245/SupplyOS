-- Migration 0001: Initial schema - core tables
-- Enables Row Level Security (RLS) on all tables for tenant isolation

-- Enable UUID extension
CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- Enable RLS as default for all tables created in this migration

-- ============================================
-- tenants: multi-tenant organizations
-- ============================================
CREATE TABLE tenants (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  legal_name TEXT,
  gstin TEXT,
  address TEXT,
  phone TEXT,
  email TEXT,
  currency TEXT NOT NULL DEFAULT 'INR',
  is_setup_complete BOOLEAN NOT NULL DEFAULT FALSE,
  settings JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ
);

-- ============================================
-- profiles: links auth.users to tenants with role
-- Replaces the custom users table
-- ============================================
CREATE TABLE profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  email TEXT NOT NULL,
  full_name TEXT NOT NULL,
  phone TEXT,
  role TEXT NOT NULL DEFAULT 'customer' CHECK (role IN ('super_admin', 'warehouse_manager', 'accountant', 'delivery_partner', 'customer')),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  is_email_verified BOOLEAN NOT NULL DEFAULT FALSE,
  last_login_at TIMESTAMPTZ,
  failed_login_attempts INTEGER NOT NULL DEFAULT 0,
  locked_until TIMESTAMPTZ,
  session_version INTEGER NOT NULL DEFAULT 0,
  customer_id UUID, -- Optional link to customer record (only when role=customer)
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT profiles_tenant_email_unique UNIQUE (tenant_id, email)
);

-- ============================================
-- warehouses
-- ============================================
CREATE TABLE warehouses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  code TEXT NOT NULL,
  name TEXT NOT NULL,
  address TEXT,
  city TEXT,
  state TEXT,
  pincode TEXT,
  manager_id UUID REFERENCES profiles(id) ON DELETE SET NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT warehouses_tenant_code_unique UNIQUE (tenant_id, code)
);

-- ============================================
-- racks
-- ============================================
CREATE TABLE racks (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE CASCADE,
  code TEXT NOT NULL,
  label TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT racks_warehouse_code_unique UNIQUE (warehouse_id, code)
);

-- ============================================
-- shelves
-- ============================================
CREATE TABLE shelves (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE CASCADE,
  rack_id UUID NOT NULL REFERENCES racks(id) ON DELETE CASCADE,
  code TEXT NOT NULL,
  label TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT shelves_rack_code_unique UNIQUE (rack_id, code)
);

-- ============================================
-- categories
-- ============================================
CREATE TABLE categories (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  parent_id UUID REFERENCES categories(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT categories_tenant_name_unique UNIQUE (tenant_id, name)
);

-- ============================================
-- products
-- ============================================
CREATE TABLE products (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  sku TEXT NOT NULL,
  name TEXT NOT NULL,
  description TEXT,
  barcode TEXT,
  hsn_code TEXT,
  category_id UUID REFERENCES categories(id) ON DELETE SET NULL,
  unit TEXT NOT NULL DEFAULT 'pcs',
  pack_size NUMERIC(14, 3) NOT NULL DEFAULT 1,
  base_price NUMERIC(14, 2) NOT NULL DEFAULT 0,
  mrp NUMERIC(14, 2),
  gst_rate NUMERIC(5, 2) NOT NULL DEFAULT 0,
  reorder_level INTEGER NOT NULL DEFAULT 0,
  low_stock_threshold INTEGER NOT NULL DEFAULT 10,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  image_url TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT products_tenant_sku_unique UNIQUE (tenant_id, sku)
);

-- ============================================
-- batches
-- ============================================
CREATE TABLE batches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  batch_code TEXT NOT NULL,
  manufacture_date DATE,
  expiry_date DATE,
  supplier TEXT,
  purchase_cost NUMERIC(14, 2),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT batches_product_code_unique UNIQUE (product_id, batch_code)
);

-- ============================================
-- customers
-- ============================================
CREATE TABLE customers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  code TEXT NOT NULL,
  name TEXT NOT NULL,
  business_name TEXT,
  gstin TEXT,
  phone TEXT,
  email TEXT,
  address TEXT,
  city TEXT,
  state TEXT,
  pincode TEXT,
  customer_type TEXT NOT NULL DEFAULT 'cash' CHECK (customer_type IN ('cash', 'credit')),
  credit_limit NUMERIC(14, 2) NOT NULL DEFAULT 0,
  outstanding NUMERIC(14, 2) NOT NULL DEFAULT 0,
  credit_held NUMERIC(14, 2) NOT NULL DEFAULT 0,
  cash_funded_pending NUMERIC(14, 2) NOT NULL DEFAULT 0,
  price_tier TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  deleted_at TIMESTAMPTZ,
  CONSTRAINT customers_tenant_code_unique UNIQUE (tenant_id, code),
  CONSTRAINT customers_financial_balances CHECK (
    credit_limit >= 0 AND credit_limit <= 999999999999.99
    AND outstanding >= -999999999999.99 AND outstanding <= 999999999999.99
    AND credit_held >= 0 AND credit_held <= 999999999999.99
    AND cash_funded_pending >= 0 AND cash_funded_pending <= 999999999999.99
  )
);

-- ============================================
-- customer_prices
-- ============================================
CREATE TABLE customer_prices (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE CASCADE,
  price NUMERIC(14, 2) NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT customer_prices_customer_product_unique UNIQUE (customer_id, product_id)
);

-- ============================================
-- price_tiers
-- ============================================
CREATE TABLE price_tiers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  discount_pct NUMERIC(5, 2) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT price_tiers_tenant_name_unique UNIQUE (tenant_id, name)
);

-- ============================================
-- inventory_items
-- ============================================
CREATE TABLE inventory_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES products(id) ON DELETE RESTRICT,
  warehouse_id UUID NOT NULL REFERENCES warehouses(id) ON DELETE RESTRICT,
  rack_id UUID REFERENCES racks(id) ON DELETE SET NULL,
  shelf_id UUID REFERENCES shelves(id) ON DELETE SET NULL,
  batch_id UUID REFERENCES batches(id) ON DELETE SET NULL,
  quantity NUMERIC(16, 3) NOT NULL DEFAULT 0,
  reserved_qty NUMERIC(16, 3) NOT NULL DEFAULT 0,
  in_transit_qty NUMERIC(16, 3) NOT NULL DEFAULT 0,
  damaged_qty NUMERIC(16, 3) NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT inventory_quantity_nonneg CHECK (quantity >= 0),
  CONSTRAINT inventory_reserved_nonneg CHECK (reserved_qty >= 0),
  CONSTRAINT inventory_reserved_le_quantity CHECK (reserved_qty <= quantity),
  CONSTRAINT inventory_unique_location UNIQUE (tenant_id, product_id, warehouse_id, rack_id, shelf_id, batch_id)
);

-- ============================================
-- stock_movements
-- ============================================
CREATE TABLE stock_movements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  product_id UUID NOT NULL,
  warehouse_id UUID NOT NULL,
  inventory_item_id UUID REFERENCES inventory_items(id),
  movement_type TEXT NOT NULL,
  quantity NUMERIC(16, 3) NOT NULL,
  reference_type TEXT,
  reference_id UUID,
  actor_id UUID REFERENCES profiles(id),
  note TEXT,
  meta JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================
-- Enable RLS on all tables
-- ============================================
ALTER TABLE tenants ENABLE ROW LEVEL SECURITY;
ALTER TABLE profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE warehouses ENABLE ROW LEVEL SECURITY;
ALTER TABLE racks ENABLE ROW LEVEL SECURITY;
ALTER TABLE shelves ENABLE ROW LEVEL SECURITY;
ALTER TABLE categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE products ENABLE ROW LEVEL SECURITY;
ALTER TABLE batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE customer_prices ENABLE ROW LEVEL SECURITY;
ALTER TABLE price_tiers ENABLE ROW LEVEL SECURITY;
ALTER TABLE inventory_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE stock_movements ENABLE ROW LEVEL SECURITY;

-- ============================================
-- RLS Policies: Helper function for current user context
-- ============================================

CREATE OR REPLACE FUNCTION current_user_id() RETURNS UUID
LANGUAGE sql STABLE
AS $$
  SELECT auth.uid();
$$;

CREATE OR REPLACE FUNCTION current_user_tenant_id() RETURNS UUID
LANGUAGE plpgsql STABLE
AS $$
  DECLARE result UUID;
  BEGIN
    SELECT tenant_id INTO result FROM profiles WHERE id = auth.uid();
    RETURN result;
  END;
$$;

CREATE OR REPLACE FUNCTION current_user_role() RETURNS TEXT
LANGUAGE plpgsql STABLE
AS $$
  DECLARE result TEXT;
  BEGIN
    SELECT role INTO result FROM profiles WHERE id = auth.uid();
    RETURN result;
  END;
$$;

-- ============================================
-- RLS Policies: tenants
-- ============================================
CREATE POLICY "tenants_select_own_tenant" ON tenants
FOR SELECT USING (
  id = current_user_tenant_id()
);

CREATE POLICY "tenants_insert_owner" ON tenants
FOR INSERT WITH CHECK (true); -- Setup wizard creates initial tenant

CREATE POLICY "tenants_update_own_tenant" ON tenants
FOR UPDATE USING (id = current_user_tenant_id());

-- ============================================
-- RLS Policies: profiles
-- ============================================
CREATE POLICY "profiles_select_own_tenant" ON profiles
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
);

CREATE POLICY "profiles_insert_own" ON profiles
FOR INSERT WITH CHECK (id = auth.uid());

CREATE POLICY "profiles_update_own" ON profiles
FOR UPDATE USING (id = auth.uid());

CREATE POLICY "profiles_delete_own" ON profiles
FOR DELETE USING (id = auth.uid());

-- ============================================
-- RLS Policies: warehouses (owner, manager, accountant)
-- ============================================
CREATE POLICY "warehouses_select_own_tenant" ON warehouses
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "warehouses_insert_owner_manager" ON warehouses
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "warehouses_update_owner_manager" ON warehouses
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

-- ============================================
-- RLS Policies: racks, shelves (owner, manager, accountant)
-- ============================================
CREATE POLICY "racks_select_own_tenant" ON racks
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "racks_insert_owner_manager" ON racks
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "racks_update_owner_manager" ON racks
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "shelves_select_own_tenant" ON shelves
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "shelves_insert_owner_manager" ON shelves
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "shelves_update_owner_manager" ON shelves
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

-- ============================================
-- RLS Policies: categories (owner, manager, accountant write; all staff read)
-- ============================================
CREATE POLICY "categories_select_own_tenant" ON categories
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "categories_insert_owner_manager" ON categories
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "categories_update_owner_manager" ON categories
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

-- ============================================
-- RLS Policies: products (owner, manager write; all staff read; customer read via catalog)
-- ============================================
CREATE POLICY "products_select_own_tenant" ON products
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "products_insert_owner_manager" ON products
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "products_update_owner_manager" ON products
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

-- ============================================
-- RLS Policies: batches (owner, manager write; all staff read)
-- ============================================
CREATE POLICY "batches_select_own_tenant" ON batches
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "batches_insert_owner_manager" ON batches
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "batches_update_owner_manager" ON batches
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

-- ============================================
-- RLS Policies: customers (owner, accountant write; all staff read; customer own profile)
-- ============================================
CREATE POLICY "customers_select_own_tenant" ON customers
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant', 'customer')
);

CREATE POLICY "customers_insert_owner_accountant" ON customers
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

CREATE POLICY "customers_update_owner_accountant" ON customers
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

-- ============================================
-- RLS Policies: customer_prices (owner, accountant write; staff read)
-- ============================================
CREATE POLICY "customer_prices_select_own_tenant" ON customer_prices
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "customer_prices_insert_owner_accountant" ON customer_prices
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

CREATE POLICY "customer_prices_update_owner_accountant" ON customer_prices
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

CREATE POLICY "customer_prices_delete_owner_accountant" ON customer_prices
FOR DELETE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

-- ============================================
-- RLS Policies: price_tiers (owner, accountant write; staff read)
-- ============================================
CREATE POLICY "price_tiers_select_own_tenant" ON price_tiers
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "price_tiers_insert_owner_accountant" ON price_tiers
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

CREATE POLICY "price_tiers_update_owner_accountant" ON price_tiers
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

-- ============================================
-- RLS Policies: inventory_items (staff read; owner, manager write)
-- ============================================
CREATE POLICY "inventory_select_own_tenant" ON inventory_items
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "inventory_insert_owner_manager" ON inventory_items
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "inventory_update_owner_manager" ON inventory_items
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

-- ============================================
-- RLS Policies: stock_movements (staff read; system write via Edge Functions)
-- ============================================
CREATE POLICY "stock_movements_select_own_tenant" ON stock_movements
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "stock_movements_insert_service" ON stock_movements
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
);

-- ============================================
-- Indexes for performance
-- ============================================
CREATE INDEX ix_profiles_tenant_email ON profiles(tenant_id, email);
CREATE INDEX ix_warehouses_tenant_code ON warehouses(tenant_id, code);
CREATE INDEX ix_racks_warehouse_code ON racks(warehouse_id, code);
CREATE INDEX ix_shelves_rack_code ON shelves(rack_id, code);
CREATE INDEX ix_categories_tenant_name ON categories(tenant_id, name);
CREATE INDEX ix_products_tenant_sku ON products(tenant_id, sku);
CREATE INDEX ix_products_barcode ON products(barcode);
CREATE INDEX ix_batches_product_code ON batches(product_id, batch_code);
CREATE INDEX ix_customers_tenant_code ON customers(tenant_id, code);
CREATE INDEX ix_customer_prices_customer_product ON customer_prices(customer_id, product_id);
CREATE INDEX ix_price_tiers_tenant_name ON price_tiers(tenant_id, name);
CREATE INDEX ix_inventory_unique_location ON inventory_items(tenant_id, product_id, warehouse_id, rack_id, shelf_id, batch_id);
CREATE INDEX ix_inventory_tenant_product ON inventory_items(tenant_id, product_id);
CREATE INDEX ix_inventory_tenant_warehouse ON inventory_items(tenant_id, warehouse_id);
CREATE INDEX ix_stock_movements_tenant_created ON stock_movements(tenant_id, created_at);
CREATE INDEX ix_stock_movements_product ON stock_movements(product_id);

-- ============================================
-- Updated at triggers
-- ============================================
CREATE OR REPLACE FUNCTION update_updated_at_column()
RETURNS TRIGGER AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER update_tenants_updated_at BEFORE UPDATE ON tenants FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_profiles_updated_at BEFORE UPDATE ON profiles FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_warehouses_updated_at BEFORE UPDATE ON warehouses FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_racks_updated_at BEFORE UPDATE ON racks FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_shelves_updated_at BEFORE UPDATE ON shelves FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_categories_updated_at BEFORE UPDATE ON categories FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_products_updated_at BEFORE UPDATE ON products FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_batches_updated_at BEFORE UPDATE ON batches FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_customers_updated_at BEFORE UPDATE ON customers FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_customer_prices_updated_at BEFORE UPDATE ON customer_prices FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_price_tiers_updated_at BEFORE UPDATE ON price_tiers FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_inventory_items_updated_at BEFORE UPDATE ON inventory_items FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();