import { Award, Boxes, Receipt, RotateCcw, Warehouse, BarChart3, Settings, LayoutDashboard, Package, FolderTree, Tag, Truck, Users, ScanBarcode, ShoppingCart, ClipboardList, Clock, SlidersHorizontal, ClipboardCheck, ShieldAlert, Wallet, Banknote, Building2, CarFront, Calculator, TrendingUp, FileText, ListFilter, UserCog, ShieldCheck, ArrowDownLeft, ArrowUpRight, type LucideIcon } from 'lucide-react';
import { validateReportSearch } from './report-filters';
import { allPermissions } from './permissions';

export type WorkspaceItem = { name: string; to?: string; icon: LucideIcon; search?: Record<string, string>; searchTerms?: string[]; unavailable?: boolean; note?: string };
export type WorkspaceGroup = { name: string; icon: LucideIcon; searchTerms?: string[]; items: WorkspaceItem[] };
const report = (name: string, view: string, icon: LucideIcon, focus?: string): WorkspaceItem => ({ name, to: '/accounting', icon, search: { view, ...(focus ? { focus } : {}) } });
const posSupportPermissions = new Set(['sales.create','sales.view','inventory.view','categories.view','customers.view','customers.create']);
export function isBillingStaff(can: (permission: string) => boolean) {
 return can('sales.create') && allPermissions.every(permission => posSupportPermissions.has(permission) || !can(permission));
}
/** POS-only employees are confined to the terminal; profile and sign-out remain in the account menu. */
export function shouldRedirectBillingStaff(pathname: string) { return pathname !== '/pos' && pathname !== '/rental'; }
export const dashboardItem: WorkspaceItem = { name: 'Dashboard', to: '/dashboard', icon: LayoutDashboard, searchTerms: ['home', 'overview', 'main screen'] };
export const workspaceGroups: WorkspaceGroup[] = [
 { name: 'Sales', icon: Receipt, searchTerms: ['billing', 'invoice', 'bill', 'sell'], items: [
  { name: 'Quick Billing (Barcode POS)', to: '/pos', icon: ScanBarcode, searchTerms: ['pos', 'barcode', 'counter sale', 'bill'] }, { name: 'Sale Bills', to: '/sales', icon: Receipt, searchTerms: ['sales invoice', 'invoice', 'bill'] },
  { name: 'Sale Returns', to: '/sales', search: { kind: 'sale_return' }, icon: RotateCcw, searchTerms: ['sales return', 'return bill'] },
  { name: 'Quotations & Estimates', to: '/quotations', icon: FileText },
  { name: 'Transaction Book', to: '/transactions', icon: ClipboardList, note: 'Search confirmed bills, payments and returns in one chronological register' },
 ] },
 { name: 'Purchases', icon: ShoppingCart, searchTerms: ['buying', 'purchase invoice', 'supplier bill'], items: [
  { name: 'Purchase Bills', to: '/purchases', icon: ShoppingCart, searchTerms: ['purchase invoice', 'supplier bill', 'bill'] },
  { name: 'Purchase Orders', to: '/purchase-orders', icon: ClipboardList },
  { name: 'Purchase Returns', to: '/purchases', search: { kind: 'purchase_return' }, icon: RotateCcw },
  
 ] },
 { name: 'Products & Stock', icon: Warehouse, searchTerms: ['inventory', 'items', 'catalogue', 'catalog'], items: [
  { name: 'Products', to: '/products', icon: Package, searchTerms: ['items', 'item list', 'catalogue', 'catalog'] }, { name: 'Categories', to: '/categories', icon: FolderTree },
  { name: 'Brands', icon: Tag, unavailable: true },
  { name: 'Barcode Studio', to: '/products', search: { tool: 'barcode' }, icon: ScanBarcode },
  { name: 'Count Stock', to: '/inventory', search: { tool: 'count' }, icon: ClipboardCheck, searchTerms: ['stock count', 'physical stock', 'inventory count'], note: 'Scan barcodes or enter physical quantities, then save and submit the count' },
  { name: 'Batch & Expiry', icon: Clock, unavailable: true }, { name: 'Correct Stock', to: '/inventory', search: { tool: 'adjust' }, icon: SlidersHorizontal, searchTerms: ['stock adjustment', 'inventory adjustment'] },
  { name: 'Stocktake Sessions', icon: ClipboardCheck, unavailable: true }, { name: 'Quarantine & Disposal', to: '/inventory', search: { tool: 'dispose' }, icon: ShieldAlert, note: 'Disposal available; quarantine not available' },
 ] },
 { name: 'Customers & Suppliers', icon: Users, searchTerms: ['parties', 'party', 'contacts', 'clients', 'vendors'], items: [
  { name: 'Customers', to: '/parties', icon: Users, searchTerms: ['customer list', 'clients', 'party'] }, { name: 'Suppliers', to: '/contacts', search: { kind: 'supplier' }, icon: Truck, searchTerms: ['vendor', 'supplier list', 'party'] }, { name: 'Customer Contacts', to: '/contacts', search: { kind: 'customer' }, icon: Users }, { name: 'Membership & Loyalty', to: '/membership', icon: Award },
 ] },
 { name: 'Money & Accounts', icon: Wallet, searchTerms: ['payments', 'cash', 'bank', 'receipts', 'collections'], items: [
  { name: 'Cash Drawer', to: '/cash-counters', icon: Banknote, searchTerms: ['cash counter', 'drawer'] }, { name: 'Cash & Bank Accounts', to: '/cash-bank', icon: Building2 },
  { name: 'Operating Expenses', to: '/expenses', icon: Wallet, searchTerms: ['expense', 'kharcha'] },
  { name: 'Money In (Receive Payment)', to: '/parties', search: { tab: 'receive' }, icon: ArrowDownLeft, searchTerms: ['receive money', 'customer payment', 'receipt', 'collection'] },
  { name: 'Money Out (Pay Supplier)', to: '/parties', search: { tab: 'give' }, icon: ArrowUpRight, searchTerms: ['pay money', 'supplier payment', 'payment'] },
  report('Record Money Paid', 'ledger', FileText, 'vouchers'),
  report('Detailed Accounts (Advanced)', 'ledger', Calculator),
  report('Cash & Bank Statement', 'cashbook', Banknote),
 ] },
 { name: 'Reports', icon: BarChart3, searchTerms: ['reporting', 'business reports', 'statements'], items: [
  report('Customer Account History', 'customer', Users), report('Supplier Account History', 'supplier', Truck),
  report('Profit Report', 'profit', TrendingUp), report('Cost of Sale', 'sales', Calculator, 'cost'), report('Sale Detail', 'sales', Receipt),
  report('Purchase Detail', 'purchases', ShoppingCart), report('Current Stock', 'valuation', Boxes), report('Low Stock', 'lowstock', ListFilter), report('Stock Adjustment', 'stock', SlidersHorizontal),
  report('Day Book', 'daybook', ClipboardList),
  report('Cash in Hand Statement', 'cash', Banknote),
  report('Bank & Wallet Statement', 'bank', Building2),
  report('Staff Activity', 'staff', UserCog),
 ] },
 { name: 'Business Tools', icon: Building2, searchTerms: ['utilities', 'other tools'], items: [
  { name: 'Rental Property Management', to: '/rental', icon: Building2, note: 'Separate rental workspace for properties, tenants, rent, utilities and invoices' },
  { name: 'Vehicle Management', to: '/vehicles', icon: CarFront, note: 'Manage vehicles, drivers, trips, fuel, EV charging and vehicle loans' },
 ] },
 { name: 'Staff & Team', icon: UserCog, searchTerms: ['employees', 'team', 'users', 'attendance', 'payroll'], items: [
  { name: 'Staff & Attendance', to: '/hrm', icon: UserCog, note: 'Employee records, attendance, leave, shifts and payroll' },
  { name: 'Employees & Branch Access', to: '/businesses', search: { panel: 'users' }, icon: Users, note: 'Manage AURALUXE branches, employees and branch assignments' },
  { name: 'Roles & Permissions', to: '/businesses', search: { panel: 'roles' }, icon: ShieldCheck, note: 'Manage custom access roles, employee role assignments and position defaults' },
 ] },
 { name: 'Approvals & Audit', icon: ShieldCheck, searchTerms: ['approval', 'review', 'correction', 'audit'], items: [
  { name: 'Approval Centre', to: '/approvals', icon: ClipboardCheck, note: 'Review controlled record changes with independent approval' },
 ] },
 { name: 'Settings & Security', icon: Settings, searchTerms: ['settings', 'configuration', 'security', 'access'], items: [
  { name: 'Auraluxe & App Settings', to: '/sales', search: { panel: 'settings' }, icon: Settings },
  { name: 'Security Findings', to: '/security', icon: ShieldAlert },
  { name: 'Review History', to: '/security-history', icon: ClipboardList },
 ] },
];
export function workspaceItemMatchesSearch(item: WorkspaceItem, groupName: string, filter: string, groupSearchTerms: string[] = []) {
 const query = filter.trim().toLocaleLowerCase();
 if (!query) return true;
 return [groupName, ...groupSearchTerms, item.name, ...(item.searchTerms ?? [])].some(term => term.toLocaleLowerCase().includes(query));
}
const selectors = ['view', 'focus', 'kind', 'tool', 'panel', 'tab'];
export function workspaceItemActive(item: WorkspaceItem, pathname: string, search: Record<string, unknown>) {
 if (!item.to || item.to !== pathname) return false;
 return selectors.every(key => (item.search?.[key] ?? '') === (search[key] ?? (key === 'view' && pathname === '/accounting' ? 'accounts' : '')));
}
export function workspaceItemSearch(item: WorkspaceItem, pathname: string, current: Record<string, unknown>) {
 const retained = ['/accounting', '/reports', '/transactions'].includes(pathname) && ['/accounting', '/reports', '/transactions'].includes(item.to ?? '') ? validateReportSearch(current) : {};
 return { ...retained, focus: undefined, ...item.search };
}
