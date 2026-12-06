import { describe, expect, it } from 'vitest';
import { isBillingStaff, shouldRedirectBillingStaff, workspaceGroups, workspaceItemActive, workspaceItemMatchesSearch, workspaceItemSearch } from './workspace-navigation';
import { documentInSelectedView } from './workspace-views';
import { dashboardTrends } from './dashboard-trends';
describe('workspace navigation preserves existing workflows', () => {
 it('identifies permission-limited sales users as dedicated billing users', () => {
  const cashier = (p: string) => ['sales.create','sales.view','customers.create','customers.view','inventory.view','categories.view'].includes(p);
  const stockManager = (p: string) => ['inventory.view','inventory.edit','stock.edit'].includes(p);
  const accountant = (p: string) => ['sales.create','purchases.view','accounts.view','reports.view'].includes(p);
  expect(isBillingStaff(cashier)).toBe(true);
  expect(isBillingStaff(p => cashier(p) || p === 'expenses.view')).toBe(false);
  expect(isBillingStaff(stockManager)).toBe(false);
  expect(isBillingStaff(accountant)).toBe(false);
 });
 it('confines POS-only billing staff to the POS terminal', () => {
  expect(shouldRedirectBillingStaff('/pos')).toBe(false);
  expect(shouldRedirectBillingStaff('/rental')).toBe(false);
  for (const path of ['/dashboard','/cash-counters','/sales','/parties','/membership','/hrm','/purchases','/products','/reports','/businesses']) {
   expect(shouldRedirectBillingStaff(path)).toBe(true);
  }
 });
 it('selects each report destination independently and retains branch and dates', () => {
  const sales = workspaceGroups.flatMap(g => g.items).find(i => i.name === 'Sale Detail');
  const cost = workspaceGroups.flatMap(g => g.items).find(i => i.name === 'Cost of Sale');
  if (!sales || !cost) throw new Error('Missing report destination');
  const current = { view: 'profit', from: '2026-11-01', to: '2026-11-14', branch: 'nepalgunj', business: 'auraluxe' };
  expect(workspaceItemSearch(sales, '/accounting', current)).toMatchObject({ view: 'sales', from: '2026-11-01', to: '2026-11-14', branch: 'nepalgunj', business: 'auraluxe' });
  expect(workspaceItemActive(sales, '/accounting', { view: 'sales', focus: 'cost' })).toBe(false);
  expect(workspaceItemActive(cost, '/accounting', { view: 'sales', focus: 'cost' })).toBe(true);
 });
 it('returns select the existing source-linked document kind only', () => {
  expect(documentInSelectedView('sale', 'sale_return', 'sale_return')).toBe(true);
  expect(documentInSelectedView('sale', 'sale_return', 'sale')).toBe(false);
  expect(documentInSelectedView('purchase', 'purchase_return', 'purchase')).toBe(false);
  expect(documentInSelectedView('purchase', 'purchase_return', 'purchase_return')).toBe(true);
 });
 it('trend amounts use confirmed net sales, exact expenses, selected dates and authorized branch', () => {
  const doc = { kind: 'sale', status: 'confirmed', total: 100.10, branch_id: 'one', document_date: '2026-11-14' };
  const journal = { account_code: 'expense_rent', debit: 0.1, credit: 0, branch_id: 'one', entry_date: '2026-11-14' };
  const rows = dashboardTrends({ documents: [doc, { ...doc, kind: 'sale_return', total: 20.05 }, { ...doc, status: 'draft', total: 900 }, { ...doc, branch_id: 'two', total: 800 }], journals: [journal, { ...journal, debit: 0.2 }, { ...journal, branch_id: 'two', debit: 99 }] }, 'one', '2026-11-13', '2026-11-14');
  expect(rows).toEqual([{ date: '2026-11-13', revenue: 0, expense: 0 }, { date: '2026-11-14', revenue: 80.05, expense: 0.3 }]);
 });
 it('groups daily workflows into clear sections while retaining existing destinations', () => {
  expect(workspaceGroups.map(group => group.name)).toEqual(['Sales', 'Purchases', 'Products & Stock', 'Customers & Suppliers', 'Money & Accounts', 'Reports', 'Business Tools', 'Staff & Team', 'Approvals & Audit', 'Settings & Security']);
  const items = (group: string) => workspaceGroups.find(entry => entry.name === group)?.items ?? [];
  expect(items('Sales').map(item => item.name)).toEqual(expect.arrayContaining(['Quick Billing (Barcode POS)', 'Sale Bills', 'Sale Returns', 'Quotations & Estimates', 'Transaction Book']));
  expect(items('Purchases').map(item => item.name)).toEqual(expect.arrayContaining(['Purchase Bills', 'Purchase Orders', 'Purchase Returns']));
  expect(items('Products & Stock').map(item => item.name)).toEqual(expect.arrayContaining(['Products', 'Categories', 'Barcode Studio', 'Correct Stock']));
  expect(items('Customers & Suppliers').map(item => item.name)).toEqual(expect.arrayContaining(['Customers', 'Suppliers', 'Customer Contacts', 'Membership & Loyalty']));
  expect(items('Money & Accounts').map(item => item.name)).toEqual(expect.arrayContaining(['Cash Drawer', 'Cash & Bank Accounts', 'Operating Expenses', 'Money In (Receive Payment)', 'Money Out (Pay Supplier)', 'Record Money Paid', 'Cash & Bank Statement']));
  expect(items('Reports').map(item => item.name)).toEqual(expect.arrayContaining(['Customer Account History', 'Supplier Account History', 'Profit Report', 'Current Stock', 'Day Book', 'Cash in Hand Statement', 'Bank & Wallet Statement', 'Staff Activity']));
  expect(items('Staff & Team').map(item => item.name)).toEqual(expect.arrayContaining(['Staff & Attendance', 'Employees & Branch Access', 'Roles & Permissions']));
  expect(items('Approvals & Audit').map(item => item.name)).toEqual(['Approval Centre']);
  expect(items('Settings & Security').map(item => item.name)).toEqual(['Auraluxe & App Settings', 'Security Findings', 'Review History']);
  expect(items('Business Tools').map(item => item.name)).toEqual(['Rental Property Management', 'Vehicle Management']);
 });
 it('supports familiar search words without changing destinations', () => {
  const allItems = workspaceGroups.flatMap(group => group.items);
  const find = (term: string) => allItems.filter(item => {
   const group = workspaceGroups.find(entry => entry.items.includes(item));
   return workspaceItemMatchesSearch(item, group?.name ?? '', term, group?.searchTerms);
  });
  expect(find('invoice').map(item => item.name)).toEqual(expect.arrayContaining(['Sale Bills', 'Purchase Bills']));
  expect(find('stock').map(item => item.name)).toEqual(expect.arrayContaining(['Count Stock', 'Correct Stock']));
  expect(find('vendor').map(item => item.name)).toContain('Suppliers');
  expect(find('receive money').map(item => item.name)).toContain('Money In (Receive Payment)');
  expect(workspaceItemMatchesSearch({ name: 'Dashboard', to: '/dashboard', icon: workspaceGroups[0].icon, searchTerms: ['home'] }, 'Home', 'home')).toBe(true);
 });

});
