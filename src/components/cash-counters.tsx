import { useEffect, useState } from 'react';
import Decimal from 'decimal.js';
import { useMutation, useQueryClient } from '@tanstack/react-query';
import { useServerFn } from '@tanstack/react-start';
import { Button } from './ui/button';
import { Input } from './ui/input';
import { CommerceFrame, useCommerce } from './commerce-workspace';
import { recordCounter } from '@/lib/commerce.functions';
import { counterInput } from '@/lib/commerce-schemas';
import { formatNPR } from '@/lib/format';
import {
  NPR_DENOMINATIONS,
  countedTotal,
  hasAnyCount,
  sanitizeCount,
  type DenominationCounts,
} from '@/lib/cash-denominations';
import { canSeeExpectedCash, scopeCashCounterReport } from '@/lib/cash-counter-access';
import { PeriodNotice } from './period-notice';
import { downloadCsv } from '@/lib/download-csv';
import { buildCashClosingCsv } from '@/lib/cash-closing-csv';

type CounterKind = 'open' | 'in' | 'out' | 'close';

const EVENT_LABEL: Record<CounterKind, string> = {
  open: 'Open counter',
  close: 'Close & count cash',
  in: 'Cash in',
  out: 'Cash out',
};

const HISTORY_LABEL: Record<CounterKind, string> = {
  open: 'Counter opened',
  close: 'Counter closed',
  in: 'Cash in',
  out: 'Cash out',
};

const dec = (value: unknown) => new Decimal(Number(value) || 0);

/** Closing difference is counted minus expected, so negative means short and positive means over. */
function Difference({ value }: { value: unknown }) {
  const n = Number(value) || 0;
  if (n === 0) return <span>Balanced</span>;
  return (
    <span className={n < 0 ? 'font-medium text-destructive' : 'font-medium text-amber-600'}>
      {n < 0 ? 'Short' : 'Over'} {formatNPR(Math.abs(n))}
    </span>
  );
}

