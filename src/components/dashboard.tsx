import { useEffect, useState } from 'react';
import { Link } from '@tanstack/react-router';
import { useServerFn } from '@tanstack/react-start';
import { useQuery } from '@tanstack/react-query';
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from 'recharts';
import { ArrowDownLeft, ArrowUpRight, BarChart3, Eye, Landmark, Package, Plus, Receipt, RefreshCw, ShoppingCart, Wallet, Zap, type LucideIcon } from 'lucide-react';
import Decimal from 'decimal.js';
import { Button } from '@/components/ui/button';
import { Switch } from '@/components/ui/switch';
import { getBusinessAccess, listBusinesses } from '@/lib/business.functions';
import { getCommerce } from '@/lib/commerce.functions';
import { commerceTotals } from '@/lib/commerce-totals';
import { dashboardTrends } from '@/lib/dashboard-trends';
import { addDaysAd, bsMonthInfo, bsShort, compactNPR, formatBsAd, formatNPR, todayAd } from '@/lib/format';
import { supabase } from '@/integrations/supabase/client';
import { useCan } from './permission-checklist';
import { permissionForRoute } from '@/lib/permissions';
import { KarobarHome } from './karobar-home';
import { LowStockSummary } from './low-stock-summary';
import { StatCard, type DashboardAction } from './dashboard-widgets';
import { CashierDashboard, EntryDashboard, LimitedDashboard, StockDashboard } from './role-dashboards';
import { dashboardKind } from '@/lib/dashboard-profile';

