-- 0177: keep private employee HR records out of the default accountant preset.
-- Accountants retain the restricted payroll employee projection via hr_list_payroll_employees.
INSERT INTO public.job_title_denials(job_title,permission)
VALUES ('accountant','hr.employees.view')
ON CONFLICT DO NOTHING;

-- Existing compatibility accountant roles were already seeded; remove the
-- private employee-directory grant so the global default applies immediately.
DELETE FROM public.business_access_role_permissions rp
USING public.business_access_roles r
WHERE rp.business_id=r.business_id AND rp.role_id=r.id
  AND r.code='legacy_accountant'
  AND rp.permission='hr.employees.view';

-- Respect an explicit business-specific accountant template. Where no template
-- exists, or where the template itself denies the permission, remove the grant.
DELETE FROM public.business_access_role_permissions rp
USING public.business_access_roles r
WHERE rp.business_id=r.business_id AND rp.role_id=r.id
  AND r.code='position_accountant'
  AND rp.permission='hr.employees.view'
  AND (
    NOT EXISTS (
      SELECT 1 FROM public.business_role_templates t
      WHERE t.business_id=r.business_id AND t.job_title='accountant'
    )
    OR EXISTS (
      SELECT 1 FROM public.business_role_templates t
      WHERE t.business_id=r.business_id AND t.job_title='accountant'
        AND 'hr.employees.view'=ANY(t.denied_permissions)
    )
  );
