import { Award, Boxes, Receipt, RotateCcw, Warehouse, BarChart3, Settings, LayoutDashboard, Package, FolderTree, Tag, Truck, Users, ScanBarcode, ShoppingCart, ClipboardList, Clock, SlidersHorizontal, ClipboardCheck, ShieldAlert, Wallet, Banknote, Building2, CarFront, Calculator, TrendingUp, FileText, ListFilter, UserCog, ShieldCheck, LockKeyhole, type LucideIcon } from 'lucide-react';
import { validateReportSearch } from './report-filters';
import { allPermissions } from './permissions';

export type WorkspaceItem = { name: string; to?: string; icon: LucideIcon; search?: Record<string, string>; unavailable?: boolean; note?: string };
export type WorkspaceGroup = { name: string; icon: LucideIcon; items: WorkspaceItem[] };
const report = (name: string, view: string, icon: LucideIcon, focus?: string): WorkspaceItem => ({ name, to: '/accounting', icon, search: { view, ...(focus ? { focus } : {}) } });
const posSupportPermissions = new Set(['sales.create','sales.view','inventory.view','categories.view','customers.view','customers.create']);
export function isBillingStaff(can: (permission: string) => boolean) {
 return can('sales.create') && allPermissions.every(permission => posSupportPermissions.has(permission) || !can(permission));
}
/** POS-only employees are confined to the terminal; profile and sign-out remain in the account menu. */
export function shouldRedirectBillingStaff(pathname: string) { return pathname !== '/pos' && pathname !== '/rental'; }
export const dashboardItem: WorkspaceItem = { name: 'Dashboard', to: '/dashboard', icon: LayoutDashboard };
export const workspaceGroups: WorkspaceGroup[] = [
 { name: 'Sales & POS', icon: Receipt, items: [
  { name: 'Barcode POS', to: '/pos', icon: ScanBarcode }, { name: 'Sale Invoices', to: '/sales', icon: Receipt },
  { name: 'Sale Returns', to: '/sales', search: { kind: 'sale_return' }, icon: RotateCcw },
  { name: 'Quotations & Estimates', to: '/quotations', icon: FileText },
  { name: 'Transaction Book', to: '/transactions', icon: ClipboardList, note: 'Search confirmed bills, payments and returns in one chronological register' },
 ] },
 { name: 'Purchases', icon: ShoppingCart, items: [
  { name: 'Purchase Invoices', to: '/purchases', icon: ShoppingCart },
  { name: 'Purchase Orders', to: '/purchase-orders', icon: ClipboardList },
  { name: 'Purchase Returns', to: '/purchases', search: { kind: 'purchase_return' }, icon: RotateCcw },
  { name: 'Suppliers', to: '/contacts', search: { kind: 'supplier' }, icon: Truck },
 ] },
 { name: 'Stock & Inventory', icon: Warehouse, items: [
  { name: 'Products', to: '/products', icon: Package }, { name: 'Categories', to: '/categories', icon: FolderTree },
  { name: 'Brands', icon: Tag, unavailable: true },
  { name: 'Barcode Studio', to: '/products', search: { tool: 'barcode' }, icon: ScanBarcode },
  { name: 'Physical Inventory Count', to: '/inventory', search: { tool: 'count' }, icon: ClipboardCheck, note: 'Scan barcodes or enter physical quantities, then save and submit the count' },
  { name: 'Batch & Expiry', icon: Clock, unavailable: true }, { name: 'Stock Adjustments', to: '/inventory', search: { tool: 'adjust' }, icon: SlidersHorizontal },
  { name: 'Stocktake Sessions', icon: ClipboardCheck, unavailable: true }, { name: 'Quarantine & Disposal', to: '/inventory', search: { tool: 'dispose' }, icon: ShieldAlert, note: 'Disposal available; quarantine not available' },
 ] },
 { name: 'Customers & Loyalty', icon: Users, items: [
  { name: 'Customers', to: '/parties', icon: Users }, { name: 'Customer Contacts', to: '/contacts', search: { kind: 'customer' }, icon: Users }, { name: 'Membership & Loyalty', to: '/membership', icon: Award },
 ] },
 { name: 'Money Centre', icon: Wallet, items: [
  { name: 'Cash Drawer', to: '/cash-counters', icon: Banknote }, { name: 'Cash & Bank Accounts', to: '/cash-bank', icon: Building2 },
  { name: 'Operating Expenses', to: '/expenses', icon: Wallet }, report('Payment Vouchers', 'ledger', FileText, 'vouchers'),
  report('Double-Entry & GL', 'ledger', Calculator),
  report('Cash & Bank Statement', 'cashbook', Banknote),
 ] },
 { name: 'Reporting', icon: BarChart3, items: [
  report('Customer Ledger', 'customer', Users), report('Supplier Ledger', 'supplier', Truck),
  report('Net Profit P&L', 'profit', TrendingUp), report('Cost of Sale', 'sales', Calculator, 'cost'), report('Sale Detail', 'sales', Receipt),
  report('Purchase Detail', 'purchases', ShoppingCart), report('Current Stock', 'valuation', Boxes), report('Low Stock & Reorder', 'lowstock', ListFilter), report('Stock Adjustment', 'stock', SlidersHorizontal),
  report('Day Book', 'daybook', ClipboardList),
  report('Cash in Hand Statement', 'cash', Banknote),
  report('Bank & Wallet Statement', 'bank', Building2),
  report('Staff Activity', 'staff', UserCog),
 ] },
 { name: 'HR & People Management', icon: UserCog, items: [
  { name: 'HR & People Management', to: '/hrm', icon: UserCog, note: 'Employee records, attendance, leave, shifts and payroll' },
  { name: 'Employees & Branch Access', to: '/businesses', search: { panel: 'users' }, icon: Users, note: 'Manage AURALUXE branches, employees and branch assignments' },
  { name: 'Roles & Permissions', to: '/businesses', search: { panel: 'roles' }, icon: ShieldCheck, note: 'Manage custom access roles, employee role assignments and position defaults' },
 ] },
 { name: 'Settings', icon: Settings, items: [
  { name: 'Auraluxe & App Settings', to: '/sales', search: { panel: 'settings' }, icon: Settings },
 ] },
 { name: 'Property Management', icon: Building2, items: [
  { name: 'Rental Property Management', to: '/rental', icon: Building2, note: 'Separate rental workspace for properties, tenants, rent, utilities and invoices' },\n  { name: 'Vehicle Management', to: '/vehicles', icon: CarFront, note: 'Manage vehicles, drivers, trips, fuel, EV charging and vehicle loans' },
 ] },
 { name: 'Security', icon: LockKeyhole, items: [
  { name: 'Security Findings', to: '/security', icon: ShieldAlert },
  { name: 'Review History', to: '/security-history', icon: ClipboardList },
 ] },
];
const selectors = ['view', 'focus', 'kind', 'tool', 'panel'];
export function workspaceItemActive(item: WorkspaceItem, pathname: string, search: Record<string, unknown>) {
 if (!item.to || item.to !== pathname) return false;
 return selectors.every(key => (item.search?.[key] ?? '') === (search[key] ?? (key === 'view' && pathname === '/accounting' ? 'accounts' : '')));
}
export function workspaceItemSearch(item: WorkspaceItem, pathname: string, current: Record<string, unknown>) {
 const retained = ['/accounting', '/reports', '/transactions'].includes(pathname) && ['/accounting', '/reports', '/transactions'].includes(item.to ?? '') ? validateReportSearch(current) : {};
 return { ...retained, focus: undefined, ...item.search };
}
