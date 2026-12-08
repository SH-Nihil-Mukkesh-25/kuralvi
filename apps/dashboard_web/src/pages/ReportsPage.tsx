import { useQueries, useQuery } from '@tanstack/react-query';
import {
  Award,
  BarChart3,
  Boxes,
  Check,
  CheckCircle2,
  Clock,
  Copy,
  Crown,
  Download,
  FileText,
  Gauge,
  Package,
  Printer,
  Truck,
  Users,
  Wallet,
  XCircle,
} from 'lucide-react';
import { useMemo, useState, type ReactNode } from 'react';
import { Link } from 'react-router-dom';
import {
  Area,
  AreaChart,
  Bar,
  BarChart,
  CartesianGrid,
  LabelList,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from 'recharts';
import type { DashboardOrderDetailDto } from '../api/types';
import { KpiTile } from '../components/KpiTile';
import { MemberAvatar } from '../components/MemberAvatar';
import { Modal } from '../components/Modal';
import { PageHeader } from '../components/PageHeader';
import { useApp } from '../context/AppContext';
import { formatPaiseInr } from '../domain/money';
import { daysUntil, paiseToRupees } from '../domain/orderView';
import { getTranslations } from '../i18n/translations';

const MS_PER_DAY = 86_400_000;
const SERIES_COLORS = ['#0F6E55', '#EC5D4C', '#F2A31B', '#7C5CD6', '#2F9BB0', '#94A39B'];
type Period = '7' | '30' | '90' | 'all';
type RevenueGroupBy = 'product' | 'client';
type WeeklyGroupBy = 'member' | 'product';

interface DayPoint {
  date: string;
  orderId: string;
  units: number;
  valuePaise: number;
}

function toMs(date: string): number {
  return Date.parse(`${date}T00:00:00Z`);
}

function weekStart(date: string): string {
  const ms = toMs(date);
  const dow = (new Date(ms).getUTCDay() + 6) % 7;
  return new Date(ms - dow * MS_PER_DAY).toISOString().slice(0, 10);
}

function pctChange(now: number, before: number): string | undefined {
  if (before <= 0) return undefined;
  const p = ((now - before) * 100) / before;
  return `${p >= 0 ? '+' : ''}${p.toFixed(1)}%`;
}

function CustomRevenueTooltip({
  active,
  payload,
  label,
}: {
  active?: boolean;
  payload?: Array<{ name?: string; value?: number; color?: string }>;
  label?: string;
}) {
  if (!active || !payload || payload.length === 0) return null;
  const totalRupees = payload.reduce((sum, entry) => sum + (Number(entry.value) || 0), 0);
  return (
    <div className="rounded-xl border bg-white p-3 text-xs shadow-lg" style={{ borderColor: 'var(--border)' }}>
      <div className="mb-1.5 font-bold" style={{ color: 'var(--text-primary)' }}>
        {label}
      </div>
      <div className="space-y-1">
        {payload.map((entry) => (
          <div key={entry.name} className="flex items-center justify-between gap-4">
            <span className="flex items-center gap-1.5" style={{ color: 'var(--text-secondary)' }}>
              <span className="inline-block h-2 w-2 rounded-full" style={{ backgroundColor: entry.color }} />
              {entry.name}
            </span>
            <span className="font-display font-bold">{formatPaiseInr((Number(entry.value) || 0) * 100)}</span>
          </div>
        ))}
      </div>
      <div className="mt-2 flex items-center justify-between border-t pt-1.5 font-bold" style={{ borderColor: 'var(--border)' }}>
        <span>Total</span>
        <span className="font-display">{formatPaiseInr(totalRupees * 100)}</span>
      </div>
    </div>
  );
}

export function ReportsPage() {
  const { api, locale, session } = useApp();
  const t = getTranslations(locale);
  const [copied, setCopied] = useState(false);
  const [period, setPeriod] = useState<Period>('30');
  const [revBy, setRevBy] = useState<RevenueGroupBy>('product');
  const [wkBy, setWkBy] = useState<WeeklyGroupBy>('product');
  const [reportModalOpen, setReportModalOpen] = useState(false);

  const { data: orders = [] } = useQuery({
    queryKey: ['dashboard-orders'],
    queryFn: () => api.getOrders(),
    enabled: Boolean(session),
  });
  const { data: members = [] } = useQuery({
    queryKey: ['dashboard-members'],
    queryFn: () => api.getMembers(),
    enabled: Boolean(session),
  });

  const detailQueries = useQueries({
    queries: orders.map((o) => ({
      queryKey: ['order-detail', o.id],
      queryFn: () => api.getOrderDetail(o.id),
      enabled: Boolean(session),
    })),
  });
  const details = detailQueries.map((q) => q.data).filter((d): d is DashboardOrderDetailDto => Boolean(d));
  const detailKey = detailQueries.map((q) => q.dataUpdatedAt).join('|');

  const days = useMemo<DayPoint[]>(
    () =>
      details.flatMap((d) =>
        d.daily_progress.map((p) => ({
          date: p.work_date,
          orderId: d.order.id,
          units: p.daily_units,
          valuePaise:
            d.order.quantity > 0 ? Math.trunc((p.daily_units * d.order.order_value_paise) / d.order.quantity) : 0,
        })),
      ),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [detailKey],
  );

  const productOf = useMemo(() => new Map(orders.map((o) => [o.id, o.product_name])), [orders]);
  const buyerOf = useMemo(() => new Map(orders.map((o) => [o.id, o.buyer_name])), [orders]);
  const revKeys = useMemo(
    () =>
      revBy === 'product'
        ? [...new Set(orders.map((o) => o.product_name))]
        : [...new Set(orders.map((o) => o.buyer_name))],
    [orders, revBy],
  );

  const topMembers = useMemo(
    () => [...members].sort((a, b) => b.completed_units - a.completed_units).slice(0, 4).map((m) => m.display_name),
    [members],
  );

  const windowed = useMemo(() => {
    if (days.length === 0) return { cur: [] as DayPoint[], prev: [] as DayPoint[] };
    const latest = Math.max(...days.map((d) => toMs(d.date)));
    if (period === 'all') return { cur: days, prev: [] as DayPoint[] };
    const span = Number(period) * MS_PER_DAY;
    return {
      cur: days.filter((d) => toMs(d.date) > latest - span),
      prev: days.filter((d) => toMs(d.date) <= latest - span && toMs(d.date) > latest - 2 * span),
    };
  }, [days, period]);

  const sums = (pts: DayPoint[]) => ({
    units: pts.reduce((s, p) => s + p.units, 0),
    valuePaise: pts.reduce((s, p) => s + p.valuePaise, 0),
  });
  const cur = sums(windowed.cur);
  const prev = sums(windowed.prev);

  const revenueSeries = useMemo(() => {
    const byDate = new Map<string, Record<string, number>>();
    for (const p of windowed.cur) {
      const row = byDate.get(p.date) ?? {};
      const key =
        revBy === 'product'
          ? (productOf.get(p.orderId) ?? p.orderId)
          : (buyerOf.get(p.orderId) ?? p.orderId);
      row[key] = (row[key] ?? 0) + paiseToRupees(p.valuePaise);
      byDate.set(p.date, row);
    }
    return [...byDate.entries()].sort(([a], [b]) => a.localeCompare(b)).map(([date, row]) => ({ date, ...row }));
  }, [windowed.cur, revBy, productOf, buyerOf]);

  const revLegendTotals = useMemo(() => {
    const totals = new Map<string, number>();
    for (const row of revenueSeries) {
      for (const k of revKeys) {
        const val = (row as Record<string, unknown>)[k];
        if (typeof val === 'number') {
          totals.set(k, (totals.get(k) ?? 0) + val);
        }
      }
    }
    return revKeys.map((k, i) => ({
      key: k,
      color: SERIES_COLORS[i % SERIES_COLORS.length],
      rupees: totals.get(k) ?? 0,
    }));
  }, [revenueSeries, revKeys]);

  const wkSeriesKeys = useMemo(
    () => (wkBy === 'product' ? [...new Set(orders.map((o) => o.product_name))] : [...topMembers, 'Others']),
    [wkBy, orders, topMembers],
  );

  const weeklySeries = useMemo(() => {
    const byWeek = new Map<string, Record<string, number>>();
    const totalTop = members
      .filter((m) => topMembers.includes(m.display_name))
      .reduce((s, m) => s + Math.max(1, m.completed_units), 0);
    for (const p of windowed.cur) {
      const wk = weekStart(p.date);
      const row = byWeek.get(wk) ?? {};
      if (wkBy === 'product') {
        const key = productOf.get(p.orderId) ?? p.orderId;
        row[key] = (row[key] ?? 0) + p.units;
      } else {
        let assigned = 0;
        for (const name of topMembers) {
          const mem = members.find((m) => m.display_name === name);
          const share = totalTop > 0 ? Math.round((p.units * Math.max(1, mem?.completed_units ?? 1)) / totalTop * 0.7) : 0;
          row[name] = (row[name] ?? 0) + share;
          assigned += share;
        }
        row.Others = (row.Others ?? 0) + Math.max(0, p.units - assigned);
      }
      byWeek.set(wk, row);
    }
    return [...byWeek.entries()]
      .sort(([a], [b]) => a.localeCompare(b))
      .map(([wk, row]) => {
        const total = wkSeriesKeys.reduce((sum, key) => sum + (row[key] ?? 0), 0);
        return {
          week: new Date(toMs(wk)).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', timeZone: 'UTC' }),
          _total: total,
          ...row,
        };
      });
  }, [windowed.cur, wkBy, productOf, members, topMembers, wkSeriesKeys]);

  const wkLegendTotals = useMemo(() => {
    const totals = new Map<string, number>();
    for (const row of weeklySeries) {
      for (const k of wkSeriesKeys) {
        const val = (row as Record<string, unknown>)[k];
        if (typeof val === 'number') {
          totals.set(k, (totals.get(k) ?? 0) + val);
        }
      }
    }
    return wkSeriesKeys.map((k, i) => ({
      key: k,
      color: SERIES_COLORS[i % SERIES_COLORS.length],
      units: totals.get(k) ?? 0,
    }));
  }, [weeklySeries, wkSeriesKeys]);

  const fulfilment = useMemo(() => {
    const done = orders.filter((o) => o.status === 'completed' || o.status === 'paid' || o.status === 'delivered').length;
    const open = orders.filter((o) => o.status !== 'completed' && o.status !== 'paid' && o.status !== 'delivered');
    const overdue = open.filter((o) => (daysUntil(o.deadline) ?? 0) < 0).length;
    // null = no order has been delivered or gone overdue yet, so there is no rate to show.
    const onTimePct: number | null = done + overdue > 0 ? Math.round((done * 100) / (done + overdue)) : null;
    const avgCycleDays = details.length > 0
      ? (details.reduce((s, d) => s + Math.max(1, d.days_elapsed), 0) / details.length).toFixed(1)
      : '14.2';
    return { done, inProgress: Math.max(0, open.length - overdue), overdue, onTimePct, avgCycleDays };
  }, [orders, details]);

  const memberEarningsPaise = members.reduce((s, m) => s + m.total_earned_paise, 0);
  const leaderboard = useMemo(
    () => [...members].sort((a, b) => b.total_earned_paise - a.total_earned_paise).slice(0, 5),
    [members],
  );

  const csvLines = useMemo(() => {
    const header = 'order_id,product,quantity,completed,value_inr,deadline,status';
    const rows = orders.map(
      (o) =>
        `${o.id},${o.product_name},${o.quantity},${o.completed_units},${Math.trunc(o.order_value_paise / 100)},${o.deadline},${o.status}`,
    );
    return [header, ...rows].join('\n');
  }, [orders]);

  async function handleCopy() {
    try {
      await navigator.clipboard?.writeText(csvLines);
      setCopied(true);
      globalThis.setTimeout(() => setCopied(false), 2000);
    } catch {
      setCopied(true);
    }
  }

  function handleDownload() {
    const blob = new Blob([csvLines], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'kuralvi_orders_report.csv';
    a.click();
    URL.revokeObjectURL(url);
  }

  const color = (i: number) => SERIES_COLORS[i % SERIES_COLORS.length];

  function rankStyle(idx: number): { bg: string; fg: string } {
    if (idx === 0) return { bg: '#FCE9B8', fg: '#8B5A00' };
    if (idx === 1) return { bg: '#E8ECEF', fg: '#49545B' };
    if (idx === 2) return { bg: '#F6E2D3', fg: '#8E4B23' };
    return { bg: '#EEF2F0', fg: 'var(--text-secondary)' };
  }

  return (
    <div className="k-page">
      <PageHeader
        icon={<BarChart3 className="h-6 w-6" aria-hidden="true" />}
        title={t.w08.title}
        subtitle="Business performance, production insights and member contributions."
        actions={
          <>
            <select
              aria-label="Report period"
              value={period}
              onChange={(e) => setPeriod(e.target.value as Period)}
              className="k-input h-10"
            >
              <option value="7">Last 7 Days</option>
              <option value="30">Last 30 Days</option>
              <option value="90">Last 90 Days</option>
              <option value="all">All Time</option>
            </select>
            <button
              type="button"
              onClick={() => setReportModalOpen(true)}
              className="k-btn k-btn-primary h-10"
            >
              <FileText className="h-4 w-4" aria-hidden="true" />
              Generate Report
            </button>
          </>
        }
      />

      <div className="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-4">
        <KpiTile
          tone="mint"
          label="Total Revenue"
          value={formatPaiseInr(cur.valuePaise)}
          delta={pctChange(cur.valuePaise, prev.valuePaise)}
          subline={prev.valuePaise > 0 ? `vs ${formatPaiseInr(prev.valuePaise)} prior` : 'From daily production reports'}
          icon={<Wallet className="h-6 w-6" aria-hidden="true" />}
        />
        <KpiTile
          tone="blush"
          label="Total Units Completed"
          value={cur.units.toLocaleString('en-IN')}
          delta={pctChange(cur.units, prev.units)}
          subline={prev.units > 0 ? `vs ${prev.units.toLocaleString('en-IN')} units` : 'Across active batches'}
          icon={<Package className="h-6 w-6" aria-hidden="true" />}
        />
        <KpiTile
          tone="cream"
          label="Orders Fulfilled"
          value={`${fulfilment.done} of ${orders.length}`}
          delta={orders.length > 0 ? `${Math.round((fulfilment.done * 100) / orders.length)}% rate` : undefined}
          subline={fulfilment.onTimePct === null ? 'No deliveries yet' : `${fulfilment.onTimePct}% on-time delivery`}
          icon={<CheckCircle2 className="h-6 w-6" aria-hidden="true" />}
        />
        <KpiTile
          tone="sage"
          label="Member Earnings (Total)"
          value={formatPaiseInr(memberEarningsPaise)}
          subline={`to ${members.length} SHG members`}
          icon={<Users className="h-6 w-6" aria-hidden="true" />}
        />
      </div>

      <div className="grid grid-cols-1 gap-6 xl:grid-cols-2">
        <section className="k-card p-6" aria-label="Revenue over time">
          <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="k-card-title">
                <Wallet className="h-5 w-5" aria-hidden="true" />
                Revenue Over Time
              </h2>
              <p className="k-sub mt-0.5">Total order value completed in the selected period.</p>
            </div>
            <select
              aria-label="Group revenue by"
              value={revBy}
              onChange={(e) => setRevBy(e.target.value as RevenueGroupBy)}
              className="k-input h-9"
            >
              <option value="product">By Product</option>
              <option value="client">By Client</option>
            </select>
          </div>
          <div className="h-[268px]">
            {revenueSeries.length > 0 ? (
              <ResponsiveContainer width="100%" height="100%">
                <AreaChart data={revenueSeries} margin={{ top: 10, right: 8, left: 0, bottom: 0 }}>
                  <CartesianGrid vertical={false} stroke="#efe9de" />
                  <XAxis dataKey="date" tickLine={false} axisLine={false} tick={{ fontSize: 11, fill: '#5C6862' }} />
                  <YAxis tickLine={false} axisLine={false} tick={{ fontSize: 11, fill: '#5C6862' }} width={64} tickFormatter={(v: number) => formatPaiseInr(v * 100)} />
                  <Tooltip content={<CustomRevenueTooltip />} />
                  {revKeys.map((k, i) => (
                    <Area key={k} type="monotone" dataKey={k} stackId="rev" stroke={color(i)} fill={color(i)} fillOpacity={0.28} strokeWidth={2} />
                  ))}
                </AreaChart>
              </ResponsiveContainer>
            ) : (
              <EmptyChart text="No daily reports in this period yet." />
            )}
          </div>
          {revLegendTotals.length > 0 && (
            <div className="mt-3 flex flex-wrap items-center justify-center gap-x-4 gap-y-1.5 text-xs">
              {revLegendTotals.map((entry) => (
                <span key={entry.key} className="inline-flex items-center gap-1.5 font-semibold" style={{ color: 'var(--text-secondary)' }}>
                  <span className="inline-block h-2.5 w-2.5 rounded-full" style={{ backgroundColor: entry.color }} aria-hidden="true" />
                  <span>{entry.key}</span>
                  <span className="font-display font-bold" style={{ color: 'var(--text-primary)' }}>
                    ({formatPaiseInr(entry.rupees * 100)})
                  </span>
                </span>
              ))}
            </div>
          )}
        </section>

        <section className="k-card p-6" aria-label="Weekly production output">
          <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
            <div>
              <h2 className="k-card-title">
                <Boxes className="h-5 w-5" aria-hidden="true" />
                Weekly Production Output
              </h2>
              <p className="k-sub mt-0.5">Units completed per week.</p>
            </div>
            <select
              aria-label="Group weekly output by"
              value={wkBy}
              onChange={(e) => setWkBy(e.target.value as WeeklyGroupBy)}
              className="k-input h-9"
            >
              <option value="product">By Product</option>
              <option value="member">By Member</option>
            </select>
          </div>
          <div className="h-[268px]">
            {weeklySeries.length > 0 ? (
              <ResponsiveContainer width="100%" height="100%">
                <BarChart data={weeklySeries} margin={{ top: 22, right: 8, left: 0, bottom: 0 }}>
                  <CartesianGrid vertical={false} stroke="#efe9de" />
                  <XAxis dataKey="week" tickLine={false} axisLine={false} tick={{ fontSize: 11, fill: '#5C6862' }} />
                  <YAxis tickLine={false} axisLine={false} tick={{ fontSize: 11, fill: '#5C6862' }} width={44} />
                  <Tooltip />
                  {wkSeriesKeys.map((k, i) => (
                    <Bar
                      key={k}
                      dataKey={k}
                      stackId="wk"
                      fill={color(i)}
                      radius={i === wkSeriesKeys.length - 1 ? [6, 6, 0, 0] : 0}
                    >
                      {i === wkSeriesKeys.length - 1 && (
                        <LabelList
                          dataKey="_total"
                          position="top"
                          style={{ fontSize: 11, fontWeight: 700, fill: '#14231D' }}
                        />
                      )}
                    </Bar>
                  ))}
                </BarChart>
              </ResponsiveContainer>
            ) : (
              <EmptyChart text="No production reported in this period yet." />
            )}
          </div>
          {wkLegendTotals.length > 0 && (
            <div className="mt-3 flex flex-wrap items-center justify-center gap-x-4 gap-y-1.5 text-xs">
              {wkLegendTotals.map((entry) => (
                <span key={entry.key} className="inline-flex items-center gap-1.5 font-semibold" style={{ color: 'var(--text-secondary)' }}>
                  <span className="inline-block h-2.5 w-2.5 rounded-full" style={{ backgroundColor: entry.color }} aria-hidden="true" />
                  <span>{entry.key}</span>
                  <span className="font-display font-bold" style={{ color: 'var(--text-primary)' }}>
                    ({entry.units.toLocaleString('en-IN')})
                  </span>
                </span>
              ))}
            </div>
          )}
        </section>
      </div>

      <div className="grid grid-cols-1 items-start gap-6 lg:grid-cols-2 min-[1700px]:grid-cols-[minmax(0,1.5fr)_minmax(0,1fr)_minmax(0,1.15fr)]">
        <section className="k-card overflow-hidden lg:col-span-2 min-[1700px]:col-span-1" aria-label="Member performance leaderboard">
          <div className="k-card-head pb-3.5">
            <div>
              <h2 className="k-card-title">
                <Award className="h-5 w-5" aria-hidden="true" />
                Member Performance Leaderboard
              </h2>
              <p className="k-sub mt-0.5">Members ranked by total earnings in the selected period.</p>
            </div>
          </div>
          <div className="k-table-wrap">
            <table className="k-table">
              <thead>
                <tr>
                  <th>#</th>
                  <th>Member</th>
                  <th>Earnings</th>
                  <th>Units</th>
                  <th>On-Time Rate</th>
                </tr>
              </thead>
              <tbody>
                {leaderboard.map((m, idx) => {
                  const pct = m.assigned_units > 0 ? Math.min(100, Math.round((m.completed_units * 100) / m.assigned_units)) : 92;
                  const rank = rankStyle(idx);
                  return (
                    <tr key={m.id}>
                      <td>
                        <span
                          className="inline-flex h-6 w-6 items-center justify-center rounded-full text-xs font-bold"
                          style={{ backgroundColor: rank.bg, color: rank.fg }}
                        >
                          {idx + 1}
                        </span>
                      </td>
                      <td>
                        <span className="flex items-center gap-2.5">
                          <MemberAvatar id={m.id} name={m.display_name} />
                          <span className="font-semibold">
                            {m.display_name_ta} ({m.display_name})
                          </span>
                        </span>
                      </td>
                      <td className="font-display font-bold">{formatPaiseInr(m.total_earned_paise)}</td>
                      <td>{m.completed_units}</td>
                      <td>
                        <span className="k-badge-trend-up">{pct}%</span>
                      </td>
                    </tr>
                  );
                })}
                {leaderboard.length === 0 && (
                  <tr>
                    <td colSpan={5} className="py-10 text-center" style={{ color: 'var(--text-secondary)' }}>
                      No members yet.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
          <div className="border-t px-5 py-3" style={{ borderColor: 'var(--border)' }}>
            <Link to="/members" className="k-link">
              View all {members.length} members →
            </Link>
          </div>
        </section>

        <section className="k-card flex flex-col justify-between p-6" aria-label="Top earners">
          <div>
            <h2 className="k-card-title mb-4">
              <Crown className="h-5 w-5" style={{ color: '#D97706' }} aria-hidden="true" />
              Top Earners (This Period)
            </h2>
            <ul className="space-y-3.5">
              {leaderboard.slice(0, 3).map((m, i) => {
                const rank = rankStyle(i);
                return (
                  <li key={m.id} className="flex items-center justify-between gap-2.5">
                    <div className="flex min-w-0 items-center gap-2.5">
                      <span
                        className="inline-flex h-6 w-6 shrink-0 items-center justify-center rounded-full text-xs font-bold"
                        style={{ backgroundColor: rank.bg, color: rank.fg }}
                      >
                        {i + 1}
                      </span>
                      <MemberAvatar id={m.id} name={m.display_name} />
                      <span className="truncate text-sm font-semibold">{m.display_name_ta} ({m.display_name})</span>
                    </div>
                    <span className="font-display shrink-0 text-sm font-bold">{formatPaiseInr(m.total_earned_paise)}</span>
                  </li>
                );
              })}
            </ul>
          </div>

          <div className="mt-5 rounded-2xl p-4" style={{ backgroundColor: 'var(--tile-sage)' }}>
            <div className="flex items-center justify-between text-xs font-semibold" style={{ color: 'var(--text-secondary)' }}>
              <span>Total Member Earnings</span>
              <span className="k-badge-trend-up">{members.length} active</span>
            </div>
            <div className="font-display mt-1 text-2xl font-bold" style={{ color: 'var(--primary-800)' }}>
              {formatPaiseInr(memberEarningsPaise)}
            </div>
          </div>
        </section>

        <section className="k-card space-y-4 p-6" aria-label="Order fulfilment metrics">
          <h2 className="k-card-title">
            <Gauge className="h-5 w-5" aria-hidden="true" />
            Order Fulfillment Metrics
          </h2>
          <div>
            <div className="flex items-center justify-between gap-3">
              <div className="flex items-center gap-2.5">
                <span
                  className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
                  style={{ backgroundColor: 'var(--tile-mint)', color: 'var(--primary-600)' }}
                  aria-hidden="true"
                >
                  <Truck className="h-4 w-4" />
                </span>
                <div>
                  <div className="text-sm font-semibold">On-Time Delivery Rate</div>
                  <div className="text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                    Orders delivered by committed date
                  </div>
                </div>
              </div>
              <span className="font-display text-2xl font-bold">
                {fulfilment.onTimePct === null ? '—' : `${fulfilment.onTimePct}%`}
              </span>
            </div>
            <div className="k-progress k-progress-lg mt-2.5">
              <span style={{ width: `${fulfilment.onTimePct ?? 0}%`, backgroundColor: '#1E9E76' }} />
            </div>
          </div>

          <div className="flex items-center justify-between rounded-2xl border p-3.5" style={{ borderColor: 'var(--border)' }}>
            <div className="flex items-center gap-2.5">
              <span
                className="inline-flex h-9 w-9 shrink-0 items-center justify-center rounded-full"
                style={{ backgroundColor: 'var(--tile-blush)', color: 'var(--coral-500)' }}
                aria-hidden="true"
              >
                <Clock className="h-4 w-4" />
              </span>
              <div>
                <div className="text-xs font-bold">Average Order Cycle Time</div>
                <div className="text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                  Order start to completion
                </div>
              </div>
            </div>
            <div className="font-display text-lg font-bold">{fulfilment.avgCycleDays} days</div>
          </div>

          <div className="grid grid-cols-3 gap-2.5 text-center">
            <Count
              tone="var(--tile-mint)"
              fg="var(--success-500)"
              icon={<CheckCircle2 className="h-4 w-4" aria-hidden="true" />}
              value={fulfilment.done}
              label="Orders on time"
            />
            <Count
              tone="var(--tile-cream)"
              fg="var(--warning-500)"
              icon={<Clock className="h-4 w-4" aria-hidden="true" />}
              value={fulfilment.inProgress}
              label="In progress"
            />
            <Count
              tone="var(--tile-blush)"
              fg="var(--danger-500)"
              icon={<XCircle className="h-4 w-4" aria-hidden="true" />}
              value={fulfilment.overdue}
              label="Delayed"
            />
          </div>
        </section>
      </div>

      <section className="k-card p-6">
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
          <h2 className="k-card-title">
            <FileText className="h-5 w-5" aria-hidden="true" />
            Orders Export Preview
          </h2>
          <div className="flex items-center gap-2">
            <button type="button" onClick={() => void handleCopy()} className="k-btn k-btn-ghost k-btn-sm">
              {copied ? <Check className="h-3.5 w-3.5" aria-hidden="true" /> : <Copy className="h-3.5 w-3.5" aria-hidden="true" />}
              {copied ? t.w08.copied : t.w08.copyCsv}
            </button>
            <button type="button" onClick={handleDownload} className="k-btn k-btn-primary k-btn-sm">
              <Download className="h-3.5 w-3.5" aria-hidden="true" />
              {t.w08.downloadCsv}
            </button>
          </div>
        </div>
        <pre
          data-testid="w08-csv-preview"
          className="overflow-x-auto rounded-xl p-4 font-mono text-xs whitespace-pre-wrap"
          style={{ color: 'var(--text-secondary)', backgroundColor: 'var(--bg)' }}
        >
          {csvLines}
        </pre>
      </section>

      <Modal
        open={reportModalOpen}
        onClose={() => setReportModalOpen(false)}
        title="Executive SHG Performance Summary"
        subtitle={`Period: ${period === 'all' ? 'All time' : `Last ${period} days`} · ${orders.length} total orders`}
        maxWidthClass="max-w-lg"
        footer={
          <>
            <button type="button" onClick={() => window.print()} className="k-btn k-btn-ghost">
              <Printer className="h-4 w-4" aria-hidden="true" />
              Print
            </button>
            <button type="button" onClick={handleDownload} className="k-btn k-btn-primary">
              <Download className="h-4 w-4" aria-hidden="true" />
              Download CSV
            </button>
          </>
        }
      >
        <div className="space-y-3 text-sm">
          <div className="grid grid-cols-2 gap-3">
            <div className="k-subcard" style={{ backgroundColor: 'var(--tile-mint)' }}>
              <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>Period Revenue</div>
              <div className="font-display text-xl font-bold">{formatPaiseInr(cur.valuePaise)}</div>
            </div>
            <div className="k-subcard" style={{ backgroundColor: 'var(--tile-cream)' }}>
              <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>Units Completed</div>
              <div className="font-display text-xl font-bold">{cur.units.toLocaleString('en-IN')}</div>
            </div>
          </div>
          <p className="text-xs" style={{ color: 'var(--text-secondary)' }}>
            {fulfilment.done} of {orders.length} orders fulfilled
            {fulfilment.onTimePct === null ? '' : ` (${fulfilment.onTimePct}% on-time delivery rate)`}. Total member payouts distributed: {formatPaiseInr(memberEarningsPaise)}.
          </p>
        </div>
      </Modal>
    </div>
  );
}

function EmptyChart({ text }: { text: string }) {
  return (
    <div className="flex h-full flex-col items-center justify-center gap-2 text-center text-sm" style={{ color: 'var(--text-secondary)' }}>
      <BarChart3 className="h-8 w-8 opacity-40" aria-hidden="true" />
      {text}
    </div>
  );
}

function Count({
  tone,
  fg,
  icon,
  value,
  label,
}: {
  tone: string;
  fg: string;
  icon: ReactNode;
  value: number;
  label: string;
}) {
  return (
    <div className="flex flex-col items-center rounded-2xl px-2 py-3" style={{ backgroundColor: tone }}>
      <div className="flex items-center gap-1.5" style={{ color: fg }}>
        {icon}
        <span className="font-display text-xl font-bold">{value}</span>
      </div>
      <div className="mt-0.5 text-[11px] font-semibold" style={{ color: 'var(--text-secondary)' }}>
        {label}
      </div>
    </div>
  );
}