function BusinessDashboard() {
 const list = useServerFn(listBusinesses); const getAccess = useServerFn(getBusinessAccess); const loadCommerce = useServerFn(getCommerce);
 const businesses = useQuery({ queryKey: ['businesses'], queryFn: () => list() });
 const [branch, setBranch] = useState(''); const [privacy, setPrivacy] = useState(false); const [person, setPerson] = useState(''); const [period, setPeriod] = useState('month');
 useEffect(() => { supabase.auth.getUser().then(({ data }) => { const u = data.user; setPerson((u?.user_metadata?.['full_name'] as string | undefined) || u?.email?.split('@')[0] || ''); }); }, []);
 const businessId = businesses.data?.[0]?.id ?? '';
 const can = useCan(businessId);
 const statsAllowed = can('reports.home_stats');
 const visible = (to: string) => { const p = permissionForRoute(to); return !p || can(p); };
 const access = useQuery({ queryKey: ['business-access', businessId], queryFn: () => getAccess({ data: { businessId } }), enabled: Boolean(businessId) });
 const branches = access.data?.branches.filter(b => b.is_active) ?? []; const branchId = branches.some(b => b.id === branch) ? branch : '';
 const commerce = useQuery({ queryKey: ['commerce', businessId], queryFn: () => loadCommerce({ data: { businessId } }), enabled: Boolean(businessId) && statsAllowed });
 const business = businesses.data?.find(b => b.id === businessId);
 const today = todayAd(); const month = bsMonthInfo(today);
 const from = period === 'today' ? today : period === 'week' ? addDaysAd(today, -6) : period === '30' ? addDaysAd(today, -29) : month?.fromAd ?? today;
 const periodName = period === 'month' ? month?.name ?? 'This month' : period === 'week' ? 'Last 7 days' : period === '30' ? 'Last 30 days' : 'Today';
 const d = commerce.data; const totals = d ? commerceTotals(d, branchId, from, today) : null; const allTime = d ? commerceTotals(d, branchId, '0000-01-01', '9999-12-31') : null;
 const flow = d ? dashboardTrends(d, branchId, from, today) : [];
 const expenses = d ? flow.reduce((sum, r) => sum.plus(r.expense), new Decimal(0)).toNumber() : null;
 const recent = d?.documents.filter(x => x.status === 'confirmed' && (!branchId || x.branch_id === branchId)).sort((a, b) => b.document_date.localeCompare(a.document_date)).slice(0, 6) ?? [];
 const money = (v: number | null | undefined) => privacy ? 'Rs. ••••' : formatNPR(v);
 const actions = [{ to: '/pos', label: 'Quick Billing', icon: Zap }, { to: '/sales', label: 'New Sale', icon: Receipt, search: { new: '1' } }, { to: '/purchases', label: 'New Purchase', icon: ShoppingCart, search: { new: '1' } }, { to: '/parties', label: 'Money In', icon: ArrowDownLeft, search: { tab: 'receive' } }, { to: '/parties', label: 'Money Out', icon: ArrowUpRight, search: { tab: 'give' } }, { to: '/products', label: 'Add Product', icon: Package }, { to: '/expenses', label: 'Add Expense', icon: Wallet }, { to: '/reports', label: 'View Reports', icon: BarChart3 }];
 if (!statsAllowed) return <LimitedDashboard businessName={business?.name ?? 'Auraluxe'} actions={actions.filter(a => visible(a.to)).map((a): DashboardAction => ({ ...a, ...(a.to === '/sales' || a.to === '/purchases' ? { search: { new: '1' } } : {}) }))} />;
 return <><div className="lg:hidden"><KarobarHome businessName={business?.name ?? 'Auraluxe'} periodName={periodName} period={period} onPeriodChange={setPeriod} privacy={privacy} onPrivacy={setPrivacy} money={money} visible={visible} receive={allTime?.receivables} give={allTime?.payables} sales={totals?.sales} purchases={totals?.purchases} expenses={expenses} cashBank={allTime ? new Decimal(allTime.cash).plus(allTime.bank).toNumber() : null} recent={recent} />{can('inventory.view') && visible('/inventory') && <section aria-label="Inventory health" className="mx-4 mb-5 rounded-2xl border bg-card p-4 shadow-sm"><h2 className="text-base font-semibold">Low stock & replenishment</h2><LowStockSummary businessId={businessId} branches={branches} branchId={branchId} /></section>}</div>
 <main className="dashboard-shell mx-auto hidden max-w-[1600px] px-4 py-6 sm:px-6 lg:block lg:px-8 xl:px-10">
  <header className="dashboard-header flex flex-wrap items-center justify-between gap-4 rounded-2xl border bg-card px-5 py-5 shadow-sm sm:px-6"><div><div className="flex items-center gap-3"><span className="flex size-10 items-center justify-center rounded-lg bg-primary/10 text-primary"><BarChart3 className="size-5" /></span><h1 className="brand text-2xl font-bold tracking-tight sm:text-3xl">Welcome {person || business?.name || 'to BizSathi'}</h1></div><p className="mt-2 text-xs text-muted-foreground">{business?.name ?? 'Auraluxe'} · {formatBsAd(today)}{person ? ` · ${person}` : ''}</p></div><div className="flex items-center gap-3"><label className="flex items-center gap-2 text-xs text-muted-foreground"><Eye className="size-4" />Privacy<Switch checked={privacy} onCheckedChange={setPrivacy} aria-label="Privacy mode" /></label><Button variant="outline" size="icon" title="Refresh dashboard" aria-label="Refresh dashboard" disabled={commerce.isFetching} onClick={() => { void commerce.refetch(); }}><RefreshCw className={`size-4 ${commerce.isFetching ? 'animate-spin motion-reduce:animate-none' : ''}`} /></Button></div></header>
  <section aria-label="Dashboard filters" className="dashboard-toolbar mt-5 flex flex-wrap items-end justify-between gap-4 rounded-2xl border bg-card px-4 py-4 shadow-sm sm:px-5"><div className="flex flex-wrap gap-3"><label className="text-xs text-muted-foreground">Branch<select aria-label="Dashboard branch" className="mt-1 block h-9 max-w-full rounded-md border bg-card px-3 text-xs text-foreground" value={branchId} onChange={e => setBranch(e.target.value)} disabled={!branches.length}><option value="">All authorized branches</option>{branches.map(b => <option key={b.id} value={b.id}>{b.name}</option>)}</select></label><div className="self-end pb-2 text-xs text-muted-foreground">{formatBsAd(from)} — {formatBsAd(today)}</div></div><div role="group" aria-label="Dashboard period" className="flex flex-wrap gap-1">{[['today', 'Today'], ['month', 'This month'], ['week', '7 days'], ['30', '30 days']].map(([id, name]) => <Button key={id} variant={period === id ? 'secondary' : 'ghost'} size="sm" aria-pressed={period === id} onClick={() => setPeriod(id ?? 'month')}>{name}</Button>)}</div></section>
  {(businesses.isPending || access.isPending && businessId || commerce.isPending && businessId) && <p role="status" className="py-4 text-sm text-muted-foreground">Loading your workspace…</p>}
  {(businesses.error || access.error || commerce.error) && <div className="flex flex-wrap items-center gap-3 py-4"><p role="alert" className="text-sm text-destructive">{businesses.error?.message || access.error?.message || commerce.error?.message}</p><Button variant="outline" onClick={() => { void businesses.refetch(); if (businessId) { void access.refetch(); void commerce.refetch(); } }}>Try again</Button></div>}
  {!businesses.isPending && !businessId && <section className="border-b py-8"><h2 className="text-lg font-semibold">AURALUXE workspace access required</h2><p className="mt-2 text-sm text-muted-foreground">Ask an AURALUXE administrator for a staff invitation.</p></section>}
  <section aria-label="Quick actions" className="dashboard-quick-actions mt-5 flex flex-wrap items-center gap-2 rounded-2xl border bg-card px-4 py-4 shadow-sm sm:px-5"><h2 className="mr-2 text-xs font-semibold text-muted-foreground">Quick actions</h2>{actions.filter(a => visible(a.to)).map(a => <Button asChild key={`${a.to}-${a.label}`} variant={a.to === '/pos' ? 'default' : 'outline'} size="sm" className={a.to === '/pos' ? 'font-semibold shadow-sm' : 'bg-card'}><Link to={a.to} search={a.search ?? {}}><a.icon className="size-3.5" />{a.label}</Link></Button>)}</section>
  <section aria-label="Business summary" className="dashboard-summary mt-5 grid grid-cols-2 gap-3 lg:grid-cols-3 xl:grid-cols-5">
   <StatCard label="To Receive" value={money(allTime?.receivables)} icon={ArrowDownLeft} tone="bg-revenue/10 text-revenue" to={visible('/parties') ? '/parties' : undefined} subtitle="All recorded balances" />
   <StatCard label="To Give" value={money(allTime?.payables)} icon={ArrowUpRight} tone="bg-expense/10 text-expense" to={visible('/parties') ? '/parties' : undefined} subtitle="All recorded balances" />
   <StatCard label="Sales" value={money(totals?.sales)} icon={Receipt} tone="bg-revenue/10 text-revenue" to={visible('/sales') ? '/sales' : undefined} subtitle={periodName} />
   <StatCard label="Purchase" value={money(totals?.purchases)} icon={ShoppingCart} tone="bg-purchase/10 text-purchase" to={visible('/purchases') ? '/purchases' : undefined} subtitle={periodName} />
   <StatCard label="Expense" value={money(expenses)} icon={Wallet} tone="bg-expense/10 text-expense" to={visible('/expenses') ? '/expenses' : undefined} subtitle={periodName} />
  </section>
  <div className="dashboard-primary-grid mt-5 grid min-w-0 gap-5 xl:grid-cols-[minmax(0,1.8fr)_minmax(280px,.8fr)]">
   <section aria-label="Revenue and expense trend" className="dashboard-panel min-w-0 rounded-2xl border bg-card p-5 shadow-sm sm:p-6"><div className="flex flex-wrap items-center justify-between gap-2"><h2 className="text-base font-semibold">Revenue & expenses</h2><span className="text-xs text-muted-foreground">{periodName} · NPR</span></div><div className="mt-4 flex gap-5 text-xs"><span className="flex items-center gap-2"><span className="size-2 rounded-full bg-revenue" />Net sales</span><span className="flex items-center gap-2"><span className="size-2 rounded-full bg-expense" />Expenses</span></div><div className="mt-3 h-64 w-full sm:h-72" role="img" aria-label="Daily recorded net sales and operating expense trend">
    {d ? <ResponsiveContainer width="100%" height="100%"><AreaChart data={flow} margin={{ top: 12, right: 8, left: 0, bottom: 4 }}><CartesianGrid vertical={false} stroke="var(--border)" strokeDasharray="3 3" /><XAxis dataKey="date" tickFormatter={bsShort} tickLine={false} axisLine={false} minTickGap={30} fontSize={11} stroke="var(--muted-foreground)" /><YAxis tickFormatter={v => privacy ? '' : compactNPR(Number(v))} tickLine={false} axisLine={false} fontSize={11} width={50} stroke="var(--muted-foreground)" /><Tooltip formatter={v => money(Number(v))} labelFormatter={v => formatBsAd(String(v))} contentStyle={{ background: 'var(--card)', borderColor: 'var(--border)', color: 'var(--foreground)' }} /><Area type="monotone" dataKey="revenue" name="Net sales" stroke="var(--revenue)" fill="var(--revenue)" fillOpacity={0.06} strokeWidth={2} isAnimationActive={false} /><Area type="monotone" dataKey="expense" name="Expenses" stroke="var(--expense)" fill="var(--expense)" fillOpacity={0.03} strokeWidth={2} isAnimationActive={false} /></AreaChart></ResponsiveContainer> : <div className="flex h-full items-center justify-center text-sm text-muted-foreground">{businessId ? 'Waiting for recorded activity…' : 'No business selected.'}</div>}
   </div>{d && !flow.some(r => r.revenue || r.expense) && <p className="mt-2 text-xs text-muted-foreground">No recorded revenue or expenses in this period.</p>}</section>
   <section className="dashboard-panel rounded-2xl border bg-card p-5 shadow-sm sm:p-6"><div className="flex items-center gap-2"><Landmark className="size-4 text-primary" /><h2 className="text-base font-semibold">Total Balance (Cash & Bank)</h2></div><p className="mt-4 break-words text-2xl font-semibold tabular-nums">{money(allTime ? new Decimal(allTime.cash).plus(allTime.bank).toNumber() : null)}</p><dl className="mt-5 divide-y text-sm"><div className="flex justify-between gap-2 py-3"><dt className="text-muted-foreground">Cash</dt><dd className="tabular-nums">{money(allTime?.cash)}</dd></div><div className="flex justify-between gap-2 py-3"><dt className="text-muted-foreground">Bank</dt><dd className="tabular-nums">{money(allTime?.bank)}</dd></div></dl><p className="mt-3 text-xs text-muted-foreground">All recorded balances · {branchId ? branches.find(b => b.id === branchId)?.name : 'All authorized branches'}</p>{visible('/cash-bank') && <Button asChild variant="outline" size="sm" className="mt-5"><Link to="/cash-bank">Financial accounts<ArrowUpRight className="size-3" /></Link></Button>}</section>
  </div>
  {can('inventory.view') && visible('/inventory') && <section aria-label="Inventory health" className="mt-5 rounded-2xl border bg-card p-5 shadow-sm sm:p-6"><h2 className="text-base font-semibold">Low stock & replenishment</h2><LowStockSummary businessId={businessId} branches={branches} branchId={branchId} /></section>}
  <div className="dashboard-secondary-grid mt-5"><section aria-label="Recent activities" className="dashboard-panel rounded-2xl border bg-card p-5 shadow-sm sm:p-6"><div className="flex items-center justify-between gap-3"><h2 className="text-base font-semibold">Recent activities</h2><Button asChild variant="ghost" size="sm"><Link to="/transactions">View all<ArrowUpRight className="size-3.5" /></Link></Button></div><div className="mt-3 divide-y">{recent.map(x => <div key={x.id} className="flex min-w-0 items-center gap-3 py-3"><span className="flex size-8 shrink-0 items-center justify-center rounded-md bg-muted text-muted-foreground"><Receipt className="size-4" /></span><span className="min-w-0 flex-1"><span className="block break-words text-sm font-medium">{x.reference}</span><span className="block text-[11px] capitalize text-muted-foreground">{x.kind.replaceAll('_', ' ')} · {formatBsAd(x.document_date)}</span></span><span className="shrink-0 text-sm font-medium tabular-nums">{money(x.total)}</span></div>)}{!recent.length && <p className="py-8 text-sm text-muted-foreground">{d ? 'No confirmed activity recorded.' : 'Activity unavailable until records load.'}</p>}</div></section></div>
 </main></>;
}

/** Each role gets its own dashboard; owners, administrators and finance roles keep the full business overview. */
export function Dashboard() {
 const list = useServerFn(listBusinesses);
 const businesses = useQuery({ queryKey: ['businesses'], queryFn: () => list() });
 const member = businesses.data?.[0];
 const can = useCan(member?.id ?? '');
 const kind = dashboardKind(can);
 if (member && kind === 'cashier') return <CashierDashboard businessId={member.id} businessName={member.name} />;
 if (member && kind === 'stock') return <StockDashboard businessId={member.id} businessName={member.name} />;
 if (member && kind === 'entry') return <EntryDashboard businessId={member.id} businessName={member.name} />;
 return <BusinessDashboard />;
}
