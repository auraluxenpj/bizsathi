import { Link } from '@tanstack/react-router';
import { Archive, ClipboardList, Home, LayoutGrid, Package, Receipt, ShoppingCart, Truck, Users, type LucideIcon } from 'lucide-react';
import type { DashboardKind } from '@/lib/dashboard-profile';

type Tab = { to: string; label: string; icon: LucideIcon; match: string[]; permission?: string };

const home: Tab = { to: '/dashboard', label: 'Home', icon: Home, match: ['/dashboard'] };
const pos: Tab = { to: '/pos', label: 'Billing', icon: ShoppingCart, match: ['/pos'], permission: 'sales.create' };
const parties: Tab = { to: '/parties', label: 'Parties', icon: Users, match: ['/parties', '/contacts'], permission: 'customers.view' };
const transactions: Tab = { to: '/transactions', label: 'Transactions', icon: ClipboardList, match: ['/transactions'], permission: 'reports.view' };
const inventory: Tab = { to: '/products', label: 'Inventory', icon: Package, match: ['/products', '/categories'], permission: 'inventory.view' };
const businessInventory: Tab = { ...inventory, match: [...inventory.match, '/inventory'] };
const more: Tab = { to: '/more', label: 'More', icon: LayoutGrid, match: ['/more'] };

/** Each role gets only the destinations intended for its workspace. Permissions still gate every restricted tab. */
const tabsByKind: Record<DashboardKind, Tab[]> = {
  // Keep the five most-used business areas visible, using familiar accounting terms.
  // Billing remains available from the dashboard's Quick Billing action and More menu.
  business: [home, transactions, parties, businessInventory, more],
  // Billing staff are limited to the terminal; a one-item tab bar would only repeat the current destination.
  cashier: [pos],
  stock: [home, { to: '/inventory', label: 'Stock', icon: Archive, match: ['/inventory'], permission: 'inventory.view' }, inventory, { to: '/purchases', label: 'Purchases', icon: Truck, match: ['/purchases', '/purchase-orders'], permission: 'purchases.view' }, more],
  entry: [home, { to: '/sales', label: 'Sales', icon: Receipt, match: ['/sales'], permission: 'sales.view' }, transactions, { to: '/purchases', label: 'Purchases', icon: Truck, match: ['/purchases'], permission: 'purchases.view' }, more],
};

export function MobileTabBar({ pathname, kind = 'business', can = () => true }: { pathname: string; kind?: DashboardKind; can?: (permission: string) => boolean }) {
  const tabs = tabsByKind[kind].filter(t => !t.permission || can(t.permission));

  // A single available destination is not useful navigation. In particular, cashier
  // workspaces remain focused on POS without a redundant fixed footer.
  if (tabs.length < 2) return null;

  return <nav aria-label={`${kind} workspace navigation`} className="mobile-tab-bar fixed inset-x-0 bottom-0 z-30 grid min-h-16 items-stretch border-t bg-card px-1 pb-[env(safe-area-inset-bottom)] font-[Inter,sans-serif] shadow-[0_-6px_24px_oklch(0.2_0.02_70_/_6%)] lg:hidden" style={{ gridTemplateColumns: `repeat(${tabs.length}, minmax(0, 1fr))` }}>
    {tabs.map(t => {
      const on = t.match.some(m => pathname === m || pathname.startsWith(`${m}/`));
      return <Link key={t.to} to={t.to} aria-current={on ? 'page' : undefined} aria-label={`${t.label}${on ? ', current page' : ''}`} className={`relative mx-0.5 my-1 flex min-h-14 min-w-0 flex-col items-center justify-center gap-1 rounded-xl px-1 py-2 text-[11px] font-semibold leading-tight transition-colors ${on ? 'bg-primary/10 text-primary' : 'text-muted-foreground hover:bg-muted/70'}`}>
        {on && <span aria-hidden="true" className="absolute inset-x-3 top-0 h-0.5 rounded-full bg-primary" />}
        <t.icon aria-hidden="true" className="size-5 shrink-0" strokeWidth={2} />
        <span className="max-w-full truncate">{t.label}</span>
      </Link>;
    })}
  </nav>;
}
