import { Link } from '@tanstack/react-router';
import { Bell, Building2, ChevronRight, EyeOff, HandCoins, Package, ReceiptText, ShoppingCart, Wallet, Zap, BarChart3, type LucideIcon } from 'lucide-react';
import { Switch } from '@/components/ui/switch';

export type KarobarHomeProps = {
  businessName: string; periodName: string; period: string; onPeriodChange: (v: string) => void; privacy: boolean; onPrivacy: (v: boolean) => void;
  money: (v: number | null | undefined) => string; visible: (to: string) => boolean;
  receive?: number | null | undefined; give?: number | null | undefined; sales?: number | null | undefined;
  purchases?: number | null | undefined; expenses?: number | null | undefined; cashBank?: number | null | undefined;
  recent?: { id: string; reference: string; kind: string; document_date: string; total: number }[];
};
type Tile = { to: string; label: string; icon: LucideIcon; search?: Record<string, string> };

const shortcuts: Tile[] = [
  { to: '/pos', label: 'Quick Billing', icon: Zap },
  { to: '/sales', label: 'New Sale', icon: ReceiptText, search: { new: '1' } },
  { to: '/parties', label: 'Money In', icon: HandCoins, search: { tab: 'receive' } },
  { to: '/parties', label: 'Money Out', icon: Wallet, search: { tab: 'give' } },
  { to: '/purchases', label: 'New Purchase', icon: ShoppingCart, search: { new: '1' } },
  { to: '/products', label: 'Add Product', icon: Package },
  { to: '/expenses', label: 'Add Expense', icon: Wallet },
];

function BalanceCard({ to, value, label }: { to?: string; value: string; label: string }) {
  const content = <><span className="min-w-0"><span className="block text-xs font-medium text-muted-foreground">{label}</span><span className="mt-1.5 block break-words text-lg font-semibold leading-6 tabular-nums text-foreground">{value}</span></span>{to && <ChevronRight aria-hidden="true" className="size-5 shrink-0 text-muted-foreground" />}</>;
  const cls = 'flex min-h-[76px] min-w-0 items-center justify-between gap-2 rounded-xl border border-border bg-card px-3 py-3 shadow-sm transition-colors';
  return to ? <Link to={to} className={`${cls} hover:bg-accent/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring`}>{content}</Link> : <div className={cls}>{content}</div>;
}

function ActionTile({ tile }: { tile: Tile }) {
  return <Link to={tile.to} search={(tile.search ?? {}) as never} className="flex min-h-[80px] min-w-0 flex-col items-center justify-center gap-1.5 rounded-xl border border-border bg-card px-2 py-3 text-center shadow-sm transition-colors hover:bg-accent/40 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring">
    <span className="flex size-9 items-center justify-center rounded-xl bg-primary/10 text-primary"><tile.icon className="size-5" /></span>
    <span className="text-xs font-medium leading-tight text-foreground">{tile.label}</span>
  </Link>;
}

function SummaryBalance({ to, search, label, value }: { to?: string; search?: Record<string, string>; label: string; value: string }) {
  const content = <><span className="block text-xs text-primary-foreground/75">{label}</span><span className="mt-1 block text-lg font-semibold tabular-nums">{value}</span></>;
  return to
    ? <Link to={to} search={(search ?? {}) as never} className="flex min-h-[68px] flex-col justify-center rounded-xl bg-primary-foreground/10 p-3 transition-colors hover:bg-primary-foreground/15">{content}</Link>
     : <div className="flex min-h-[76px] flex-col justify-center rounded-xl bg-primary-foreground/10 p-3">{content}</div>;
}

