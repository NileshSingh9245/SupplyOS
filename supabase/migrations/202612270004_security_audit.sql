-- Migration 0004: Security and audit tables

-- ============================================
-- audit_logs
-- ============================================
CREATE TABLE audit_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID REFERENCES tenants(id) ON DELETE CASCADE,
  actor_id UUID REFERENCES profiles(id),
  actor_email TEXT,
  action TEXT NOT NULL,
  resource_type TEXT,
  resource_id TEXT,
  ip_address TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================
-- password_reset_tokens
-- ============================================
CREATE TABLE password_reset_tokens (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES profiles(id) ON DELETE CASCADE,
  token TEXT NOT NULL UNIQUE,
  expires_at TIMESTAMPTZ NOT NULL,
  used_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================
-- login_attempts
-- ============================================
CREATE TABLE login_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  identifier TEXT NOT NULL,
  email TEXT NOT NULL,
  ip_address TEXT,
  success BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================
-- ai_alerts
-- ============================================
CREATE TABLE ai_alerts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  category TEXT NOT NULL DEFAULT 'operations',
  severity TEXT NOT NULL DEFAULT 'info',
  title TEXT NOT NULL,
  message TEXT NOT NULL,
  action_hint TEXT,
  resource_type TEXT,
  resource_id TEXT,
  meta JSONB NOT NULL DEFAULT '{}'::jsonb,
  is_dismissed BOOLEAN NOT NULL DEFAULT FALSE,
  dismissed_at TIMESTAMPTZ,
  dismissed_by UUID REFERENCES profiles(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- ============================================
-- idempotency_records
-- ============================================
CREATE TABLE idempotency_records (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id UUID NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
  actor_id UUID NOT NULL REFERENCES profiles(id) ON DELETE RESTRICT,
  operation TEXT NOT NULL,
  key UUID NOT NULL,
  fingerprint TEXT NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL,
  response_body JSONB,
  response_status INTEGER,
  resource_type TEXT,
  resource_id UUID,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT idempotency_response_state CHECK (
    (response_body IS NULL AND response_status IS NULL AND resource_id IS NULL AND resource_type IS NULL)
    OR (response_body IS NOT NULL AND response_status BETWEEN 200 AND 299 AND resource_id IS NOT NULL AND resource_type IS NOT NULL)
  )
);

-- ============================================
-- Enable RLS
-- ============================================
ALTER TABLE audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE password_reset_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE login_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE ai_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE idempotency_records ENABLE ROW LEVEL SECURITY;

-- ============================================
-- RLS Policies: audit_logs (owner, accountant read; system insert)
-- ============================================
CREATE POLICY "audit_logs_select_own_tenant" ON audit_logs
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

CREATE POLICY "audit_logs_insert_service" ON audit_logs
FOR INSERT WITH CHECK (true);

-- ============================================
-- RLS Policies: password_reset_tokens (owner read own; system insert)
-- ============================================
CREATE POLICY "password_reset_tokens_select_own" ON password_reset_tokens
FOR SELECT USING (
  user_id = auth.uid()
);

CREATE POLICY "password_reset_tokens_insert_service" ON password_reset_tokens
FOR INSERT WITH CHECK (true);

CREATE POLICY "password_reset_tokens_update_own" ON password_reset_tokens
FOR UPDATE USING (user_id = auth.uid());

-- ============================================
-- RLS Policies: login_attempts (owner read own; system insert)
-- ============================================
CREATE POLICY "login_attempts_select_own" ON login_attempts
FOR SELECT USING (email = (SELECT email FROM profiles WHERE id = auth.uid()));

CREATE POLICY "login_attempts_insert_service" ON login_attempts
FOR INSERT WITH CHECK (true);

-- ============================================
-- RLS Policies: ai_alerts (owner read own tenant; system insert/update)
-- ============================================
CREATE POLICY "ai_alerts_select_own_tenant" ON ai_alerts
FOR SELECT USING (
  tenant_id = current_user_tenant_id()
);

CREATE POLICY "ai_alerts_insert_service" ON ai_alerts
FOR INSERT WITH CHECK (
  tenant_id = current_user_tenant_id()
);

CREATE POLICY "ai_alerts_update_owner_accountant" ON ai_alerts
FOR UPDATE USING (
  tenant_id = current_user_tenant_id()
  AND current_user_role() IN ('super_admin', 'accountant')
);

-- ============================================
-- RLS Policies: idempotency_records (actor read own; system insert)
-- ============================================
CREATE POLICY "idempotency_records_select_own" ON idempotency_records
FOR SELECT USING (actor_id = auth.uid());

CREATE POLICY "idempotency_records_insert_service" ON idempotency_records
FOR INSERT WITH CHECK (true);

-- ============================================
-- Indexes
-- ============================================
CREATE INDEX ix_audit_tenant_created ON audit_logs(tenant_id, created_at);
CREATE INDEX ix_audit_actor ON audit_logs(actor_id);
CREATE INDEX ix_password_reset_tokens_user ON password_reset_tokens(user_id);
CREATE INDEX ix_login_attempts_identifier ON login_attempts(identifier);
CREATE INDEX ix_alerts_tenant_created ON ai_alerts(tenant_id, created_at);
CREATE INDEX ix_alerts_tenant_dismissed ON ai_alerts(tenant_id, is_dismissed);
CREATE INDEX ix_idempotency_scope ON idempotency_records(tenant_id, actor_id, operation, key);
CREATE INDEX ix_idempotency_tenant ON idempotency_records(tenant_id);
CREATE INDEX ix_idempotency_actor ON idempotency_records(actor_id);
CREATE INDEX ix_idempotency_expires ON idempotency_records(expires_at);

-- ============================================
-- Updated at triggers
-- ============================================
CREATE TRIGGER update_ai_alerts_updated_at BEFORE UPDATE ON ai_alerts FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();