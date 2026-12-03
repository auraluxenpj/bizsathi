-- 0171: align business-settings UPDATE RLS with the existing settings permission trigger.
DROP POLICY IF EXISTS settings_update ON public.business_settings;
CREATE POLICY settings_update ON public.business_settings FOR UPDATE TO authenticated
  USING (public.has_permission(business_id,'settings.edit'))
  WITH CHECK (public.has_permission(business_id,'settings.edit'));
