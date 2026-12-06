import { Link, getRouteApi } from '@tanstack/react-router';
import { BarChart3, BookOpen, Banknote, CalendarDays, ChevronRight, Landmark, Package, Receipt, Scale, ShoppingBag, Tag, UserRound, Users, Wallet, type LucideIcon } from 'lucide-react';
import type { ReportInput } from '@/lib/accounting';
import { ReportRangeFilters } from './report-range-filters';
import { reportToday } from '@/lib/report-filters';
import { useSuspenseQuery, useQuery } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { businessQuery } from '@/lib/inventory-queries';
import { getAccountingReport } from '@/lib/accounting.functions';

const route = getRouteApi('/_authenticated/reports');

type Item = {
  label: string;
  description: string;
  icon: LucideIcon;
  view?: ReportInput['view'];
  to?: '/transactions';
};

const groups: { title: string; description: string; items: Item[] }[] = [
  {
    title: 'Transactions & Financial Reports',
    description: 'Review the combined register, daily cash movement, returns and financial position.',
    items: [
      { label: 'Profit and Loss Report', description: 'Shows profit only when stock costing and expense evidence reconcile; otherwise the report explains what is missing.', icon: BarChart3, view: 'profit' },
      { label: 'All Transactions Report', description: 'Combined list of confirmed sales, purchases, returns and recorded payments.', icon: Banknote, to: '/transactions' },
      { label: 'Day Book Report', description: 'Daily sales, purchases, returns, payments, other income and posted expenses.', icon: CalendarDays, view: 'daybook' },
      { label: 'Purchase Report', description: 'Confirmed supplier bills, with purchase returns shown as deductions.', icon: ShoppingBag, view: 'purchases' },
      { label: 'Purchase Return Report', description: 'Only confirmed purchase-return documents for the selected dates and branch.', icon: Receipt, view: 'purchase_returns' },
      { label: 'Sales Return Report', description: 'Only confirmed sales-return documents for the selected dates and branch.', icon: Receipt, view: 'sales_returns' },
    ],
  },
  {
    title: 'Sales & Purchases',
    description: 'See what was sold, bought, returned and collected each day.',
    items: [
      { label: 'Sales Summary', description: 'Total billed, discounts, returns and net sales.', icon: Tag, view: 'sales' },
      { label: 'Purchase Summary', description: 'Supplier purchases, purchase returns and purchase totals.', icon: ShoppingBag, view: 'purchases' },
      { label: 'Discount Report', description: 'Sales and purchase discounts by item, party and staff member.', icon: Tag, view: 'discounts' },
      { label: 'Income & Expense Summary', description: 'Category-wise income and expenses with transaction counts.', icon: Wallet, view: 'income_expense' },
      { label: 'Tax Purchase Report', description: 'Supplier bills, purchase returns and recorded input tax.', icon: Receipt, view: 'purchase_tax' },
      { label: 'Day Book · Daily Activity', description: 'A day-by-day list of bills, money received, money paid and expenses.', icon: CalendarDays, view: 'daybook' },
      { label: 'All Transactions', description: 'Browse the complete transaction register.', icon: Banknote, to: '/transactions' },
      { label: 'Business Profit', description: 'Shows profit only after stock costs and expenses are verified. No estimated profit is shown.', icon: BarChart3, view: 'profit' },
    ],
  },
  {
    title: 'Customers & Suppliers',
    description: 'See who owes the business and who the business needs to pay.',
    items: [
      { label: 'Customer / Supplier Statement', description: 'See bills, payments, returns and the running balance for one party.', icon: Users, view: 'statement' },
      { label: 'Who Owes Whom', description: 'See customer dues and supplier dues in one place.', icon: Receipt, view: 'outstanding' },
      { label: 'Customer Dues', description: 'Money customers still need to pay.', icon: Receipt, view: 'receivables' },
      { label: 'Supplier Dues', description: 'Money the business still needs to pay suppliers.', icon: Receipt, view: 'payables' },
    ],
  },
  {
    title: 'Stock & Products',
    description: 'Understand stock coming in, stock going out and what is available.',
    items: [
      { label: 'Stock In / Out', description: 'See each stock receipt, sale, return, adjustment and transfer.', icon: Package, view: 'stock' },
      { label: 'Item List Report', description: 'Configurable catalogue and stock report. Inventory value is shown only when the cost ledger reconciles to stock quantity.', icon: Package, view: 'itemlist' },
      { label: 'Item Detail', description: 'Review one SKU’s stock movement and confirmed invoice-line history.', icon: Package, view: 'itemdetail' },
      { label: 'Available Stock & Low Stock', description: 'See current quantities, reorder levels and products needing replenishment.', icon: Package, view: 'lowstock' },
      { label: 'Size-wise Sales', description: 'Compare quantities sold and returned by product size.', icon: Package, view: 'sizes' },
      { label: 'Costing & Stock Cost Check', description: 'Review synced purchase prices, indicative stock cost and products needing a price check. Not an accounting valuation.', icon: Scale, view: 'costing' },
      { label: 'Stock Value', description: 'Stock value will appear after opening quantities and costs are reconciled.', icon: Scale, view: 'valuation' },
    ],
  },
  {
    title: 'Expenses & Cash Movement',
    description: 'Understand recorded business expenses and where money moved.',
    items: [
      { label: 'Business Expenses', description: 'Review expenses recorded for the selected dates.', icon: Wallet, view: 'expenses' },
      { label: 'Money In & Out', description: 'Track money received and paid through cash, bank and digital wallets.', icon: BarChart3, view: 'cashflow' },
      { label: 'Cash & Bank Ledger', description: 'See account postings, opening balances and running balances.', icon: Landmark, view: 'cashbook' },
      { label: 'Cash in Hand Statement', description: 'See cash received, cash paid and the running cash balance.', icon: Wallet, view: 'cash' },
      { label: 'Bank & Wallet Statement', description: 'Review bank, QR and wallet receipts, payments and balances.', icon: Landmark, view: 'bank' },
      { label: 'VAT Summary', description: 'Review recorded VAT amounts; this is not a tax filing.', icon: Receipt, view: 'vat' },
    ],
  },
  {
    title: 'Staff & Business Position',
    description: 'See team activity and the recorded cash and bank position.',
    items: [
      { label: 'Team Sales & Collections', description: 'Compare bills handled, sales recorded and payments collected by each employee.', icon: UserRound, view: 'staff' },
      { label: 'Cash Balance', description: 'See cash received, cash paid and recorded cash balance.', icon: Wallet, view: 'cash' },
      { label: 'Bank & QR Balance', description: 'See bank, QR and digital wallet movements.', icon: Landmark, view: 'bank' },
      { label: 'Business Position', description: 'A snapshot of recorded balances and business activity.', icon: Scale, view: 'balance' },
      { label: 'Accounting Check', description: 'Check that journal debits and credits balance.', icon: BookOpen, view: 'trial' },
      { label: 'General Ledger', description: 'Review debit, credit and running balances by account.', icon: BookOpen, view: 'ledger' },
    ],
  },
];

