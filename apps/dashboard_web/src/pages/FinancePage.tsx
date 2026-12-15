import { useQuery, useQueryClient } from '@tanstack/react-query';
import {
  ArrowRight,
  Building2,
  CalendarClock,
  Check,
  CheckCircle2,
  Clock,
  Copy,
  Download,
  FileText,
  Hourglass,
  Printer,
  Receipt,
  ShieldCheck,
  Users,
  Wallet,
  X,
  Zap,
} from 'lucide-react';
import { useEffect, useMemo, useRef, useState } from 'react';
import { useNavigate, useParams, useSearchParams } from 'react-router-dom';
import {
  ApiError,
  type DashboardLedgerItemDto,
  type UpiApp,
} from '../api/types';
import { KpiTile } from '../components/KpiTile';
import { MemberAvatar } from '../components/MemberAvatar';
import { Modal } from '../components/Modal';
import { PageHeader } from '../components/PageHeader';
import { ProductThumbnail } from '../components/ProductThumbnail';
import { StatusChip } from '../components/StatusChip';
import { useApp } from '../context/AppContext';
import { memberPayouts, totalOutstandingPaise } from '../domain/payouts';
import { formatPaiseInr } from '../domain/money';
import { daysLeftLabel, formatDeadline } from '../domain/orderView';
import { getTranslations } from '../i18n/translations';

function WaterfallRow({
  label,
  paise,
  maxPaise,
  barColor,
}: {
  label: string;
  paise: number;
  maxPaise: number;
  barColor: string;
}) {
  const pct = maxPaise <= 0 ? 0 : Math.max(0, Math.min(100, Math.round((paise * 100) / maxPaise)));
  return (
    <div className="flex flex-wrap items-center gap-3 py-1.5">
      <div className="w-48 text-sm font-medium">{label}</div>
      <div className="k-progress k-progress-lg min-w-[120px] flex-1" style={{ backgroundColor: 'var(--primary-50)' }}>
        <span style={{ width: `${pct}%`, backgroundColor: barColor }} />
      </div>
      <div className="font-display w-28 text-right text-sm font-bold">{formatPaiseInr(paise)}</div>
    </div>
  );
}

