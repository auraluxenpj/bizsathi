import { fireEvent, render, screen } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { HrmEmployeeDirectory } from '@/components/hrm-employee-directory';

const employees = [
  {
    user_id: 'employee-1',
    employee_number: 'EMP-001',
    designation: 'Store Manager',
    department: 'Store Operations',
    branch_id: 'branch-1',
    joining_date: '2026-01-15',
    exit_date: null,
    employment_status: 'active',
    employee: { fullName: 'Asha Sharma' },
  },
  {
    user_id: 'employee-2',
    employee_number: 'EMP-002',
    designation: 'Cashier',
    department: 'Finance & Accounts',
    branch_id: 'branch-1',
    joining_date: '2025-04-10',
    exit_date: '2026-11-30',
    employment_status: 'terminated',
    employee: { fullName: 'Rita Karki' },
  },
];
const branches = [{ id: 'branch-1', name: 'Main Branch' }];

describe('HR employee directory responsive presentation', () => {
  it('renders mobile employee cards and retains the desktop table with existing details', () => {
    render(<HrmEmployeeDirectory employees={employees} branches={branches} isAdmin />);
    expect(screen.getByTestId('hrm-employee-directory-mobile')).toBeInTheDocument();
    expect(screen.getByTestId('hrm-employee-directory-desktop').querySelector('table')).toBeInTheDocument();
    for (const value of ['Asha Sharma', 'EMP-001', 'Store Manager', 'Store Operations', 'Main Branch', '2026-01-15', 'Rita Karki', 'Exited', '2026-11-30']) {
      expect(screen.getAllByText(value).length).toBeGreaterThan(0);
    }
  });

  it('keeps administrator actions and their original intent', () => {
    const setEditingEmployee = vi.fn();
    const setExitMode = vi.fn();
    render(<HrmEmployeeDirectory employees={employees} branches={branches} isAdmin editingEmployee={null} setEditingEmployee={setEditingEmployee} setExitMode={setExitMode} />);
    fireEvent.click(screen.getAllByRole('button', { name: 'Edit' })[0]);
    expect(setExitMode).toHaveBeenCalledWith(false);
    expect(setEditingEmployee).toHaveBeenCalledWith('employee-1');
    fireEvent.click(screen.getAllByRole('button', { name: 'Record exit' })[0]);
    expect(setExitMode).toHaveBeenCalledWith(true);
    expect(setEditingEmployee).toHaveBeenCalledWith('employee-1');
    expect(screen.getAllByRole('button', { name: 'Record exit' })).toHaveLength(1);
  });

  it('does not expose edit or exit controls to non-administrators', () => {
    render(<HrmEmployeeDirectory employees={employees} branches={branches} isAdmin={false} editingEmployee={null} setEditingEmployee={vi.fn()} setExitMode={vi.fn()} />);
    expect(screen.queryByRole('button', { name: 'Edit' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: 'Record exit' })).not.toBeInTheDocument();
  });

  it('preserves the empty state', () => {
    render(<HrmEmployeeDirectory employees={[]} branches={branches} isAdmin={false} editingEmployee={null} setEditingEmployee={vi.fn()} setExitMode={vi.fn()} />);
    expect(screen.getByText('No employee records are available for this account.')).toBeInTheDocument();
  });
});
