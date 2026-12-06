import { Link, useNavigate } from '@tanstack/react-router';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { Banknote, Building2, Layers, ScanLine, Image as ImageIcon, NotebookPen, Shapes, Calculator, ChevronRight, LogOut, MessageSquareText, ShieldCheck, ShoppingCart, ArrowLeftRight, BarChart3, UserCog, Upload, Wallet, type LucideIcon } from 'lucide-react';
import { listBusinesses } from '@/lib/business.functions';
import { FiscalYearClose } from '@/components/fiscal-year-close';
import { AppearanceSettings } from '@/components/appearance-settings';
import { supabase } from '@/integrations/supabase/client';
import { useCan } from '@/components/permission-checklist';
import { permissionForRoute } from '@/lib/permissions';

type Item = { to: string; label: string; icon: LucideIcon; badge?: string; search?: Record<string, string> };
const main: Item[] = [
  { to: '/businesses', label: 'Branches & Staff', icon: Building2 },
  { to: '/credit-reminder', label: 'Credit Reminder', icon: MessageSquareText, badge: 'New' },
  { to: '/cash-bank', label: 'Money Centre', icon: Banknote },
  { to: '/categories', label: 'Item Categories', icon: Shapes },
  { to: '/reports', label: 'View Reports', icon: BarChart3 },
  { to: '/profile', label: 'Account Settings', icon: UserCog },
];
const utilities: Item[] = [
  {to:'/quotations',label:'Quotations / Estimates',icon:NotebookPen},
  { to: '/expense-receipts', label: 'Scan Receipts', icon: ScanLine, badge: 'New' },
  { to: '/bill-gallery', label: 'Bill Gallery', icon: ImageIcon, badge: 'New' },
  { to: '/notebook', label: 'Notebook', icon: NotebookPen, badge: 'New' },
  { to: '/contacts', label: 'Import Parties', icon: Upload },
  { to: '/products', label: 'Import Items', icon: Upload },
  { to: '/calculators', label: 'Calculators', icon: Calculator },
  { to: '/pos', label: 'Quick POS', icon: ShoppingCart },
  { to: '/expenses', label: 'Expenses', icon: Wallet },
  { to: '/inventory', label: 'Stock Ledger', icon: ArrowLeftRight },
  { to: '/cash-counters', label: 'Cash Counters', icon: Banknote },
];
const adminOnly: Item[] = [{ to: '/storefront-collections', label: 'Storefront Collections', icon: Layers }, { to: '/security', label: 'Security Findings', icon: ShieldCheck }];

function Group({ title, items }: { title?: string; items: Item[] }) {
  if (!items.length) return null;
  return <section className="more-menu-group mt-6">{title && <h2 className="more-menu-section-title mb-2 text-sm font-medium text-muted-foreground">{title}</h2>}
    <ul className="more-menu-list divide-y rounded-2xl border bg-card">{items.map(i => <li key={i.label}><Link to={i.to} search={(i.search ?? {}) as never} className="more-menu-link flex min-h-14 items-center gap-4 px-4 py-3 text-base hover:bg-secondary/50"><i.icon className="more-menu-link-icon size-5 text-muted-foreground" /><span className="more-menu-link-label flex-1">{i.label}</span>{i.badge && <span className="more-menu-badge rounded bg-rose-500 px-1.5 py-0.5 text-xs font-medium text-white">{i.badge}</span>}<ChevronRight className="more-menu-chevron size-5 text-muted-foreground" /></Link></li>)}</ul></section>;
}

export function MoreMenu() {
  const load = useServerFn(listBusinesses); const client = useQueryClient(); const navigate = useNavigate();
  const businesses = useQuery({ queryKey: ['businesses'], queryFn: () => load() });
  const business = businesses.data?.[0];
  const can = useCan(business?.id ?? '');
  // Match the workspace sidebar: security destinations are administrator-only.
  const admin = businesses.data?.some(b => b.role === 'owner' || b.role === 'admin');
  // This only hides links; it grants no access or permission.
  const visible = (item: Item) => {
    if (item.to === '/security' || item.to === '/security-history') return !!admin;
    const permission = permissionForRoute(item.to, item.search ?? {});
    return permission === '__route_not_configured__' ? false : !permission || can(permission);
  };
  const mainItems = main.filter(visible);
  const utilityItems = [...utilities, ...(admin ? adminOnly : [])].filter(visible);
  async function signOut() { await client.cancelQueries(); client.clear(); await supabase.auth.signOut(); await navigate({ to: '/auth', replace: true }); }
  return <main className="more-menu-workspace mx-auto max-w-3xl px-4 py-5 md:px-8 md:py-7">
    <div className="more-menu-profile flex items-center gap-4"><span className="more-menu-profile-icon flex size-14 items-center justify-center rounded-full bg-primary/10 text-primary"><Building2 className="size-7" /></span><div className="min-w-0"><h1 className="truncate text-xl font-bold">{business?.name ?? 'Auraluxe'}</h1><p className="text-sm capitalize text-muted-foreground">{business?.role ?? ''}</p></div></div>
    <Group title="Workspace" items={mainItems} />
    <Group title="Utilities" items={utilityItems} />
    {business && <FiscalYearClose businessId={business.id} businessName={business.name} role={business.role} />}
    <AppearanceSettings />
    <section className="more-menu-signout mt-6"><h2 className="more-menu-section-title mb-2 text-sm font-medium text-muted-foreground">Others</h2><button type="button" onClick={signOut} className="more-menu-signout-button flex min-h-14 w-full items-center gap-4 rounded-2xl border bg-card px-4 py-3 text-base hover:bg-secondary/50"><LogOut className="size-5 text-muted-foreground" />Sign out</button></section>
  </main>;
}
