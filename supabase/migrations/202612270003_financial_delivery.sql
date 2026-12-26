-- Migration 0003: Financial and delivery tables

-- ============================================
-- payments
-- ============================================
CREATE TABLE payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  order_id UUID REFERENCES orders(id) ON DELETE SET NULL,
  customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE RESTRICT,
  amount NUMERIC(14, 2) NOT NULL,
  mode TEXT NOT NULL CHECK (mode IN ('cash', 'upi', 'bank_transfer', 'credit')),
  reference TEXT,
  collected_by UUID REFERENCES profiles(id),
  note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT payments_positive_amount CHECK (amount > 0 AND amount <= 999999999999.99),
  CONSTRAINT payments_funding_mode CHECK (
    (mode <> 'credit' OR order_id IS NULL)
  )
);

-- ============================================
-- deliveries
-- ============================================
CREATE TABLE deliveries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  order_id UUID NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
  partner_id UUID REFERENCES profiles(id) ON DELETE SET NULL,
  scheduled_date DATE,
  priority INTEGER NOT NULL DEFAULT 5,
  otp_code TEXT,
  otp_verified BOOLEAN NOT NULL DEFAULT FALSE,
  signature_url TEXT,
  proof_photo_url TEXT,
  cash_collected NUMERIC(14, 2) NOT NULL DEFAULT 0,
  upi_collected NUMERIC(14, 2) NOT NULL DEFAULT 0,
  started_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT deliveries_collections CHECK (
    cash_collected >= 0 AND cash_collected <= 999999999999.99
    AND upi_collected >= 0 AND upi_collected <= 999999999999.99
  )
);

-- ============================================
-- proof_upload_operations
-- ============================================
CREATE TABLE proof_upload_operations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  delivery_id UUID NOT NULL REFERENCES deliveries(id) ON DELETE RESTRICT,
  uploaded_by UUID NOT NULL REFERENCES profiles(id),
  kind TEXT NOT NULL CHECK (kind IN ('signature', 'photo')),
  object_key TEXT NOT NULL,
  mime_type TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  sha256 TEXT NOT NULL,
  storage_backend TEXT NOT NULL,
  storage_origin TEXT,
  storage_bucket TEXT,
  state TEXT NOT NULL DEFAULT 'reserved' CHECK (state IN ('reserved', 'committed')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT uploads_bounded_size CHECK (size_bytes > 0 AND size_bytes <= 5242880),
  CONSTRAINT uploads_object_key_unique UNIQUE (object_key)
);

-- ============================================
-- delivery_proofs
-- ============================================
CREATE TABLE delivery_proofs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  delivery_id UUID NOT NULL REFERENCES deliveries(id) ON DELETE RESTRICT,
  uploaded_by UUID NOT NULL REFERENCES profiles(id),
  kind TEXT NOT NULL CHECK (kind IN ('signature', 'photo')),
  object_key TEXT NOT NULL,
  mime_type TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  sha256 TEXT NOT NULL,
  storage_backend TEXT NOT NULL DEFAULT 'local' CHECK (storage_backend IN ('local', 'supabase')),
  storage_origin TEXT,
  storage_bucket TEXT,
  provider_object_id UUID,
  provider_version UUID,
  upload_operation_id UUID UNIQUE REFERENCES proof_upload_operations(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT proofs_positive_size CHECK (size_bytes > 0)
);

-- ============================================
-- ledger_entries
-- ============================================
CREATE TABLE ledger_entries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  customer_id UUID NOT NULL REFERENCES customers(id) ON DELETE CASCADE,
  debit NUMERIC(14, 2) NOT NULL DEFAULT 0,
  credit NUMERIC(14, 2) NOT NULL DEFAULT 0,
  balance_after NUMERIC(14, 2) NOT NULL,
  reference_type TEXT,
  reference_id UUID,
  note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT ledger_financial_amounts CHECK (
    debit >= 0 AND debit <= 999999999999.99
    AND credit >= 0 AND credit <= 999999999999.99
    AND (debit = 0 OR credit = 0)
    AND balance_after >= -999999999999.99 AND balance_after <= 999999999999.99
  )
);

-- ============================================
-- Enable RLS
-- ============================================
ALTER TABLE payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE deliveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE delivery_proofs ENABLE ROW LEVEL SECURITY;
ALTER TABLE proof_upload_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE ledger_entries ENABLE ROW LEVEL SECURITY;

-- ============================================
-- RLS Policies: payments
-- ============================================
CREATE POLICY "payments_select_own_tenant" ON payments
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "payments_insert_owner_accountant" ON payments
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

-- ============================================
-- RLS Policies: deliveries
-- ============================================
CREATE POLICY "deliveries_select_own_tenant" ON deliveries
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant', 'delivery_partner')
);

CREATE POLICY "deliveries_insert_owner_manager" ON deliveries
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager')
);

CREATE POLICY "deliveries_update_partner_manager" ON deliveries
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND (
    current_user_role() IN ('super_admin', 'warehouse_manager')
    OR (current_user_role() = 'delivery_partner' AND partner_id = auth.uid())
  )
);

-- ============================================
-- RLS Policies: delivery_proofs
-- ============================================
CREATE POLICY "delivery_proofs_select_own_tenant" ON delivery_proofs
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant', 'delivery_partner')
);

CREATE POLICY "delivery_proofs_insert_upload" ON delivery_proofs
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND uploaded_by = auth.uid()
);

-- ============================================
-- RLS Policies: proof_upload_operations
-- ============================================
CREATE POLICY "proof_upload_operations_select_own_tenant" ON proof_upload_operations
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant', 'delivery_partner')
);

CREATE POLICY "proof_upload_operations_insert_upload" ON proof_upload_operations
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
  AND uploaded_by = auth.uid()
);

-- ============================================
-- RLS Policies: ledger_entries
-- ============================================
CREATE POLICY "ledger_entries_select_own_tenant" ON ledger_entries
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'warehouse_manager', 'accountant')
);

CREATE POLICY "ledger_entries_insert_service" ON ledger_entries
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
);

-- ============================================
-- Indexes
-- ============================================
CREATE INDEX ix_payments_order ON payments(order_id);
CREATE INDEX ix_payments_customer ON payments(customer_id);
CREATE UNIQUE INDEX ix_deliveries_order ON deliveries(order_id);
CREATE INDEX ix_deliveries_partner_date ON deliveries(partner_id, scheduled_date);
CREATE INDEX ix_proofs_tenant_delivery ON delivery_proofs(tenant_id, delivery_id);
CREATE INDEX ix_proof_uploads_tenant_delivery ON proof_upload_operations(tenant_id, delivery_id);
CREATE INDEX ix_proof_uploads_state_created ON proof_upload_operations(state, created_at);
CREATE INDEX ix_ledger_customer_created ON ledger_entries(customer_id, created_at);

-- ============================================
-- Updated at triggers
-- ============================================
CREATE TRIGGER update_payments_updated_at BEFORE UPDATE ON payments FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_deliveries_updated_at BEFORE UPDATE ON deliveries FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_delivery_proofs_updated_at BEFORE UPDATE ON delivery_proofs FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_proof_upload_operations_updated_at BEFORE UPDATE ON proof_upload_operations FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();
CREATE TRIGGER update_ledger_entries_updated_at BEFORE UPDATE ON ledger_entries FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();