export function CashCounters({ embedded = false, initialBranch = '' }: { embedded?: boolean; initialBranch?: string }) {
  const w = useCommerce();
  const client = useQueryClient();
  const fn = useServerFn(recordCounter);
  const [branch, setBranch] = useState(initialBranch);
  const [date, setDate] = useState(new Date().toLocaleDateString('en-CA'));
  const [staffFilter, setStaffFilter] = useState('');
  const [reportBranch, setReportBranch] = useState('');
  const [kind, setKind] = useState<CounterKind>('open');
  const [amount, setAmount] = useState('');
  const [counts, setCounts] = useState<DenominationCounts>({});
  const [reference, setReference] = useState('');
  const [status, setStatus] = useState('');
  const [request, setRequest] = useState<ReturnType<typeof counterInput.parse> | null>(null);

  const data = w.commerce.data;
  const branches = w.access.data?.branches.filter((b) => b.is_active) ?? [];
  const selectedBranch = branch || branches[0]?.id || '';
  const selectedPeriod =
    data?.periods.find((p) => p.status === 'open' && date >= p.start_date && date <= p.end_date)?.id || '';
  const events = data?.counters ?? [];
  const own = events.find(
    (e) =>
      e.kind === 'open' &&
      e.branch_id === selectedBranch &&
      !events.some((c) => c.session_id === e.session_id && c.kind === 'close'),
  );
  const manager = !!data?.counterAccess?.canManage || ['owner', 'admin', 'accountant'].includes(data?.role ?? '');
  const cashier = !manager && !!data?.counterAccess?.isCashier;
  const canWrite = !!data?.counterAccess?.canWrite || ['owner', 'admin', 'accountant'].includes(data?.role ?? '') || cashier;
  // Staff count blind: no expected figure while a counter is open. The close result (expected and
  // difference) still appears in the history once they submit.
  const showExpected = canSeeExpectedCash(data?.role) || manager;

  // Preview only; the server recomputes expected cash when the counter is closed.
  const expected = own
    ? events
        .filter((e) => e.session_id === own.session_id)
        .reduce(
          (sum, e) =>
            sum.plus(['open', 'in'].includes(e.kind) ? dec(e.amount) : e.kind === 'out' ? dec(e.amount).neg() : 0),
          new Decimal(0),
        )
        .plus(
          (data?.payments ?? [])
            .filter((p) => p.session_id === own.session_id && p.method === 'cash')
            .reduce((sum, p) => sum.plus(p.direction === 'in' ? dec(p.amount) : dec(p.amount).neg()), new Decimal(0)),
        )
    : null;

  const staffName = (actorId: string | null | undefined) => {
    if (!actorId) return 'Unknown staff';
    const member = (w.access.data?.members ?? []).find((item) => item.user_id === actorId);
    const profile = Array.isArray(member?.profiles) ? member.profiles[0] : member?.profiles;
    return profile?.full_name || (actorId === data?.userId ? 'You' : 'Staff member');
  };
  const staffOptions = [...new Set(events.filter((event) => event.event_date === date).map((event) => event.actor_id).filter((id): id is string => !!id))]
    .map((id) => ({ id, name: staffName(id) }));

  const dailySessions = events
    .filter((event) => event.kind === 'open' && event.event_date === date)
    .map((opening) => {
      const sessionEvents = events.filter((event) => event.session_id === opening.session_id);
      const sessionPayments = (data?.payments ?? []).filter(
        (payment) => payment.session_id === opening.session_id && payment.method === 'cash',
      );
      const cashIn = sessionEvents.filter((event) => event.kind === 'in').reduce((sum, event) => sum.plus(event.amount), new Decimal(0));
      const cashOut = sessionEvents.filter((event) => event.kind === 'out').reduce((sum, event) => sum.plus(event.amount), new Decimal(0));
      const receipts = sessionPayments.filter((payment) => payment.direction === 'in').reduce((sum, payment) => sum.plus(payment.amount), new Decimal(0));
      const refunds = sessionPayments.filter((payment) => payment.direction === 'out').reduce((sum, payment) => sum.plus(payment.amount), new Decimal(0));
      const closing = sessionEvents.find((event) => event.kind === 'close');
      const calculatedExpected = dec(opening.amount).plus(cashIn).minus(cashOut).plus(receipts).minus(refunds);
      const expectedClosing = closing ? dec(closing.expected) : calculatedExpected;
      const closingActor = closing?.actor_id;
      return {
        id: opening.session_id,
        openedById: opening.actor_id,
        closedById: closingActor ?? null,
        openedBy: staffName(opening.actor_id),
        closedBy: closingActor ? staffName(closingActor) : null,
        branchId: opening.branch_id,
        branch: w.access.data?.branches.find((item) => item.id === opening.branch_id)?.name ?? 'Branch',
        opening: dec(opening.amount),
        cashIn,
        cashOut,
        receipts,
        refunds,
        expected: expectedClosing,
        actual: closing ? dec(closing.amount) : null,
        difference: closing ? dec(closing.difference) : null,
        closed: !!closing,
      };
    });

  const reportSessions = scopeCashCounterReport(dailySessions, data?.role, data?.jobTitle, data?.userId ?? '', cashier, manager);
  const visibleDailySessions = reportSessions.filter((session) =>
    (!cashier || !session.closed || session.openedById === data?.userId) &&
    (!staffFilter || session.openedById === staffFilter || session.closedById === staffFilter) &&
    (!reportBranch || session.branchId === reportBranch),
  );
  const dailyTotals = visibleDailySessions.reduce(
    (totals, session) => ({
      opening: totals.opening.plus(session.opening),
      receipts: totals.receipts.plus(session.receipts),
      refunds: totals.refunds.plus(session.refunds),
      cashIn: totals.cashIn.plus(session.cashIn),
      cashOut: totals.cashOut.plus(session.cashOut),
      expected: totals.expected.plus(session.expected),
      actual: session.actual === null ? totals.actual : totals.actual.plus(session.actual),
      difference: session.difference === null ? totals.difference : totals.difference.plus(session.difference),
      open: totals.open + (session.closed ? 0 : 1),
      closed: totals.closed + (session.closed ? 1 : 0),
    }),
    { opening: new Decimal(0), receipts: new Decimal(0), refunds: new Decimal(0), cashIn: new Decimal(0), cashOut: new Decimal(0), expected: new Decimal(0), actual: new Decimal(0), difference: new Decimal(0), open: 0, closed: 0 },
  );

  const countable = kind === 'open' || kind === 'close';
  const hasCounts = hasAnyCount(counts);

  useEffect(() => {
    setKind(own ? 'close' : 'open');
  }, [own?.session_id]);

  useEffect(() => {
    setRequest(null);
    setBranch(initialBranch);
    setAmount('');
    setCounts({});
    setStatus('');
  }, [w.businessId, initialBranch]);

  const mutation = useMutation({
    mutationFn: (r: ReturnType<typeof counterInput.parse>) => fn({ data: r }),
    onSuccess: async () => {
      setRequest(null);
      setAmount('');
      setCounts({});
      setReference('');
      setStatus('Counter event confirmed.');
      await client.invalidateQueries();
    },
    onError: (e) => setStatus(e.message),
  });

  function setCount(denomination: number, raw: string) {
    const next = { ...counts, [denomination]: sanitizeCount(raw) };
    setCounts(next);
    setAmount(hasAnyCount(next) ? countedTotal(next).toFixed(2) : '');
  }

  function clearCount() {
    setCounts({});
    setAmount('');
  }

  function changeKind(next: CounterKind) {
    setKind(next);
    if (hasCounts) clearCount();
  }

  function submit() {
    try {
      const r = counterInput.parse({
        id: crypto.randomUUID(),
        sessionId: kind === 'open' ? crypto.randomUUID() : own?.session_id,
        businessId: w.businessId,
        branchId: kind === 'open' ? selectedBranch : own?.branch_id,
        periodId: selectedPeriod,
        date,
        kind,
        amount: Number(amount),
        reference,
      });
      setRequest(r);
      mutation.mutate(r);
    } catch (e) {
      setStatus(e instanceof Error ? e.message : 'Check counter details.');
    }
  }

  const content = (
    <>
      <section className="cash-counter-section border-b py-7">
        <h2 className="brand text-xl">Shared branch counter</h2>
        <p className="mt-3 text-sm text-muted-foreground">
          {own ? `Open · ${w.access.data?.branches.find((b) => b.id === own.branch_id)?.name}` : 'No open counter'}
        </p>
        {showExpected ? (
          <div className="mt-4">
            <p className="text-xs text-muted-foreground">Expected cash in drawer</p>
            <p className="text-3xl font-semibold tabular-nums">
              {expected === null ? '—' : formatNPR(expected.toString())}
            </p>
          </div>
        ) : own ? (
          <p className="mt-4 text-sm text-muted-foreground">
            {manager ? "Count the branch cash and complete the closing reconciliation below." : "The shared branch counter is open. A manager will complete the day closing."}
          </p>
        ) : null}
        {canWrite && (!own || manager) && (
          <form
            className="cash-counter-form mt-6 grid gap-4 sm:grid-cols-2 xl:grid-cols-3"
            onSubmit={(e) => {
              e.preventDefault();
              if (request) mutation.mutate(request);
              else if (window.confirm(`Confirm counter ${kind}?`)) submit();
            }}
          >
            <label className="text-sm">
              Event
              <select
                aria-label="Counter event"
                disabled={!!request}
                className="mt-2 h-10 w-full rounded-md border bg-card px-3"
                value={kind}
                onChange={(e) => changeKind(e.target.value as CounterKind)}
              >
                {(own ? (manager ? ['close', 'in', 'out'] : ['close']) : ['open']).map((k) => (
                  <option key={k} value={k}>
                    {EVENT_LABEL[k as CounterKind]}
                  </option>
                ))}
              </select>
            </label>
            <label className="text-sm">
              Branch
              <select
                aria-label="Counter branch"
                disabled={!!request || !!own}
                className="mt-2 h-10 w-full rounded-md border bg-card px-3"
                value={own?.branch_id || selectedBranch}
                onChange={(e) => setBranch(e.target.value)}
              >
                {branches.map((b) => (
                  <option key={b.id} value={b.id}>
                    {b.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="text-sm">
              Date
              <Input type="date" disabled={!!request} value={date} onChange={(e) => setDate(e.target.value)} />
            </label>
            {countable && (
              <fieldset className="cash-counter-denominations sm:col-span-2 xl:col-span-3" disabled={!!request}>
                <legend className="text-sm font-medium">Count notes and coins</legend>
                <div className="mt-3 grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-5">
                  {NPR_DENOMINATIONS.map((d) => (
                    <label key={d} className="text-sm">
                      Rs. {d.toLocaleString('en-IN')}
                      <Input
                        aria-label={`Rs ${d} count`}
                        inputMode="numeric"
                        autoComplete="off"
                        placeholder="0"
                        value={counts[d] ?? ''}
                        onChange={(e) => setCount(d, e.target.value)}
                      />
                      <span className="mt-1 block text-xs tabular-nums text-muted-foreground">
                        {formatNPR(d * (Number(counts[d]) || 0))}
                      </span>
                    </label>
                  ))}
                </div>
                <div className="mt-3 flex flex-wrap items-center justify-between gap-3 text-sm">
                  <p>
                    Total counted <span className="font-semibold tabular-nums">{formatNPR(countedTotal(counts))}</span>
                  </p>
                  {hasCounts && (
                    <Button type="button" variant="outline" size="sm" onClick={clearCount}>
                      Clear count
                    </Button>
                  )}
                </div>
              </fieldset>
            )}
            <label className="text-sm">
              {kind === 'close' ? 'Counted closing cash' : 'Amount'}
              <Input
                aria-label="Counter amount"
                required
                type="number"
                inputMode="decimal"
                min="0"
                step="0.01"
                readOnly={hasCounts}
                disabled={!!request}
                value={amount}
                onChange={(e) => setAmount(e.target.value)}
              />
            </label>
            {kind === 'close' && own && amount !== '' && Number.isFinite(Number(amount)) && (
              <section aria-label="Closing cash summary" className="cash-counter-reconciliation sm:col-span-2 xl:col-span-3 rounded-lg border bg-card p-4">
                <h3 className="text-sm font-semibold">Closing reconciliation</h3>
                <div className="mt-3 grid grid-cols-2 gap-3 sm:grid-cols-3">
                  {showExpected && expected !== null ? (
                    <>
                      <div>
                        <p className="text-xs text-muted-foreground">Expected cash</p>
                        <p className="mt-1 font-semibold tabular-nums">{formatNPR(expected.toString())}</p>
                      </div>
                      <div>
                        <p className="text-xs text-muted-foreground">Actual cash counted</p>
                        <p className="mt-1 font-semibold tabular-nums">{formatNPR(amount)}</p>
                      </div>
                      <div>
                        <p className="text-xs text-muted-foreground">Difference</p>
                        <p className="mt-1 font-semibold tabular-nums">
                          <Difference value={dec(amount).minus(expected).toString()} />
                        </p>
                      </div>
                    </>
                  ) : (
                    <div className="col-span-2 sm:col-span-3">
                      <p className="text-sm">Your closing count is recorded. Expected cash and any difference will be available after submission.</p>
                      <p className="mt-1 text-xs text-muted-foreground">Blind count protects the accuracy of the drawer handover.</p>
                    </div>
                  )}
                </div>
              </section>
            )}
            <label className="text-sm">
              Reference / reason
              <Input
                required
                maxLength={200}
                disabled={!!request}
                value={reference}
                onChange={(e) => setReference(e.target.value)}
              />
            </label>
            <Button className="w-fit" disabled={mutation.isPending || !selectedPeriod}>
              {request ? 'Retry same event' : 'Confirm counter event'}
            </Button>
            {!!data && !selectedPeriod && (
              <div className="sm:col-span-2 xl:col-span-3">
                <PeriodNotice businessId={w.businessId} date={date} />
              </div>
            )}
          </form>
        )}
      </section>
      <section className="border-b py-7">
        <div className="cash-counter-report-heading flex flex-wrap items-end justify-between gap-3">
          <div>
            <h2 className="brand text-xl">Daily cash closing report</h2>
            <p className="mt-1 text-sm text-muted-foreground">Cash activity by counter session, using confirmed counter events and cash payments only.</p>
          </div>
          <div className="flex flex-wrap gap-3">
            <label className="text-sm">Report date
              <Input aria-label="Cash closing report date" type="date" value={date} onChange={(e) => setDate(e.target.value)} />
            </label>
            {!cashier && <label className="text-sm">Staff member
              <select aria-label="Filter closing report by staff" className="mt-2 h-10 min-w-44 rounded-md border bg-card px-3" value={staffFilter} onChange={(e) => setStaffFilter(e.target.value)}>
                <option value="">All staff</option>
                {staffOptions.map((staff) => <option key={staff.id} value={staff.id}>{staff.name}</option>)}
              </select>
            </label>}
            <label className="text-sm">Branch
              <select aria-label="Filter closing report by branch" className="mt-2 h-10 min-w-44 rounded-md border bg-card px-3" value={reportBranch} onChange={(e) => setReportBranch(e.target.value)}>
                <option value="">All branches</option>
                {branches.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
              </select>
            </label>
            {!cashier && <Button type="button" variant="outline" className="h-10 self-end" onClick={() => downloadCsv(`sutra-cash-closing-${date}.csv`, buildCashClosingCsv(visibleDailySessions.map((session) => ({
              date,
              branch: session.branch,
              status: session.closed ? 'Closed' : 'Open',
              openedBy: session.openedBy,
              closedBy: session.closedBy ?? '',
              opening: session.opening.toFixed(2),
              receipts: session.receipts.toFixed(2),
              refunds: session.refunds.toFixed(2),
              cashIn: session.cashIn.toFixed(2),
              cashOut: session.cashOut.toFixed(2),
              expected: session.expected.toFixed(2),
              actual: session.actual?.toFixed(2) ?? '',
              difference: session.difference?.toFixed(2) ?? '',
            })), {
              date,
              sessions: visibleDailySessions.length,
              open: dailyTotals.open,
              closed: dailyTotals.closed,
              opening: dailyTotals.opening.toFixed(2),
              receipts: dailyTotals.receipts.toFixed(2),
              refunds: dailyTotals.refunds.toFixed(2),
              cashIn: dailyTotals.cashIn.toFixed(2),
              cashOut: dailyTotals.cashOut.toFixed(2),
              expected: dailyTotals.expected.toFixed(2),
              actual: dailyTotals.actual.toFixed(2),
              difference: dailyTotals.difference.toFixed(2),
            }))}>
              Export CSV
            </Button>}
          </div>
        </div>
        {cashier ? (
          <p className="py-6 text-sm text-muted-foreground">The shared branch closing report and cash reconciliation are manager-controlled. Ask your manager for the final closing report.</p>
        ) : !visibleDailySessions.length ? (
          <p className="py-6 text-sm text-muted-foreground">{dailySessions.length ? 'No sessions match the selected filters.' : 'No counter sessions opened on this date.'}</p>
        ) : (
          <>
            <div role="region" aria-label="Daily cash closing totals" className="cash-counter-summary mt-4 grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-5">
              <div className="rounded-lg border bg-card p-3"><p className="text-xs text-muted-foreground">Sessions</p><p className="mt-1 text-xl font-semibold tabular-nums">{visibleDailySessions.length}</p></div>
              <div className="rounded-lg border bg-card p-3"><p className="text-xs text-muted-foreground">Open / closed</p><p className="mt-1 text-xl font-semibold tabular-nums">{dailyTotals.open} / {dailyTotals.closed}</p></div>
              <div className="rounded-lg border bg-card p-3"><p className="text-xs text-muted-foreground">Expected closing total</p><p className="mt-1 font-semibold tabular-nums">{formatNPR(dailyTotals.expected.toString())}</p></div>
              <div className="rounded-lg border bg-card p-3"><p className="text-xs text-muted-foreground">Actual counted (closed)</p><p className="mt-1 font-semibold tabular-nums">{formatNPR(dailyTotals.actual.toString())}</p></div>
              <div className="rounded-lg border bg-card p-3"><p className="text-xs text-muted-foreground">Difference (closed)</p><p className="mt-1 font-semibold tabular-nums"><Difference value={dailyTotals.difference.toString()} /></p></div>
            </div>
            <div className="mt-4 space-y-4">
            {visibleDailySessions.map((session) => (
              <article key={session.id} className="cash-counter-session rounded-xl border bg-card p-4">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    <p className="font-semibold">{session.branch}</p>
                    <p className="mt-1 text-xs text-muted-foreground">Opened by {session.openedBy}{session.closedBy ? ` · Closed by ${session.closedBy}` : ''}</p>
                  </div>
                  <span className="text-xs text-muted-foreground">{session.closed ? 'Closed' : 'Open'}</span>
                </div>
                <div className="mt-4 grid grid-cols-2 gap-x-4 gap-y-3 sm:grid-cols-3 lg:grid-cols-4">
                  {([
                    ['Opening cash', session.opening],
                    ['Cash sales / receipts', session.receipts],
                    ['Refunds paid', session.refunds],
                    ['Cash in', session.cashIn],
                    ['Cash out', session.cashOut],
                    ['Expected closing', session.expected],
                    ...(session.actual ? [['Actual counted', session.actual] as [string, Decimal]] : []),
                  ] satisfies Array<[string, Decimal]>).map(([label, value]) => (
                    <div key={label}>
                      <p className="text-xs text-muted-foreground">{label}</p>
                      <p className="mt-1 font-semibold tabular-nums">{formatNPR(value.toString())}</p>
                    </div>
                  ))}
                  {session.closed && session.difference !== null && (
                    <div>
                      <p className="text-xs text-muted-foreground">Difference</p>
                      <p className="mt-1 font-semibold tabular-nums"><Difference value={session.difference.toString()} /></p>
                    </div>
                  )}
                </div>
              </article>
            ))}
            </div>
          </>
        )}
      </section>
      <section className="py-7">
        <h2 className="brand mb-5 text-xl">Counter history</h2>
        {!events.length ? (
          <p className="py-8 text-sm text-muted-foreground">No counter events yet.</p>
        ) : (
          <div className="divide-y">
            {events.map((e) => (
              <article key={e.id} className="cash-counter-history-row flex flex-wrap justify-between gap-3 py-4 text-sm">
                <div>
                  <p className="font-medium">
                    {HISTORY_LABEL[e.kind as CounterKind] ?? e.kind} · {e.reference}
                  </p>
                  <p className="mt-1 text-xs text-muted-foreground">
                    {e.event_date} · {w.access.data?.branches.find((b) => b.id === e.branch_id)?.name}
                    {' · '}{(() => {
                      const member = (w.access.data?.members ?? []).find((item) => item.user_id === e.actor_id);
                      const profile = Array.isArray(member?.profiles) ? member.profiles[0] : member?.profiles;
                      return profile?.full_name || (e.actor_id === data?.userId ? 'You' : 'Staff member');
                    })()}
                  </p>
                </div>
                <div className="text-right">
                  <p className="tabular-nums">{formatNPR(e.amount)}</p>
                  {e.kind === 'close' && (
                    <p className="mt-1 text-xs text-muted-foreground">
                      Expected {formatNPR(e.expected)} · <Difference value={e.difference} />
                    </p>
                  )}
                </div>
              </article>
            ))}
          </div>
        )}
      </section>
      {status && (
        <p role="status" className="mt-5 border-l-2 border-primary pl-3 text-sm">
          {status}
        </p>
      )}
    </>
  );

  return embedded ? (
    <div className="w-full">{content}</div>
  ) : (
    <CommerceFrame w={w} title="Cash counters" active="/cash-counters">{content}</CommerceFrame>
  );
}