function ReportCard({ item }: { item: Item }) {
  const search = route.useSearch();
  const cls = 'report-link-card reports-hub-card group flex min-h-[6rem] items-start gap-3 rounded-xl border bg-card px-4 py-4 text-sm shadow-sm transition-colors hover:border-primary/40 hover:bg-secondary/30 focus-visible:outline focus-visible:outline-2 focus-visible:outline-ring';
  const inner = (
    <>
      <item.icon className="mt-0.5 size-5 shrink-0 text-muted-foreground" />
      <span className="min-w-0 flex-1">
        <span className="block font-semibold text-foreground">{item.label}</span>
        <span className="mt-1 block text-xs leading-5 text-muted-foreground">{item.description}</span>
      </span>
      <ChevronRight className="mt-0.5 size-5 shrink-0 text-muted-foreground transition-transform group-hover:translate-x-0.5" />
    </>
  );
  return item.to ? (
    <Link to={item.to} search={search} className={cls}>{inner}</Link>
  ) : (
    <Link to="/accounting" search={{ ...search, view: item.view }} className={cls}>{inner}</Link>
  );
}

export function ReportsHub() {
  const search = route.useSearch();
  const navigate = route.useNavigate();
  const { data: businesses } = useSuspenseQuery(businessQuery);
  const business = businesses.find(b => b.id === search.business)?.id ?? businesses[0]?.id;
  const load = useServerFn(getAccountingReport);
  const branches = useQuery({
    queryKey: ['report-branches', business],
    queryFn: () => load({ data: { businessId: business ?? '', view: 'accounts', from: '2000-01-01', to: reportToday(), account: 'all', page: 1, export: false } }),
    enabled: !!business,
  });

  return (
    <main className="reports-hub mx-auto w-full max-w-[1440px] px-4 py-5 sm:px-6 md:py-7 lg:px-8">
      <header className="reports-heading reports-hub-header flex flex-wrap items-center justify-between gap-3 rounded-xl border bg-card px-4 py-4 shadow-sm sm:px-5">
        <div>
          <p className="text-[11px] font-semibold tracking-[.12em] text-primary">BIZSATHI BY AURALUXE</p>
          <h1 className="mt-1 text-2xl font-bold tracking-tight">Reports</h1>
          <p className="mt-1 text-sm text-muted-foreground">Business reports, statements and operational summaries</p>
        </div>
        <span className="rounded-full bg-primary/10 px-3 py-1.5 text-xs font-semibold text-primary">Reports centre</span>
      </header>
      <section aria-label="Report guide" className="reports-guide mt-4 rounded-xl border bg-card p-4 shadow-sm">
        <h2 className="text-sm font-semibold">Quick guide · read reports with confidence</h2>
        <div className="mt-3 grid gap-3 text-xs leading-5 text-muted-foreground sm:grid-cols-2 lg:grid-cols-4">
          <p><strong className="text-foreground">Sales</strong><br/>Value of confirmed bills, less sales returns. It is not the same as money collected.</p>
          <p><strong className="text-foreground">Money collected</strong><br/>Payments actually received by cash, bank, QR or other methods.</p>
          <p><strong className="text-foreground">Stock value</strong><br/>Cost value of goods still on hand, not their selling price.</p>
          <p><strong className="text-foreground">Profit</strong><br/>Sales after discounts and returns, less the cost of goods sold and business expenses.</p>
        </div>
        <p className="mt-3 text-xs text-muted-foreground">Reports use confirmed records. Where opening balances or product costs are not verified, BizSathi will show a warning instead of guessing.</p>
      </section>
      <div className="reports-filters reports-hub-filters mt-4 grid grid-cols-1 gap-4 rounded-xl border bg-card p-4 shadow-sm sm:grid-cols-2 lg:grid-cols-4">
        <ReportRangeFilters
          branch={search.branch ?? 'all'}
          from={search.from ?? '2000-01-01'}
          to={search.to ?? reportToday()}
          branches={branches.data?.branches ?? []}
          onChange={next => { void navigate({ search: prev => ({ ...prev, ...next, business }), replace: true }); }}
        />
      </div>
      {groups.map(group => (
        <section className="report-group reports-hub-group mt-7" key={group.title}>
          <div className="reports-hub-group-heading mb-3">
            <h2 className="text-base font-semibold tracking-tight text-foreground">{group.title}</h2>
            <p className="mt-1 text-xs text-muted-foreground">{group.description}</p>
          </div>
          <ul className="report-card-grid grid grid-cols-1 gap-3 sm:grid-cols-2 xl:grid-cols-3">
            {group.items.map(item => <li key={item.label}><ReportCard item={item} /></li>)}
          </ul>
        </section>
      ))}
    </main>
  );
}
