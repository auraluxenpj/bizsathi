-- 0181: isolated, business-scoped Vehicle Management foundation.
-- Reuses existing expenses.* permissions and the immutable audit trigger; does not post
-- accounting entries. Financial posting is deliberately deferred to a dedicated integration.
CREATE TABLE public.vehicle_records (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  branch_id uuid NOT NULL,
  registration_number text NOT NULL CHECK (length(btrim(registration_number)) BETWEEN 2 AND 30),
  make_model text NOT NULL CHECK (length(btrim(make_model)) BETWEEN 1 AND 120),
  vehicle_type text NOT NULL DEFAULT 'car' CHECK (vehicle_type IN ('car','motorcycle','scooter','van','pickup','truck','other')),
  energy_type text NOT NULL DEFAULT 'petrol' CHECK (energy_type IN ('petrol','diesel','electric','hybrid','cng','other')),
  purchase_date date,
  opening_odometer numeric(12,1) NOT NULL DEFAULT 0 CHECK (opening_odometer >= 0),
  current_odometer numeric(12,1) NOT NULL DEFAULT 0 CHECK (current_odometer >= opening_odometer),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','maintenance','inactive','sold')),
  notes text,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id,id),
  UNIQUE (business_id,registration_number),
  FOREIGN KEY (business_id,branch_id) REFERENCES public.branches(business_id,id) ON DELETE RESTRICT
);
CREATE INDEX vehicle_records_business_status_idx ON public.vehicle_records(business_id,status,registration_number);

CREATE TABLE public.vehicle_drivers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  full_name text NOT NULL CHECK (length(btrim(full_name)) BETWEEN 1 AND 120),
  phone text,
  licence_number text,
  licence_expiry date,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','inactive')),
  notes text,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id,id)
);
CREATE INDEX vehicle_drivers_business_idx ON public.vehicle_drivers(business_id,status,full_name);

CREATE TABLE public.vehicle_activity_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  vehicle_id uuid NOT NULL,
  driver_id uuid,
  activity_type text NOT NULL CHECK (activity_type IN ('trip','fuel','charging','service','repair','other')),
  activity_date date NOT NULL DEFAULT current_date,
  odometer numeric(12,1) CHECK (odometer >= 0),
  quantity numeric(12,3) CHECK (quantity >= 0),
  unit_rate numeric(12,2) CHECK (unit_rate >= 0),
  amount numeric(14,2) NOT NULL DEFAULT 0 CHECK (amount >= 0),
  location text,
  description text,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (business_id,vehicle_id) REFERENCES public.vehicle_records(business_id,id) ON DELETE RESTRICT,
  FOREIGN KEY (business_id,driver_id) REFERENCES public.vehicle_drivers(business_id,id) ON DELETE RESTRICT
);
CREATE INDEX vehicle_activity_date_idx ON public.vehicle_activity_logs(business_id,vehicle_id,activity_date DESC);

CREATE TABLE public.vehicle_loans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  vehicle_id uuid NOT NULL,
  lender text NOT NULL CHECK (length(btrim(lender)) BETWEEN 1 AND 120),
  loan_reference text,
  principal numeric(14,2) NOT NULL CHECK (principal > 0),
  annual_interest_rate numeric(7,4) NOT NULL DEFAULT 0 CHECK (annual_interest_rate BETWEEN 0 AND 100),
  start_date date NOT NULL,
  emi_amount numeric(14,2) NOT NULL CHECK (emi_amount > 0),
  next_due_date date,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','closed','on_hold')),
  notes text,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (business_id,id),
  FOREIGN KEY (business_id,vehicle_id) REFERENCES public.vehicle_records(business_id,id) ON DELETE RESTRICT
);
CREATE INDEX vehicle_loans_business_status_idx ON public.vehicle_loans(business_id,status,next_due_date);

CREATE TABLE public.vehicle_loan_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  business_id uuid NOT NULL REFERENCES public.businesses(id) ON DELETE RESTRICT,
  loan_id uuid NOT NULL,
  payment_date date NOT NULL,
  amount numeric(14,2) NOT NULL CHECK (amount > 0),
  principal_component numeric(14,2) CHECK (principal_component >= 0),
  interest_component numeric(14,2) CHECK (interest_component >= 0),
  reference text,
  notes text,
  created_by uuid NOT NULL REFERENCES public.profiles(id) ON DELETE RESTRICT,
  created_at timestamptz NOT NULL DEFAULT now(),
  FOREIGN KEY (business_id,loan_id) REFERENCES public.vehicle_loans(business_id,id) ON DELETE RESTRICT,
  CHECK (principal_component IS NULL OR interest_component IS NULL OR principal_component + interest_component = amount)
);
CREATE INDEX vehicle_loan_payments_date_idx ON public.vehicle_loan_payments(business_id,loan_id,payment_date DESC);

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['vehicle_records','vehicle_drivers','vehicle_activity_logs','vehicle_loans','vehicle_loan_payments'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon',t);
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON public.%I TO authenticated',t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING (public.has_permission(business_id,''expenses.view''))',t||'_read',t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (public.has_permission(business_id,''expenses.create''))',t||'_insert',t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (public.has_permission(business_id,''expenses.edit'')) WITH CHECK (public.has_permission(business_id,''expenses.edit''))',t||'_update',t);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (public.has_permission(business_id,''expenses.delete''))',t||'_delete',t);
    EXECUTE format('CREATE TRIGGER %I AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.audit_row()',t||'_audit',t);
  END LOOP;
END $$;

COMMENT ON TABLE public.vehicle_records IS 'Vehicle Management master records, isolated from rental properties.';
COMMENT ON TABLE public.vehicle_activity_logs IS 'Vehicle trips, fuel, EV charging, service and repair logs. Amounts are operational records and are not automatically posted to accounting.';
COMMENT ON TABLE public.vehicle_loans IS 'Vehicle finance agreements. Loan payments are tracked separately and are not automatically posted to accounting.';
