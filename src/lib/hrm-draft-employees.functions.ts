/* eslint-disable @typescript-eslint/no-explicit-any */
import { createServerFn } from '@tanstack/react-start';
import { z } from 'zod';
import { requireSupabaseAuth } from '@/integrations/supabase/auth-middleware';
import type { SupabaseClient } from '@supabase/supabase-js';

const db = (client: unknown) => client as SupabaseClient<any, 'public', any>;
const uuid = z.string().uuid();
const tenant = z.object({ businessId: uuid });
const jobTitle = z.enum(['manager','branch_manager','accountant','department_manager','sales_person','stock_manager','entry_person']);
const authorityRole = z.enum(['admin','accountant','branch_manager','staff','viewer']);
const draftInput = tenant.extend({
  employeeNumber: z.string().trim().toUpperCase().regex(/^[A-Z0-9_-]{3,24}$/),
  fullName: z.string().trim().min(2).max(120),
  branchId: uuid,
  jobTitle,
  authorityRoleCode: authorityRole.default('staff'),
  employmentType: z.enum(['full_time','part_time','contract','temporary','intern']).default('full_time'),
  department: z.string().trim().max(100).optional(),
  designation: z.string().trim().max(100).optional(),
  joiningDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/).nullable().optional(),
  email: z.string().trim().email().max(254).optional().or(z.literal('')),
  phone: z.string().trim().max(30).optional(),
  responsibilities: z.array(z.string().trim().min(2).max(100)).max(40).optional(),
});
const inviteInput = tenant.extend({ draftId: uuid });

async function requireHrManager(client: SupabaseClient<any, 'public', any>, businessId: string) {
  const { data, error } = await client.rpc('hr_is_manager', { _business_id: businessId });
  if (error || !data) throw new Error('Only an HR administrator can manage employee onboarding.');
}

const hex = (bytes: Uint8Array) => Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
async function newToken() {
  const token = hex(crypto.getRandomValues(new Uint8Array(32)));
  const hash = hex(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token))));
  return { token, hash };
}

export const getHrmDraftEmployees = createServerFn({ method: 'GET' })
  .middleware([requireSupabaseAuth]).inputValidator(tenant)
  .handler(async ({ data, context }) => {
    const client = db(context.supabase);
    await requireHrManager(client, data.businessId);
    const { data: rows, error } = await client.from('hr_employee_drafts').select('*')
      .eq('business_id', data.businessId).order('created_at', { ascending: false });
    if (error) throw new Error(error.message || 'Employee onboarding records could not be loaded.');
    return rows ?? [];
  });

export const createHrmDraftEmployee = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth]).inputValidator(draftInput)
  .handler(async ({ data, context }) => {
    const client = db(context.supabase);
    await requireHrManager(client, data.businessId);
    const { data: row, error } = await client.from('hr_employee_drafts').insert({
      business_id: data.businessId, branch_id: data.branchId,
      employee_number: data.employeeNumber, full_name: data.fullName,
      job_title: data.jobTitle, authority_role_code: data.authorityRoleCode, employment_type: data.employmentType,
      department: data.department || null, designation: data.designation || null,
      joining_date: data.joiningDate, email: data.email, phone: data.phone,
      responsibilities: data.responsibilities ?? [], created_by: context.userId,
    }).select('id').single();
    if (error || !row) {
      if (error?.code === '23505' && String(error?.constraint || '').includes('active_email')) throw new Error('Another active HR profile already uses this employee email. Check the existing employee record.');
      if (error?.code === '23505') throw new Error('This employee number or identity is already used in this business. Check the existing HR profile.');
      if (error?.code === '23503') throw new Error('The selected branch is not part of this business. Choose a valid branch or Unassigned.');
      if (error?.code === '42501' || error?.code === 'PGRST301') throw new Error('Your account does not have HR administrator permission for this business.');
      throw new Error(error?.message || 'Employee draft could not be saved. Check the employee number and branch.');
    }
    return { id: row.id as string };
  });

export const createHrmDraftEmployeeInvitation = createServerFn({ method: 'POST' })
  .middleware([requireSupabaseAuth]).inputValidator(inviteInput)
  .handler(async ({ data, context }) => {
    const client = db(context.supabase);
    await requireHrManager(client, data.businessId);
    const { token, hash } = await newToken();
    const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString();
    const { data: invitationId, error } = await client.rpc('create_hr_employee_invitation', {
      _draft_id: data.draftId,
      _token_hash: hash,
      _expires_at: expiresAt,
      _label: 'HR employee onboarding',
    });
    if (error || !invitationId) {
      if (error?.code === '42501') throw new Error('Your HR or invitation authority could not be verified.');
      throw new Error(error?.message || 'Employee invitation could not be created. Confirm that the employee has a branch, joining date, email, mobile number and position.');
    }
    return { invitationId: invitationId as string, token, path: `/join#token=${token}` };
  });
