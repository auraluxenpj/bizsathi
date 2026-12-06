import { beforeEach, describe, expect, it, vi } from 'vitest';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { fireEvent, render, screen } from '@testing-library/react';
import { HrmWorkspace } from '@/components/hrm-workspace';

const mocks = vi.hoisted(() => {
  const state: { workspace: Record<string, any> } = { workspace: {} };
  return {
    state,
    getHrmWorkspace: vi.fn(async () => state.workspace),
    getHrmReports: vi.fn(async () => ({ branches: [], employees: [], attendance: [], leaveRequests: [], leaveTypes: [], payrollRuns: [], payrollItems: [] })),
  };
});

vi.mock('@tanstack/react-start', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@tanstack/react-start')>()),
  useServerFn: (fn: unknown) => fn,
}));
vi.mock('@/lib/inventory-queries', () => ({
  businessQuery: { queryKey: ['businesses'], queryFn: async () => [{ id: '55555555-5555-4555-8555-555555555555', name: 'Auraluxe' }] },
}));
vi.mock('@/lib/hrm.functions', () => ({
  getHrmWorkspace: mocks.getHrmWorkspace,
  getHrmReports: mocks.getHrmReports,
  createHrmEmployee: vi.fn(), updateHrmEmployee: vi.fn(), saveHrmAttendance: vi.fn(),
  saveHrmAttendancePolicy: vi.fn(), clockHrmAttendance: vi.fn(), createHrmLeaveType: vi.fn(),
  createHrmLeaveRequest: vi.fn(), reviewHrmLeaveRequest: vi.fn(), saveHrmLeaveBalanceEntry: vi.fn(),
  createHrmShift: vi.fn(), assignHrmShift: vi.fn(), saveHrmSalaryStructure: vi.fn(),
  generateHrmPayroll: vi.fn(), approveHrmPayroll: vi.fn(), markHrmPayrollPaid: vi.fn(),
}));
vi.mock('@/components/hrm-draft-employee-profiles', () => ({ HrmDraftEmployeeProfiles: () => null }));
vi.mock('@/components/hrm-employee-directory', () => ({ HrmEmployeeDirectory: () => null }));
vi.mock('@/lib/format', () => ({ formatNPR: (value: number | string) => `NPR ${Number(value).toFixed(2)}` }));

const employee = {
  user_id: '66666666-6666-4666-8666-666666666666',
  employee_number: 'EMP-001',
  employment_status: 'active',
  designation: 'Sales Associate',
  branch_id: '33333333-3333-4333-8333-333333333333',
  employee: { fullName: 'Asha Sharma' },
};
const payslip = {
  id: 'pay-item-1', period_label: 'November 2026', employee_name: 'Asha Sharma',
  basic_salary: 30000, allowances: 10000, gross_pay: 40000, total_deductions: 4000,
  unpaid_leave_days: 0, net_pay: 36000, period_start: '2026-11-01', period_end: '2026-11-30',
  tax_deduction: 1000, provident_fund: 2000, insurance_deduction: 500, other_deduction: 500,
  unpaid_leave_deduction: 0,
};
const baseWorkspace = {
  userId: employee.user_id, isAdmin: true, canPayroll: true,
  branches: [{ id: employee.branch_id, name: 'Main branch', is_active: true }],
  members: [], employees: [employee], attendance: [], leaveTypes: [], leaveRequests: [],
  shifts: [], assignments: [], salaries: [], payrollRuns: [], payrollItems: [payslip],
  attendancePolicy: { workday_minutes: 480, unpaid_break_minutes: 60, grace_minutes: 10, overtime_after_minutes: 0, overtime_multiplier: 1.5 },
};

function mount() {
  return render(<QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}><HrmWorkspace /></QueryClientProvider>);
}

describe('Mobile HR payroll cards', () => {
  beforeEach(() => {
    mocks.getHrmWorkspace.mockClear();
    mocks.state.workspace = { ...baseWorkspace, payrollItems: [payslip] };
  });

  it('shows payroll-authorized payslip cards and retains the desktop table', async () => {
    mount();
    fireEvent.mouseDown(await screen.findByRole('tab', { name: 'Payroll' }), { button: 0 });
    expect(await screen.findByTestId('hrm-payroll-mobile-cards')).toBeInTheDocument();
    expect(screen.getAllByText('Asha Sharma').length).toBeGreaterThan(0);
    expect(screen.getAllByText('November 2026').length).toBeGreaterThan(0);
    expect(screen.getAllByText('Net pay').length).toBeGreaterThan(0);
    expect(document.querySelector('.hidden.overflow-x-auto.md\\:block')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Print payslip' })).toBeInTheDocument();
  });

  it('shows only the signed-in employee payslip cards without payroll management controls', async () => {
    mocks.state.workspace = { ...baseWorkspace, isAdmin: false, canPayroll: false, payrollRuns: [], payrollItems: [payslip] };
    mount();
    fireEvent.mouseDown(await screen.findByRole('tab', { name: 'Payroll' }), { button: 0 });
    expect(await screen.findByTestId('hrm-my-payslips-mobile-cards')).toBeInTheDocument();
    expect(screen.getByText('My approved payslips')).toBeInTheDocument();
    expect(screen.queryByTestId('hrm-payroll-mobile-cards')).not.toBeInTheDocument();
    expect(screen.queryByText('Salary structure')).not.toBeInTheDocument();
    expect(screen.getByRole('button', { name: 'Print payslip' })).toBeInTheDocument();
  });
});
