import type { Dispatch, ReactNode, SetStateAction } from 'react';
import { Button } from '@/components/ui/button';

type Employee = {
  user_id: string;
  employee_number: string;
  designation?: string | null;
  department?: string | null;
  branch_id?: string | null;
  joining_date: string;
  exit_date?: string | null;
  employment_status: string;
  employee?: { fullName?: string | null } | null;
};

type Branch = { id: string; name: string };

type Props = {
  employees: Employee[];
  branches: Branch[];
  isAdmin: boolean;
  editingEmployee: string | null;
  setEditingEmployee: (userId: string | null) => void;
  setExitMode: Dispatch<SetStateAction<boolean>>;
};

function Empty({ children }: { children: ReactNode }) {
  return <p className="rounded-lg border border-dashed p-6 text-center text-sm text-muted-foreground">{children}</p>;
}

export function HrmEmployeeDirectory({ employees, branches, isAdmin, editingEmployee, setEditingEmployee, setExitMode }: Props) {
  const branchName = (employee: Employee) => branches.find(branch => branch.id === employee.branch_id)?.name || '—';
  const statusLabel = (employee: Employee) => employee.employment_status === 'terminated'
    ? 'Exited'
    : employee.employment_status.replace(/_/g, ' ');

  return (
    <section className="rounded-xl border" aria-labelledby="hrm-employee-directory-title">
      <div className="border-b p-4">
        <h2 id="hrm-employee-directory-title" className="font-semibold">Employee directory</h2>
        <p className="text-xs text-muted-foreground">Personal HR records are visible to HR administrators and to the employee concerned.</p>
      </div>
      {employees.length ? (
        <>
          <div data-testid="hrm-employee-directory-mobile" className="grid gap-3 p-3 md:hidden">
            {employees.map(employee => (
              <article key={employee.user_id} className="min-w-0 rounded-xl border bg-card p-4">
                <div className="flex items-start justify-between gap-3">
                  <div className="min-w-0">
                    <h3 className="break-words font-semibold">{employee.employee?.fullName ?? 'Employee'}</h3>
                    <p className="mt-1 font-mono text-xs text-muted-foreground">{employee.employee_number}</p>
                  </div>
                  <span className="shrink-0 rounded-full border px-2.5 py-1 text-xs capitalize">{statusLabel(employee)}</span>
                </div>
                <dl className="mt-4 grid grid-cols-2 gap-x-3 gap-y-3 text-sm">
                  <div className="min-w-0"><dt className="text-xs text-muted-foreground">Designation</dt><dd className="mt-1 break-words font-medium">{employee.designation || '—'}</dd></div>
                  <div className="min-w-0"><dt className="text-xs text-muted-foreground">Department</dt><dd className="mt-1 break-words font-medium">{employee.department || '—'}</dd></div>
                  <div className="min-w-0"><dt className="text-xs text-muted-foreground">Branch</dt><dd className="mt-1 break-words font-medium">{branchName(employee)}</dd></div>
                  <div className="min-w-0"><dt className="text-xs text-muted-foreground">Joining date</dt><dd className="mt-1 font-medium">{employee.joining_date || '—'}</dd></div>
                  <div className="min-w-0 col-span-2"><dt className="text-xs text-muted-foreground">Exit date</dt><dd className="mt-1 font-medium">{employee.exit_date || '—'}</dd></div>
                </dl>
                {isAdmin && <div className="mt-4 flex flex-wrap gap-2 border-t pt-3">
                  <Button className="min-h-11 flex-1" size="sm" variant="outline" onClick={() => { setExitMode(false); setEditingEmployee(editingEmployee === employee.user_id ? null : employee.user_id); }}>Edit</Button>
                  {employee.employment_status !== 'terminated' && <Button className="min-h-11 flex-1" size="sm" variant="outline" onClick={() => { setExitMode(true); setEditingEmployee(employee.user_id); }}>Record exit</Button>}
                </div>}
              </article>
            ))}
          </div>
          <div data-testid="hrm-employee-directory-desktop" className="hidden overflow-x-auto md:block">
            <table className="w-full min-w-[720px] text-left text-sm">
              <thead className="bg-muted/50 text-xs text-muted-foreground"><tr>{['Employee','Employee ID','Designation','Department','Branch','Joining date','Exit date','Status',''].map(label => <th key={label} className="px-4 py-3 font-medium">{label}</th>)}</tr></thead>
              <tbody className="divide-y">{employees.map(employee => <tr key={employee.user_id}>
                <td className="px-4 py-3 font-medium">{employee.employee?.fullName ?? 'Employee'}</td>
                <td className="px-4 py-3 font-mono text-xs">{employee.employee_number}</td>
                <td className="px-4 py-3">{employee.designation || '—'}</td>
                <td className="px-4 py-3">{employee.department || '—'}</td>
                <td className="px-4 py-3">{branchName(employee)}</td>
                <td className="px-4 py-3">{employee.joining_date}</td>
                <td className="px-4 py-3">{employee.exit_date || '—'}</td>
                <td className="px-4 py-3 capitalize">{statusLabel(employee)}</td>
                <td className="px-4 py-3">{isAdmin && <div className="flex gap-1">
                  <Button size="sm" variant="outline" onClick={() => { setExitMode(false); setEditingEmployee(editingEmployee === employee.user_id ? null : employee.user_id); }}>Edit</Button>
                  {employee.employment_status !== 'terminated' && <Button size="sm" variant="outline" onClick={() => { setExitMode(true); setEditingEmployee(employee.user_id); }}>Record exit</Button>}
                </div>}</td>
              </tr>)}</tbody>
            </table>
          </div>
        </>
      ) : <Empty>No employee records are available for this account.</Empty>}
    </section>
  );
}