function downloadCsv(filename: string, lines: string[]) {
  const blob = new Blob([lines.join('\n')], { type: 'text/csv;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  a.click();
  URL.revokeObjectURL(url);
}

function resolveUpiBrand(provider: string): { label: string; letter: string; accent: string } {
  const p = provider.toLowerCase();
  if (p.includes('phonepe')) {
    return { label: 'PhonePe', letter: 'P', accent: '#5F259F' };
  }
  if (p.includes('paytm')) {
    return { label: 'Paytm', letter: 'P', accent: '#00BAF2' };
  }
  if (p.includes('gpay') || p.includes('google')) {
    return { label: 'GPay', letter: 'G', accent: '#1A73E8' };
  }
  return { label: provider.replace('SIMULATED_', 'Simulated '), letter: 'U', accent: '#0F6E55' };
}

type TxnStatusFilter = 'all' | 'done' | 'other';

interface UpiTarget {
  memberId?: string;
  label: string;
  upiHint: string;
  amountPaise: number;
}

const UPI_APPS: Array<{ id: UpiApp; label: string; accent: string }> = [
  { id: 'GPay', label: 'GPay', accent: '#1A73E8' },
  { id: 'PhonePe', label: 'PhonePe', accent: '#5F259F' },
  { id: 'Paytm', label: 'Paytm', accent: '#00BAF2' },
];

export function FinancePage() {
  const { ledgerId } = useParams<{ ledgerId?: string }>();
  const [searchParams, setSearchParams] = useSearchParams();
  const { api, locale, session, isOnline } = useApp();
  const t = getTranslations(locale);
  const navigate = useNavigate();
  const queryClient = useQueryClient();

  const [verifying, setVerifying] = useState(false);
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [txnSearch, setTxnSearch] = useState('');
  const [txnStatus, setTxnStatus] = useState<TxnStatusFilter>('all');
  const [selectedMemberIds, setSelectedMemberIds] = useState<string[]>([]);

  // Docked Pay via UPI drawer state
  const [upiTarget, setUpiTarget] = useState<UpiTarget | null>(null);
  const [upiDismissed, setUpiDismissed] = useState(false);
  const [upiApp, setUpiApp] = useState<UpiApp>('GPay');
  const [payBusy, setPayBusy] = useState(false);
  const [payError, setPayError] = useState<string | null>(null);
  const [paySuccess, setPaySuccess] = useState<{
    label: string;
    amountPaise: number;
    ref: string;
    app: UpiApp;
    paidAt: string;
  } | null>(null);

  // Receipt modal state
  const [receiptTxn, setReceiptTxn] = useState<{
    memberName: string;
    orderName: string;
    amountPaise: number;
    ref: string;
    provider: string;
  } | null>(null);

  const { data, isLoading, error } = useQuery({
    queryKey: ['dashboard-ledgers'],
    queryFn: () => api.getLedgers(),
    enabled: Boolean(session),
  });

  const item: DashboardLedgerItemDto | null = data
    ? ledgerId
      ? (data.items.find((l) => l.ledger_id === ledgerId) ?? data.items[0] ?? null)
      : (data.items[0] ?? null)
    : null;

  const { data: members = [] } = useQuery({
    queryKey: ['dashboard-members'],
    queryFn: () => api.getMembers(),
    enabled: Boolean(session),
  });
  const { data: orders = [] } = useQuery({
    queryKey: ['dashboard-orders'],
    queryFn: () => api.getOrders(),
    enabled: Boolean(session),
  });
  const { data: summary } = useQuery({
    queryKey: ['dashboard-summary'],
    queryFn: () => api.getSummary(),
    enabled: Boolean(session),
  });
  const { data: orderLedger } = useQuery({
    queryKey: ['order-ledger', item?.order_id],
    queryFn: async () => {
      try {
        return await api.getOrderLedger(item!.order_id);
      } catch {
        return null;
      }
    },
    enabled: Boolean(session && item),
  });

  const memberById = useMemo(() => new Map(members.map((m) => [m.id, m])), [members]);
  const order = orders.find((o) => o.id === item?.order_id);

  const lines = useMemo(() => orderLedger?.lines.filter((l) => l.member_id) ?? [], [orderLedger]);

  const payouts = useMemo(() => memberPayouts(lines, item?.payout_batch?.txns ?? []), [lines, item]);

  const allTxns = useMemo(
    () =>
      (data?.items ?? []).flatMap((l) =>
        (l.payout_batch?.txns ?? []).map((txn) => ({ txn, product: l.product_name, provider: l.payout_batch!.provider })),
      ),
    [data],
  );

  const filteredTxns = useMemo(() => {
    const q = txnSearch.trim().toLowerCase();
    return allTxns.filter(({ txn, product }) => {
      if (txnStatus === 'done' && txn.status !== 'done') return false;
      if (txnStatus === 'other' && txn.status === 'done') return false;
      if (!q) return true;
      const name = memberById.get(txn.member_id)?.display_name.toLowerCase() ?? txn.member_id.toLowerCase();
      return name.includes(q) || product.toLowerCase().includes(q) || (txn.provider_ref ?? '').toLowerCase().includes(q);
    });
  }, [allTxns, txnSearch, txnStatus, memberById]);

  const totals = useMemo(() => {
    const lifetime = members.reduce((sum, m) => sum + m.total_earned_paise, 0);
    const paid = allTxns.filter(({ txn }) => txn.status === 'done').reduce((sum, { txn }) => sum + txn.amount_paise, 0);
    return { lifetime, paid };
  }, [members, allTxns]);

  const payParam = searchParams.get('pay');
  // The router clears ?pay= in a transition. Setting state again before that commits
  // would restart the transition for ever, so each link is handled once.
  const handledPayParam = useRef<string | null>(null);

  // Auto-open Pay via UPI panel from ?pay=:memberId or first pending member on load
  useEffect(() => {
    if (lines.length === 0 || paySuccess) return;
    const formatMember = (id: string) => {
      const m = memberById.get(id);
      return m ? `${m.display_name_ta} (${m.display_name})` : id;
    };
    const slugOf = (id: string) =>
      (memberById.get(id)?.display_name ?? id).toLowerCase().replace(/[^a-z0-9]/g, '');

    if (payParam && handledPayParam.current !== payParam) {
      const requested = lines.find((l) => l.member_id === payParam);
      if (requested?.member_id && (payouts.get(requested.member_id)?.outstandingPaise ?? 0) > 0) {
        setUpiDismissed(false);
        setUpiTarget({
          memberId: requested.member_id,
          label: formatMember(requested.member_id),
          upiHint: `${slugOf(requested.member_id)}***@upi`,
          amountPaise: payouts.get(requested.member_id)?.outstandingPaise ?? 0,
        });
        handledPayParam.current = payParam;
        const next = new URLSearchParams(searchParams);
        next.delete('pay');
        setSearchParams(next, { replace: true });
        return;
      }
    }

    if (!upiTarget && !upiDismissed) {
      const firstUnpaid = [...payouts.values()].find((p) => p.outstandingPaise > 0);
      if (firstUnpaid) {
        setUpiTarget({
          memberId: firstUnpaid.memberId,
          label: formatMember(firstUnpaid.memberId),
          upiHint: `${slugOf(firstUnpaid.memberId)}***@upi`,
          amountPaise: firstUnpaid.outstandingPaise,
        });
      }
    }
  }, [lines, memberById, payParam, paySuccess, searchParams, setSearchParams, payouts, upiDismissed, upiTarget]);

  if (isLoading) {
    return (
      <div className="k-page" aria-busy="true" aria-label="Loading ledgers">
        <div className="k-skeleton h-12 w-72" />
        <div className="k-skeleton h-24" />
        <div className="k-skeleton h-80" />
      </div>
    );
  }

  if (error || !data) {
    return (
      <div className="k-card p-6 text-sm" style={{ color: 'var(--danger-500)' }}>
        Error loading ledgers: {error instanceof Error ? error.message : String(error)}
      </div>
    );
  }

  async function handleVerify(targetLedgerId: string) {
    if (verifying) return;
    setVerifying(true);
    setStatusMsg(null);
    try {
      const res = await api.verifyLedger(targetLedgerId);
      setStatusMsg(res.verified ? `Ledger verified ✓ (hash ${res.server_result_hash})` : 'Ledger mismatch detected!');
      await queryClient.invalidateQueries({ queryKey: ['dashboard-ledgers'] });
    } catch (err) {
      setStatusMsg(err instanceof ApiError ? err.message : String(err));
    } finally {
      setVerifying(false);
    }
  }

  const memberName = (id: string) => {
    const m = memberById.get(id);
    if (!m) return id;
    return `${m.display_name_ta} (${m.display_name})`;
  };

  const isPaid = (memberId: string) => (payouts.get(memberId)?.outstandingPaise ?? 0) === 0;
  const pendingPaise = totalOutstandingPaise(payouts);
  const paidOnLedgerPaise = [...payouts.values()].reduce((sum, p) => sum + p.paidPaise, 0);

  function openMemberUpi(memberId: string, amountPaise: number) {
    const m = memberById.get(memberId);
    const shortSlug = (m?.display_name ?? memberId).toLowerCase().replace(/[^a-z0-9]/g, '');
    setUpiDismissed(false);
    setPaySuccess(null);
    setPayError(null);
    setUpiTarget({
      memberId,
      label: memberName(memberId),
      upiHint: `${shortSlug}***@upi`,
      amountPaise,
    });
  }

  function openBatchUpi() {
    const unpaidCount = [...payouts.values()].filter((p) => p.outstandingPaise > 0).length;
    setUpiDismissed(false);
    setPaySuccess(null);
    setPayError(null);
    setUpiTarget({
      label: `All Pending Members (${unpaidCount})`,
      upiHint: 'shg-batch***@upi',
      amountPaise: pendingPaise,
    });
  }

  function toggleSelectMember(memberId: string) {
    setSelectedMemberIds((prev) =>
      prev.includes(memberId) ? prev.filter((id) => id !== memberId) : [...prev, memberId],
    );
  }

  async function handleConfirmUpiPay() {
    if (!item || !upiTarget || payBusy || !isOnline) return;
    setPayBusy(true);
    setPayError(null);
    try {
      const batch = await api.payMemberUpi({
        ledgerId: item.ledger_id,
        memberId: upiTarget.memberId,
        upiApp,
      });
      const paidTxn = upiTarget.memberId
        ? batch.txns.filter((x) => x.member_id === upiTarget.memberId).at(-1)
        : batch.txns[batch.txns.length - 1];
      setPaySuccess({
        label: upiTarget.label,
        amountPaise: upiTarget.amountPaise,
        ref: paidTxn?.provider_ref ?? `SIM_${upiApp.toUpperCase()}_${Date.now().toString().slice(-6)}`,
        app: upiApp,
        paidAt: new Date().toLocaleString('en-IN', {
          day: '2-digit',
          month: 'short',
          year: 'numeric',
          hour: '2-digit',
          minute: '2-digit',
        }),
      });
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-ledgers'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-members'] }),
      ]);
    } catch (err) {
      setPayError(err instanceof ApiError ? err.message : String(err));
    } finally {
      setPayBusy(false);
    }
  }

  function exportMembers() {
    downloadCsv('kuralvi_member_payments.csv', [
      'member,units,rate_inr,amount_inr,status',
      ...lines.map((l) => {
        const paid = isPaid(l.member_id!);
        return `${memberName(l.member_id!)},${l.units ?? ''},${Math.trunc((l.rate_paise ?? 0) / 100)},${Math.trunc(l.amount_paise / 100)},${paid ? 'Paid' : 'Pending'}`;
      }),
    ]);
  }

  function exportTxns() {
    downloadCsv('kuralvi_transaction_ledger.csv', [
      'reference,member,order,amount_inr,method,status',
      ...filteredTxns.map(({ txn, product, provider }) =>
        `${txn.provider_ref ?? ''},${memberName(txn.member_id)},${product},${Math.trunc(txn.amount_paise / 100)},${provider},${txn.status}`,
      ),
    ]);
  }

  const drawerOpen = Boolean(upiTarget || paySuccess);
  const unpaidLines = lines.filter((l) => l.member_id && !isPaid(l.member_id));
  const allUnpaidSelected =
    unpaidLines.length > 0 && unpaidLines.every((l) => selectedMemberIds.includes(l.member_id!));

  return (
    <div className="k-page">
      <PageHeader
        icon={<Wallet className="h-6 w-6" aria-hidden="true" />}
        title={t.w06.title}
        subtitle={`Member earnings, payouts and transaction records. ${data.disclaimer}`}
        badge={
          <span
            data-testid="web-simulated-upi-banner"
            className="k-chip"
            style={{ backgroundColor: 'var(--info-100)', color: 'var(--info-500)' }}
          >
            {locale === 'ta' ? 'மாதிரி UPI' : 'Simulated UPI'}
          </span>
        }
        actions={
          data.items.length > 1 && item ? (
            <select
              aria-label="Select ledger"
              value={item.ledger_id}
              onChange={(e) => {
                setUpiTarget(null);
                setPaySuccess(null);
                setUpiDismissed(false);
                navigate(`/finance/${e.target.value}`);
              }}
              className="k-input"
            >
              {data.items.map((l) => (
                <option key={l.ledger_id} value={l.ledger_id}>
                  {l.product_name} ({l.ledger_id})
                </option>
              ))}
            </select>
          ) : undefined
        }
      />

      <div className="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-4">
        <KpiTile tone="mint" label="Lifetime Earnings" value={formatPaiseInr(totals.lifetime)} icon={<Wallet className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="blush" label="This Month" value={formatPaiseInr(summary?.kpis.total_earnings_month_paise ?? 0)} icon={<Receipt className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="cream" label="Pending Amount" value={formatPaiseInr(summary?.kpis.pending_payments_paise ?? 0)} valueColor="var(--money-pending)" icon={<Hourglass className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="sage" label="Paid (Simulated)" value={formatPaiseInr(totals.paid)} icon={<CheckCircle2 className="h-6 w-6" aria-hidden="true" />} />
      </div>

      {!item ? (
        <div className="k-card p-8 text-center text-sm" style={{ color: 'var(--text-secondary)' }}>
          No computed ledgers yet. A ledger appears after the group completes an order and publishes it.
        </div>
      ) : (
        <div className={`grid items-start gap-6 ${drawerOpen ? 'xl:grid-cols-[minmax(0,1fr)_360px]' : ''}`}>
          <div className="min-w-0 space-y-6">
            <section className="k-card flex flex-wrap items-center gap-5 p-6" aria-label="Selected order">
              <ProductThumbnail productName={item.product_name} size="xl" />
              <div className="min-w-[220px] flex-1">
                <p className="font-display text-sm font-bold" style={{ color: 'var(--primary-600)' }}>
                  Order #{item.order_id}
                </p>
                <div className="flex flex-wrap items-center gap-2.5">
                  <h2 className="text-xl leading-tight font-bold">{item.product_name}</h2>
                  <StatusChip
                    data-testid="w06-verification-badge"
                    kind={item.verified ? 'verified' : 'unverified'}
                    label={item.verified ? t.w06.verifiedBadge : t.w06.unverifiedBadge}
                  />
                </div>
                {order && (
                  <div className="mt-1.5 flex flex-wrap items-center gap-x-5 gap-y-1 text-xs" style={{ color: 'var(--text-secondary)' }}>
                    <span className="inline-flex items-center gap-1.5">
                      <CalendarClock className="h-3.5 w-3.5" style={{ color: 'var(--coral-500)' }} aria-hidden="true" />
                      Deadline: {formatDeadline(order.deadline)} ({daysLeftLabel(order.deadline)})
                    </span>
                    <span className="inline-flex items-center gap-1.5">
                      <Building2 className="h-3.5 w-3.5" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
                      Client: {order.buyer_name}
                    </span>
                  </div>
                )}
                <div className="mt-1 font-mono text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                  Device hash: {item.device_result_hash} · Server hash: {item.server_result_hash ?? 'pending'}
                </div>
              </div>
              {order && (
                <div className="w-48">
                  <div className="mb-1.5 flex justify-between text-xs font-semibold">
                    <span>
                      Completed {order.completed_units} / {order.quantity}
                    </span>
                    <span>{order.progress_pct}%</span>
                  </div>
                  <div className="k-progress k-progress-lg">
                    <span style={{ width: `${Math.min(100, order.progress_pct)}%`, backgroundColor: '#1E9E76' }} />
                  </div>
                </div>
              )}
              <button
                type="button"
                data-testid="w06-verify-btn"
                disabled={verifying}
                onClick={() => void handleVerify(item.ledger_id)}
                className="k-btn k-btn-primary"
              >
                <ShieldCheck className="h-4 w-4" aria-hidden="true" />
                {verifying ? t.w06.verifying : t.w06.verify}
              </button>
            </section>

            {statusMsg && (
              <p role="status" className="text-sm font-semibold" style={{ color: 'var(--primary-700)' }}>
                {statusMsg}
              </p>
            )}

            <section className="k-card overflow-hidden" aria-label="Member payments">
              <div className="k-card-head flex-wrap gap-y-3 pb-3.5">
                <h2 className="k-card-title whitespace-nowrap">
                  <Users className="h-5 w-5" aria-hidden="true" />
                  Member Payments
                  <span className="k-chip" style={{ backgroundColor: 'var(--tile-mint)', color: 'var(--primary-700)' }}>
                    {lines.length}
                  </span>
                </h2>
                <div className="flex flex-wrap items-center gap-2">
                  <button type="button" onClick={exportMembers} disabled={lines.length === 0} className="k-btn k-btn-ghost k-btn-sm">
                    <Download className="h-3.5 w-3.5" aria-hidden="true" />
                    Export CSV
                  </button>
                  <button
                    type="button"
                    data-testid="w06-pay-all-btn"
                    disabled={!isOnline || pendingPaise === 0}
                    onClick={openBatchUpi}
                    className="k-btn k-btn-primary k-btn-sm"
                  >
                    <Zap className="h-3.5 w-3.5" aria-hidden="true" />
                    Pay all pending ({formatPaiseInr(pendingPaise)})
                  </button>
                </div>
              </div>
              <div className="k-table-wrap">
                <table className="k-table">
                  <thead>
                    <tr>
                      <th className="w-10">
                        <input
                          type="checkbox"
                          aria-label="Select all unpaid members"
                          checked={allUnpaidSelected}
                          disabled={unpaidLines.length === 0}
                          onChange={(e) =>
                            setSelectedMemberIds(e.target.checked ? unpaidLines.map((l) => l.member_id!) : [])
                          }
                          className="h-4 w-4 accent-[#0F6E55]"
                        />
                      </th>
                      <th>Member</th>
                      {!drawerOpen && <th className="text-right">Units</th>}
                      {!drawerOpen && <th className="text-right">Rate</th>}
                      <th className="text-right">Owed</th>
                      {!drawerOpen && <th>Status</th>}
                      <th className="text-right">Action</th>
                    </tr>
                  </thead>
                  <tbody>
                    {lines.map((l) => {
                      const payout = payouts.get(l.member_id!);
                      const txn = payout?.lastPaidTxn;
                      const owedPaise = payout?.outstandingPaise ?? 0;
                      const paid = owedPaise === 0;
                      const mName = memberName(l.member_id!);
                      const checked = paid || selectedMemberIds.includes(l.member_id!);
                      return (
                        <tr key={l.id} data-selected={upiTarget?.memberId === l.member_id}>
                          <td>
                            <input
                              type="checkbox"
                              aria-label={`Select ${mName}`}
                              checked={checked}
                              disabled={paid}
                              onChange={() => toggleSelectMember(l.member_id!)}
                              className="h-4 w-4 accent-[#0F6E55]"
                            />
                          </td>
                          <td className={drawerOpen ? 'k-td-fluid' : undefined}>
                            <span className="flex min-w-0 items-center gap-2.5">
                              <MemberAvatar id={l.member_id!} name={memberById.get(l.member_id!)?.display_name ?? l.member_id!} />
                              <span className="min-w-0">
                                <span className="block truncate font-semibold whitespace-nowrap">{mName}</span>
                                {drawerOpen && (
                                  <span className="block truncate text-xs" style={{ color: 'var(--text-secondary)' }}>
                                    {l.units ?? '—'} units ·{' '}
                                    <span
                                      className="font-semibold"
                                      style={{ color: paid ? 'var(--success-500)' : 'var(--warning-500)' }}
                                    >
                                      {paid ? 'Paid' : 'Pending'}
                                    </span>
                                  </span>
                                )}
                              </span>
                            </span>
                          </td>
                          {!drawerOpen && <td className="text-right">{l.units ?? '—'}</td>}
                          {!drawerOpen && (
                            <td className="text-right">{l.rate_paise != null ? formatPaiseInr(l.rate_paise) : '—'}</td>
                          )}
                          <td className="font-display text-right font-bold whitespace-nowrap">{formatPaiseInr(paid ? l.amount_paise : owedPaise)}</td>
                          {!drawerOpen && (
                            <td>
                              <StatusChip kind={paid ? 'paidSimulated' : 'pending'} label={paid ? 'Paid' : 'Pending'} />
                            </td>
                          )}
                          <td className="text-right">
                            {paid && txn ? (
                              <button
                                type="button"
                                onClick={() =>
                                  setReceiptTxn({
                                    memberName: mName,
                                    orderName: `${item.order_id} · ${item.product_name}`,
                                    amountPaise: txn.amount_paise,
                                    ref: txn.provider_ref ?? 'SIM_UPI',
                                    provider: item.payout_batch?.provider ?? 'SIMULATED_UPI',
                                  })
                                }
                                className="k-btn k-btn-ghost k-btn-sm"
                              >
                                <FileText className="h-3.5 w-3.5" aria-hidden="true" />
                                {drawerOpen ? 'Receipt' : 'View Receipt'}
                              </button>
                            ) : (
                              <button
                                type="button"
                                data-testid={`w06-pay-member-${l.member_id}`}
                                disabled={!isOnline}
                                onClick={() => openMemberUpi(l.member_id!, owedPaise)}
                                className="k-btn k-btn-primary k-btn-sm"
                              >
                                <Zap className="h-3.5 w-3.5" aria-hidden="true" />
                                Pay via UPI
                              </button>
                            )}
                          </td>
                        </tr>
                      );
                    })}
                    {lines.length === 0 && (
                      <tr>
                        <td colSpan={7} className="py-10 text-center" style={{ color: 'var(--text-secondary)' }}>
                          Member lines are not available for this ledger yet.
                        </td>
                      </tr>
                    )}
                  </tbody>
                  {lines.length > 0 && (
                    <tfoot>
                      <tr style={{ backgroundColor: 'var(--tile-mint)' }}>
                        <td />
                        <td className="py-3.5 font-bold">Total</td>
                        {!drawerOpen && (
                          <td className="text-right font-bold">{lines.reduce((s, l) => s + (l.units ?? 0), 0)}</td>
                        )}
                        {!drawerOpen && (
                          <td className="text-right font-semibold">
                            {lines[0]?.rate_paise != null ? formatPaiseInr(lines[0].rate_paise) : '—'}
                          </td>
                        )}
                        <td className="font-display text-right font-bold whitespace-nowrap">{formatPaiseInr(lines.reduce((s, l) => s + l.amount_paise, 0))}</td>
                        <td colSpan={drawerOpen ? 1 : 2}>
                          <div className="flex flex-wrap items-center justify-end gap-x-3 gap-y-0.5 text-xs font-bold">
                            <span style={{ color: 'var(--success-500)' }}>
                              Paid: {formatPaiseInr(paidOnLedgerPaise)}
                            </span>
                            <span className="opacity-30">|</span>
                            <span style={{ color: pendingPaise > 0 ? 'var(--money-pending)' : 'var(--success-500)' }}>
                              {pendingPaise > 0 ? `Pending: ${formatPaiseInr(pendingPaise)}` : 'All Paid ✓'}
                            </span>
                          </div>
                        </td>
                      </tr>
                    </tfoot>
                  )}
                </table>
              </div>
            </section>

            <section className="k-card overflow-hidden" aria-label="Transaction ledger">
              <div className="k-card-head flex-wrap gap-y-3 pb-3.5">
                <h2 className="k-card-title whitespace-nowrap">
                  <Receipt className="h-5 w-5" aria-hidden="true" />
                  Transaction Ledger
                </h2>
                <div className="flex min-w-0 flex-wrap items-center gap-2">
                  <input
                    value={txnSearch}
                    onChange={(e) => setTxnSearch(e.target.value)}
                    placeholder="Search member, order or reference"
                    aria-label="Search transactions"
                    className="k-input w-56 max-w-full"
                  />
                  <select
                    value={txnStatus}
                    onChange={(e) => setTxnStatus(e.target.value as TxnStatusFilter)}
                    aria-label="Filter transactions by status"
                    className="k-input"
                  >
                    <option value="all">All status</option>
                    <option value="done">Paid</option>
                    <option value="other">Not paid</option>
                  </select>
                  <button type="button" onClick={exportTxns} className="k-btn k-btn-ghost k-btn-sm">
                    <Download className="h-3.5 w-3.5" aria-hidden="true" />
                    Export
                  </button>
                </div>
              </div>
              <div className="k-table-wrap">
                <table className="k-table">
                  <thead>
                    <tr>
                      {!drawerOpen && <th>Transaction ID</th>}
                      <th>Member</th>
                      <th>Order</th>
                      <th className="text-right">Amount</th>
                      {!drawerOpen && <th>Method</th>}
                      <th>Status</th>
                      <th className="text-right">Receipt</th>
                    </tr>
                  </thead>
                  <tbody>
                    {filteredTxns.map(({ txn, product, provider }) => {
                      const mName = memberName(txn.member_id);
                      const brand = resolveUpiBrand(provider);
                      return (
                        <tr key={txn.id}>
                          {!drawerOpen && <td className="font-mono text-xs whitespace-nowrap">{txn.provider_ref ?? '—'}</td>}
                          <td>
                            <div className="font-semibold whitespace-nowrap">{mName}</div>
                            {drawerOpen && (
                              <div className="font-mono text-[11px] whitespace-nowrap" style={{ color: 'var(--text-secondary)' }}>
                                {txn.provider_ref ?? '—'}
                              </div>
                            )}
                          </td>
                          <td className={drawerOpen ? 'k-td-fluid' : undefined}>
                            <div className="truncate">{product}</div>
                          </td>
                          <td className="font-display text-right font-bold whitespace-nowrap">{formatPaiseInr(txn.amount_paise)}</td>
                          {!drawerOpen && (
                          <td>
                            <span className="inline-flex items-center gap-2 text-xs font-semibold">
                              <span
                                className="inline-flex h-5 w-5 shrink-0 items-center justify-center rounded-full text-[10px] font-bold text-white"
                                style={{ backgroundColor: brand.accent }}
                                aria-hidden="true"
                              >
                                {brand.letter}
                              </span>
                              {brand.label}
                            </span>
                          </td>
                          )}
                          <td>
                            <StatusChip
                              kind={txn.status === 'done' ? 'paidSimulated' : 'pending'}
                              label={txn.status === 'done' ? 'Paid' : txn.status}
                            />
                          </td>
                          <td className="text-right">
                            <button
                              type="button"
                              aria-label={`View receipt ${txn.provider_ref ?? txn.id}`}
                              onClick={() =>
                                setReceiptTxn({
                                  memberName: mName,
                                  orderName: product,
                                  amountPaise: txn.amount_paise,
                                  ref: txn.provider_ref ?? txn.id,
                                  provider,
                                })
                              }
                              className="rounded-lg p-1.5 hover:bg-[#EEF7F2]"
                              style={{ color: 'var(--primary-600)' }}
                            >
                              <Download className="h-4 w-4" aria-hidden="true" />
                            </button>
                          </td>
                        </tr>
                      );
                    })}
                    {filteredTxns.length === 0 && (
                      <tr>
                        <td colSpan={7} className="py-10 text-center" style={{ color: 'var(--text-secondary)' }}>
                          <Clock className="mx-auto mb-2 h-6 w-6 opacity-40" aria-hidden="true" />
                          No transactions yet. Click Pay via UPI on a member row to simulate a payout.
                        </td>
                      </tr>
                    )}
                  </tbody>
                </table>
              </div>
            </section>

            <section className="k-card p-6">
              <h2 className="k-card-title mb-3.5">
                <Wallet className="h-5 w-5" aria-hidden="true" />
                {t.w06.waterfallTitle}
              </h2>
              <div className="space-y-1">
                <WaterfallRow label="Buyer Order Value" paise={item.waterfall.order_value_paise} maxPaise={item.waterfall.order_value_paise} barColor="var(--primary-500)" />
                <WaterfallRow label="− Materials" paise={item.waterfall.materials_paise} maxPaise={item.waterfall.order_value_paise} barColor="#D97706" />
                <WaterfallRow label="− Other Expenses" paise={item.waterfall.other_expenses_paise} maxPaise={item.waterfall.order_value_paise} barColor="var(--warning-500)" />
                <WaterfallRow label="− Group Fund" paise={item.waterfall.group_fund_paise} maxPaise={item.waterfall.order_value_paise} barColor="var(--info-500)" />
                <WaterfallRow label="− Leader Stipend" paise={item.waterfall.leader_stipend_paise} maxPaise={item.waterfall.order_value_paise} barColor="var(--primary-300)" />
                <div className="my-2.5 border-t" style={{ borderColor: 'var(--border)' }} />
                <WaterfallRow label="= Member Payout Pool" paise={item.waterfall.pool_paise} maxPaise={item.waterfall.order_value_paise} barColor="var(--success-500)" />
              </div>
              <div className="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-xl p-4" style={{ backgroundColor: 'var(--bg)' }}>
                <div>
                  <div className="text-sm font-bold">Buyer Payment &amp; Net Settlement</div>
                  <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    Total Gross: {formatPaiseInr(item.total_gross_paise)} · Total Net: {formatPaiseInr(item.total_net_paise)} ·
                    Residual to Fund: {formatPaiseInr(item.residual_to_fund_paise)}
                  </div>
                </div>
                <StatusChip kind={item.payout_batch?.status === 'done' ? 'paidSimulated' : 'waiting'} />
              </div>
            </section>
          </div>

          {drawerOpen && (
            <aside
              data-testid="w06-upi-drawer"
              className="space-y-5 xl:sticky xl:top-6"
              aria-label="Pay via UPI"
            >
              {upiTarget && !paySuccess && (
                <div className="k-panel overflow-hidden">
                  <div className="flex items-center justify-between border-b px-5 py-4" style={{ borderColor: 'var(--border)' }}>
                    <div className="flex items-center gap-2 text-base font-bold">
                      <Zap className="h-4 w-4" style={{ color: '#D97706' }} aria-hidden="true" />
                      Pay via UPI
                    </div>
                    <button
                      type="button"
                      onClick={() => {
                        setUpiTarget(null);
                        setUpiDismissed(true);
                      }}
                      aria-label="Close UPI drawer"
                      className="rounded-lg p-1 hover:bg-black/5"
                    >
                      <X className="h-4 w-4" />
                    </button>
                  </div>

                  <div className="space-y-4 p-5">
                    <div className="flex items-center gap-3">
                      <MemberAvatar id={upiTarget.memberId ?? 'batch'} name={upiTarget.label} />
                      <div className="min-w-0">
                        <div className="truncate text-sm font-bold">{upiTarget.label}</div>
                        <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                          {summary?.group.name ?? 'Mullai SHG'}
                        </div>
                      </div>
                    </div>

                    <div className="k-subcard space-y-2.5" style={{ backgroundColor: '#FAF9F6' }}>
                      <div className="flex items-center justify-between text-xs">
                        <span style={{ color: 'var(--text-secondary)' }}>Amount to Pay</span>
                        <span className="font-display text-xl font-bold">{formatPaiseInr(upiTarget.amountPaise)}</span>
                      </div>
                      <div className="flex items-center justify-between text-xs">
                        <span style={{ color: 'var(--text-secondary)' }}>UPI ID (SHG Member)</span>
                        <span className="inline-flex items-center gap-1 font-mono font-semibold">
                          {upiTarget.upiHint}
                          <button
                            type="button"
                            onClick={() => void navigator.clipboard?.writeText(upiTarget.upiHint)}
                            aria-label="Copy UPI ID"
                            className="rounded p-0.5 hover:bg-black/5"
                          >
                            <Copy className="h-3 w-3 opacity-60" />
                          </button>
                        </span>
                      </div>
                    </div>

                    <div>
                      <div className="mb-2 text-xs font-bold" style={{ color: 'var(--text-secondary)' }}>
                        Choose UPI App
                      </div>
                      <div className="grid grid-cols-3 gap-2.5">
                        {UPI_APPS.map((app) => {
                          const active = upiApp === app.id;
                          return (
                            <button
                              key={app.id}
                              type="button"
                              onClick={() => setUpiApp(app.id)}
                              className="relative flex flex-col items-center gap-1.5 rounded-xl border p-3 text-xs font-bold transition-colors"
                              style={{
                                borderColor: active ? 'var(--primary-500)' : 'var(--border)',
                                backgroundColor: active ? 'var(--tile-mint)' : '#fff',
                              }}
                            >
                              {active && (
                                <span
                                  className="absolute -top-1.5 -right-1.5 inline-flex h-4 w-4 items-center justify-center rounded-full text-white"
                                  style={{ backgroundColor: 'var(--success-500)' }}
                                >
                                  <Check className="h-2.5 w-2.5" aria-hidden="true" />
                                </span>
                              )}
                              <span
                                className="inline-flex h-7 w-7 items-center justify-center rounded-full text-[11px] font-bold text-white"
                                style={{ backgroundColor: app.accent }}
                              >
                                {app.label.charAt(0)}
                              </span>
                              <span>{app.label}</span>
                            </button>
                          );
                        })}
                      </div>
                    </div>

                    {payError && (
                      <p className="text-xs font-semibold" style={{ color: 'var(--danger-500)' }}>
                        {payError}
                      </p>
                    )}

                    <button
                      type="button"
                      data-testid="w06-confirm-upi-pay-btn"
                      disabled={payBusy || !isOnline}
                      onClick={() => void handleConfirmUpiPay()}
                      className="k-btn k-btn-primary h-11 w-full"
                    >
                      {payBusy ? 'Processing...' : `Pay ${formatPaiseInr(upiTarget.amountPaise)} Now`}
                      <ArrowRight className="h-4 w-4" aria-hidden="true" />
                    </button>

                    <div className="flex items-center justify-center gap-1.5 text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                      <ShieldCheck className="h-3.5 w-3.5" style={{ color: 'var(--success-500)' }} aria-hidden="true" />
                      <span>Simulated payment via NPCI Sandbox</span>
                    </div>
                  </div>
                </div>
              )}

              {paySuccess && (
                <div data-testid="w06-upi-success-card" className="k-panel relative overflow-hidden p-6 text-center">
                  <div className="relative mx-auto flex h-16 w-16 items-center justify-center">
                    <span className="absolute -top-1 -left-2 h-2 w-2 rounded-full bg-[#F2A31B]" aria-hidden="true" />
                    <span className="absolute top-1 -right-3 h-2 w-2 rounded-full bg-[#EC5D4C]" aria-hidden="true" />
                    <span className="absolute -bottom-1 left-0 h-1.5 w-1.5 rounded-full bg-[#2458B8]" aria-hidden="true" />
                    <span className="absolute right-0 -bottom-1 h-2 w-2 rounded-full bg-[#1E9E76]" aria-hidden="true" />
                    <span
                      className="inline-flex h-14 w-14 items-center justify-center rounded-full text-white shadow-md"
                      style={{ backgroundColor: '#22A447' }}
                    >
                      <Check className="h-8 w-8" aria-hidden="true" />
                    </span>
                  </div>
                  <h3 className="font-display mt-3 text-xl font-bold">Payment Successful!</h3>
                  <p className="mt-1 text-xs" style={{ color: 'var(--text-secondary)' }}>
                    {formatPaiseInr(paySuccess.amountPaise)} paid to {paySuccess.label}
                  </p>

                  <div className="k-subcard mt-4 space-y-2.5 text-left text-xs" style={{ backgroundColor: '#FAF9F6' }}>
                    <div className="flex items-center justify-between gap-2">
                      <span style={{ color: 'var(--text-secondary)' }}>Transaction ID</span>
                      <span className="inline-flex items-center gap-1 font-mono font-bold">
                        {paySuccess.ref}
                        <button
                          type="button"
                          onClick={() => void navigator.clipboard?.writeText(paySuccess.ref)}
                          aria-label="Copy transaction reference"
                          className="rounded p-0.5 hover:bg-black/5"
                        >
                          <Copy className="h-3 w-3" />
                        </button>
                      </span>
                    </div>
                    <div className="flex items-center justify-between">
                      <span style={{ color: 'var(--text-secondary)' }}>Date &amp; Time</span>
                      <span className="font-semibold">{paySuccess.paidAt}</span>
                    </div>
                    <div className="flex items-center justify-between">
                      <span style={{ color: 'var(--text-secondary)' }}>Paid via</span>
                      <span className="font-bold">{paySuccess.app} (Simulated)</span>
                    </div>
                  </div>

                  <div className="mt-4 grid grid-cols-2 gap-2.5">
                    <button
                      type="button"
                      onClick={() =>
                        setReceiptTxn({
                          memberName: paySuccess.label,
                          orderName: `${item.order_id} · ${item.product_name}`,
                          amountPaise: paySuccess.amountPaise,
                          ref: paySuccess.ref,
                          provider: paySuccess.app,
                        })
                      }
                      className="k-btn k-btn-ghost w-full"
                    >
                      <Receipt className="h-4 w-4" aria-hidden="true" />
                      View Receipt
                    </button>
                    <button
                      type="button"
                      onClick={() => {
                        setPaySuccess(null);
                        setUpiTarget(null);
                        setUpiDismissed(true);
                      }}
                      className="k-btn k-btn-primary w-full"
                    >
                      Done
                    </button>
                  </div>
                </div>
              )}
            </aside>
          )}
        </div>
      )}

      <Modal
        open={Boolean(receiptTxn)}
        onClose={() => setReceiptTxn(null)}
        title="Simulated UPI Payout Receipt"
        subtitle="Audit-ready record for SHG payout verification"
        maxWidthClass="max-w-md"
        footer={
          <>
            <button type="button" onClick={() => window.print()} className="k-btn k-btn-ghost">
              <Printer className="h-4 w-4" aria-hidden="true" />
              Print
            </button>
            <button type="button" onClick={() => setReceiptTxn(null)} className="k-btn k-btn-primary">
              Close
            </button>
          </>
        }
      >
        {receiptTxn && (
          <div className="space-y-3 text-sm">
            <div className="rounded-xl p-4 text-center" style={{ backgroundColor: 'var(--tile-mint)' }}>
              <div className="text-xs font-semibold" style={{ color: 'var(--text-secondary)' }}>
                Amount Paid
              </div>
              <div className="font-display text-3xl font-bold" style={{ color: 'var(--success-500)' }}>
                {formatPaiseInr(receiptTxn.amountPaise)}
              </div>
            </div>
            <dl className="space-y-2 text-xs">
              <div className="flex justify-between border-b pb-2" style={{ borderColor: 'var(--border)' }}>
                <dt style={{ color: 'var(--text-secondary)' }}>Recipient</dt>
                <dd className="font-bold">{receiptTxn.memberName}</dd>
              </div>
              <div className="flex justify-between border-b pb-2" style={{ borderColor: 'var(--border)' }}>
                <dt style={{ color: 'var(--text-secondary)' }}>Order</dt>
                <dd className="font-semibold">{receiptTxn.orderName}</dd>
              </div>
              <div className="flex justify-between border-b pb-2" style={{ borderColor: 'var(--border)' }}>
                <dt style={{ color: 'var(--text-secondary)' }}>Transaction Ref</dt>
                <dd className="font-mono font-bold">{receiptTxn.ref}</dd>
              </div>
              <div className="flex justify-between">
                <dt style={{ color: 'var(--text-secondary)' }}>Method</dt>
                <dd className="font-semibold">{receiptTxn.provider} (Simulated — no real money moved)</dd>
              </div>
            </dl>
          </div>
        )}
      </Modal>
    </div>
  );
}