export function KarobarHome(p: KarobarHomeProps) {
  const ok = (to: string) => p.visible(to);
  const recent = p.recent ?? [];
  return <main className="karobar min-h-screen bg-[#FBF9FB] px-4 pb-28 pt-3 font-[Inter,Noto_Sans_Devanagari,Arial,sans-serif] dark:bg-[#19171C]">
    <header className="flex items-center gap-3">
      <span className="flex size-11 shrink-0 items-center justify-center rounded-full bg-primary/10 text-primary"><Building2 className="size-5" /></span>
      <div className="min-w-0 flex-1"><h1 className="block truncate text-lg font-bold text-foreground">{p.businessName}</h1><p className="text-xs text-muted-foreground">Business dashboard</p></div>
      {ok('/more') && <Link to="/more" aria-label="More options" className="flex size-11 shrink-0 items-center justify-center rounded-lg text-muted-foreground hover:bg-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"><Bell className="size-5" /></Link>}
    </header>

    <div className="mt-3 flex items-center gap-3 rounded-xl border border-[#EEEAF0] bg-white px-4 py-2.5 dark:border-[#39343D] dark:bg-[#211E25]">
      <EyeOff className="size-5 text-muted-foreground" /><span className="flex-1 text-sm font-medium text-foreground">Hide amounts</span>
      <Switch checked={p.privacy} onCheckedChange={p.onPrivacy} aria-label="Privacy mode" />
    </div>

    <section aria-label="Dashboard period" className="mt-3 flex flex-wrap gap-2">
      {([['today', 'Today'], ['month', 'This month'], ['week', '7 days'], ['30', '30 days']] as const).map(([id, label]) => <button key={id} type="button" aria-pressed={p.period === id} onClick={() => p.onPeriodChange(id)} className={`min-h-10 rounded-full border px-4 py-2 text-xs font-medium transition-colors ${p.period === id ? 'border-[#36C39C] bg-[#E4F7EF] text-[#168C68] dark:border-[#36A77E] dark:bg-[#202E27] dark:text-[#8AD8B8]' : 'border-[#EEEAF0] bg-white text-[#6F6A73] dark:border-[#39343D] dark:bg-[#211E25] dark:text-[#B7B0BA]'}`}>{label}</button>)}
    </section>

    <section aria-label="Business summary" className="mt-3 rounded-2xl bg-primary p-4 md:p-5 text-primary-foreground shadow-sm">
      <p className="text-sm font-medium text-primary-foreground/80">Sales · {p.periodName}</p>
      <p className="mt-1.5 text-[1.75rem] font-bold tabular-nums md:text-3xl">{p.money(p.sales)}</p>
      <div className="mt-4 grid grid-cols-2 gap-3 border-t border-primary-foreground/20 pt-4">
        <SummaryBalance to={ok('/parties') ? '/parties' : undefined} search={{ tab: 'receive' }} label="To collect" value={p.money(p.receive)} />
        <SummaryBalance to={ok('/parties') ? '/parties' : undefined} search={{ tab: 'give' }} label="To pay" value={p.money(p.give)} />
      </div>
    </section>

    <section aria-label="Quick actions" className="mt-4">
      <div className="mb-2 flex items-center justify-between"><h2 className="text-base font-semibold text-foreground">What do you want to do?</h2><span className="text-xs text-muted-foreground">Quick actions</span></div>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">{shortcuts.filter(t => ok(t.to)).slice(0, 4).map(t => <ActionTile key={t.label} tile={t} />)}</div>
    </section>

    <section aria-label="Financial summary" className="mt-4">
      <h2 className="mb-2 text-base font-semibold text-foreground">Financial summary</h2>
      <div className="grid grid-cols-2 gap-3">
        <BalanceCard to={ok('/purchases') ? '/purchases' : undefined} value={p.money(p.purchases)} label={`Purchases · ${p.periodName}`} />
        <BalanceCard to={ok('/expenses') ? '/expenses' : undefined} value={p.money(p.expenses)} label={`Expenses · ${p.periodName}`} />
        <BalanceCard to={ok('/cash-bank') ? '/cash-bank' : undefined} value={p.money(p.cashBank)} label="Cash & bank" />
      </div>
    </section>

    <section aria-label="Recent activities" className="mt-4 rounded-2xl border border-[#EEEAF0] bg-white p-4 shadow-sm dark:border-[#39343D] dark:bg-[#211E25]">
      <div className="flex items-center justify-between gap-2"><h2 className="text-base font-semibold text-foreground">Recent activity</h2>{ok('/transactions') && <Link to="/transactions" className="text-sm font-medium text-primary">View all</Link>}</div>
      {recent.length ? <ul className="mt-2 divide-y divide-[#EEEAF0] dark:divide-[#39343D]">{recent.slice(0, 5).map(item => <li key={item.id} className="flex min-h-[64px] min-w-0 items-center gap-3 py-3"><span className="flex size-9 shrink-0 items-center justify-center rounded-full bg-muted text-muted-foreground"><ReceiptText className="size-4" /></span><span className="min-w-0 flex-1"><span className="block truncate text-sm font-medium text-foreground">{item.reference}</span><span className="block text-xs capitalize text-muted-foreground">{item.kind.replaceAll('_', ' ')} · {item.document_date}</span></span><span className="shrink-0 text-sm font-semibold tabular-nums text-foreground">{p.money(item.total)}</span></li>)}</ul> : <p className="py-6 text-center text-sm text-muted-foreground">No confirmed activity recorded yet.</p>}
    </section>

    <section aria-label="More shortcuts" className="mt-4">
      <div className="mb-3 flex items-center justify-between"><h2 className="text-base font-semibold text-foreground">More shortcuts</h2>{ok('/more') && <Link to="/more" className="min-h-11 inline-flex items-center text-sm font-medium text-primary">See all</Link>}</div>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3">{shortcuts.filter(t => ok(t.to)).slice(4).map(t => <ActionTile key={t.label} tile={t} />)}{ok('/reports') && <ActionTile tile={{to:'/reports',label:'View Reports',icon:BarChart3}} />}</div>
    </section>
  </main>;
}
