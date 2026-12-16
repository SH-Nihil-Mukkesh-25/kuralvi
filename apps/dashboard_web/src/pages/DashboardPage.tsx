import { useQueries, useQuery, useQueryClient } from '@tanstack/react-query';
import {
  createColumnHelper,
  flexRender,
  getCoreRowModel,
  getSortedRowModel,
  type SortingState,
  useReactTable,
} from '@tanstack/react-table';
import {
  Activity,
  ArrowRight,
  ArrowUpDown,
  BarChart3,
  Bot,
  CalendarDays,
  CalendarRange,
  Check,
  CheckCircle2,
  ChevronRight,
  CreditCard,
  MessageSquare,
  Package,
  PackagePlus,
  Plus,
  RefreshCw,
  Sparkles,
  Target,
  TrendingUp,
  UserPlus,
  Users,
  Wallet,
  X,
} from 'lucide-react';
import { useMemo, useState, type FormEvent, type ReactNode } from 'react';
import { useNavigate, useOutletContext } from 'react-router-dom';
import {
  Bar,
  CartesianGrid,
  ComposedChart,
  Legend,
  Line,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from 'recharts';
import type { DashboardOrderSummaryDto, DashboardProgressRowDto } from '../api/types';
import { AgentAutopilotPanel } from '../components/AgentAutopilotPanel';
import type { ShellOutletContext } from '../components/DashboardShell';
import { KpiTile } from '../components/KpiTile';
import { MemberAvatar } from '../components/MemberAvatar';
import { Modal } from '../components/Modal';
import { PageHeader } from '../components/PageHeader';
import { ProductThumbnail } from '../components/ProductThumbnail';
import { StatusChip } from '../components/StatusChip';
import { useApp } from '../context/AppContext';
import { formatPaiseInr, formatTimeHms } from '../domain/money';
import { memberPayouts } from '../domain/payouts';
import { daysLeftLabel, formatDeadline, orderStatusKind, paiseToRupees } from '../domain/orderView';
import { getTranslations } from '../i18n/translations';

/** Optional per-column class (e.g. hide a low-priority column on narrow screens). */
const columnClass = (meta: unknown): string | undefined => (meta as { className?: string } | undefined)?.className;


/** Rows shown before "Show all" so the card grows with the page instead of scrolling inside itself. */
const PRODUCTION_PREVIEW_ROWS = 6;

const columnHelper = createColumnHelper<DashboardProgressRowDto>();
const TREND_MONTHS = 6;

interface TrendPoint {
  key: string;
  label: string;
  units: number;
  revenue: number;
}

function buildTrend(orders: DashboardOrderSummaryDto[]): TrendPoint[] {
  if (orders.length === 0) return [];
  const buckets = new Map<string, { units: number; valuePaise: number }>();
  let latest = 0;
  for (const o of orders) {
    const d = new Date(o.created_at);
    if (Number.isNaN(d.getTime())) continue;
    latest = Math.max(latest, o.created_at);
    const key = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
    const cur = buckets.get(key) ?? { units: 0, valuePaise: 0 };
    cur.units += o.completed_units;
    cur.valuePaise += o.quantity > 0 ? Math.trunc((o.order_value_paise * o.completed_units) / o.quantity) : 0;
    buckets.set(key, cur);
  }
  const anchor = new Date(latest || Date.now());
  const points: TrendPoint[] = [];
  for (let i = TREND_MONTHS - 1; i >= 0; i -= 1) {
    const d = new Date(anchor.getFullYear(), anchor.getMonth() - i, 1);
    const key = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`;
    const b = buckets.get(key);
    points.push({
      key,
      label: d.toLocaleDateString('en-IN', { month: 'short' }),
      units: b?.units ?? 0,
      revenue: paiseToRupees(b?.valuePaise ?? 0),
    });
  }
  return points;
}

function CardHead({
  icon,
  title,
  action,
}: {
  icon: ReactNode;
  title: string;
  action?: { label: string; onClick: () => void };
}) {
  return (
    <div className="k-card-head">
      <h2 className="k-card-title">
        {icon}
        {title}
      </h2>
      {action && (
        <button type="button" onClick={action.onClick} className="k-link">
          {action.label}
          <ArrowRight className="h-3.5 w-3.5" aria-hidden="true" />
        </button>
      )}
    </div>
  );
}

function activityVisual(action: string, actorKind: string): {
  dot: string;
  bg: string;
  fg: string;
  icon: 'bot' | 'plus' | 'users' | 'wallet' | 'check';
} {
  const a = action.toLowerCase();
  if (actorKind === 'agent') {
    return { dot: '#2458B8', bg: '#E5EEFD', fg: '#2458B8', icon: 'bot' };
  }
  if (a.includes('create') || a.includes('new_order')) {
    return { dot: '#F2A31B', bg: '#FFF3DC', fg: '#945700', icon: 'plus' };
  }
  if (a.includes('allocat') || a.includes('reassign')) {
    return { dot: '#EC5D4C', bg: '#FDE8E5', fg: '#C94335', icon: 'users' };
  }
  if (a.includes('pay') || a.includes('release') || a.includes('ledger')) {
    return { dot: '#D97706', bg: '#FEF3C7', fg: '#92400E', icon: 'wallet' };
  }
  return { dot: '#156E44', bg: '#DCF4E7', fg: '#156E44', icon: 'check' };
}

const MAX_UNPAID_ROWS = 4;

export function DashboardPage() {
  const { api, session, locale, isOnline, pollingIntervalMs } = useApp();
  const { openAi, openLiveVoice } = useOutletContext<ShellOutletContext>();
  const t = getTranslations(locale);
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const isTa = locale === 'ta';
  const [sorting, setSorting] = useState<SortingState>([]);

  const [logRow, setLogRow] = useState<DashboardProgressRowDto | null>(null);
  const [logUnits, setLogUnits] = useState('10');
  const [logDate, setLogDate] = useState(() => new Date().toISOString().slice(0, 10));
  const [logBusy, setLogBusy] = useState(false);
  const [propBusyId, setPropBusyId] = useState<string | null>(null);

  const { data, isLoading, error, refetch, isFetching } = useQuery({
    queryKey: ['dashboard-summary'],
    queryFn: () => api.getSummary(),
    enabled: Boolean(session) && isOnline,
    refetchInterval: isOnline ? pollingIntervalMs : false,
  });

  const { data: orders = [] } = useQuery({
    queryKey: ['dashboard-orders'],
    queryFn: () => api.getOrders(),
    enabled: Boolean(session),
  });

  const { data: ledgers } = useQuery({
    queryKey: ['dashboard-ledgers'],
    queryFn: () => api.getLedgers(),
    enabled: Boolean(session),
  });

  const { data: members = [] } = useQuery({
    queryKey: ['dashboard-members'],
    queryFn: () => api.getMembers(),
    enabled: Boolean(session),
  });

  const awaitingPayout = useMemo(
    () => (ledgers?.items ?? []).filter((l) => l.payout_batch?.status !== 'done').slice(0, 4),
    [ledgers],
  );

  const ledgersWithDues = useMemo(
    () =>
      (ledgers?.items ?? []).filter((l) => {
        const paid = (l.payout_batch?.txns ?? [])
          .filter((t) => t.status === 'done')
          .reduce((sum, t) => sum + t.amount_paise, 0);
        return l.total_net_paise > paid;
      }),
    [ledgers],
  );

  const orderLedgers = useQueries({
    queries: ledgersWithDues.map((l) => ({
      queryKey: ['order-ledger', l.order_id],
      queryFn: () => api.getOrderLedger(l.order_id),
      enabled: Boolean(session),
    })),
    combine: (results) => results.map((res) => res.data),
  });

  const memberById = useMemo(() => new Map(members.map((m) => [m.id, m])), [members]);
  const orderById = useMemo(() => new Map(orders.map((o) => [o.id, o])), [orders]);

  const unpaidMemberRows = useMemo(
    () =>
      ledgersWithDues.flatMap((ledger, i) => {
        const payouts = memberPayouts(
          orderLedgers[i]?.lines ?? [],
          ledger.payout_batch?.txns ?? [],
        );
        return [...payouts.values()]
          .filter((p) => p.outstandingPaise > 0)
          .map((p) => {
            const m = memberById.get(p.memberId);
            return {
              ledgerId: ledger.ledger_id,
              memberId: p.memberId,
              name: m ? (isTa ? m.display_name_ta : m.display_name) : p.memberId,
              amountPaise: p.outstandingPaise,
              orderLabel: orderById.get(ledger.order_id)?.buyer_name ?? ledger.product_name,
            };
          });
      }),
    [ledgersWithDues, orderLedgers, memberById, orderById, isTa],
  );
  const unpaidMemberCount = new Set(unpaidMemberRows.map((r) => r.memberId)).size;

  const rows = useMemo(() => data?.production_progress ?? [], [data]);
  const [showAllRows, setShowAllRows] = useState(false);
  const trend = useMemo(() => buildTrend(orders), [orders]);
  const hasTrend = trend.some((p) => p.units > 0 || p.revenue > 0);

  const dueSoon = useMemo(
    () =>
      orders
        .filter((o) => o.status !== 'paid' && o.status !== 'completed')
        .sort((a, b) => a.deadline.localeCompare(b.deadline))
        .slice(0, 4),
    [orders],
  );

  const totals = useMemo(() => {
    const assigned = rows.reduce((sum, r) => sum + r.assigned_units, 0);
    const done = rows.reduce((sum, r) => sum + r.completed_units, 0);
    const membersCount = new Set(rows.map((r) => r.member_id)).size;
    const behind = rows.filter((r) => r.risk !== 'on_track').length;
    const slowest = rows.reduce<number | null>(
      (max, r) => (r.eta_days !== null && (max === null || r.eta_days > max) ? r.eta_days : max),
      null,
    );
    const pct = assigned > 0 ? Math.min(100, Math.round((done * 100) / assigned)) : 0;
    return { assigned, done, members: membersCount, behind, slowest, pct };
  }, [rows]);

  async function handleLogProgress(e: FormEvent) {
    e.preventDefault();
    if (!logRow || logBusy) return;
    const unitsNum = Math.max(1, Number.parseInt(logUnits, 10) || 0);
    setLogBusy(true);
    try {
      await api.recordProgress(logRow.order_id, {
        member_id: logRow.member_id,
        units: unitsNum,
        work_date: logDate,
      });
      setLogRow(null);
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-orders'] }),
        queryClient.invalidateQueries({ queryKey: ['order-detail', logRow.order_id] }),
      ]);
    } finally {
      setLogBusy(false);
    }
  }

  async function handleProposalDecision(id: string, decision: 'approved' | 'dismissed') {
    if (propBusyId) return;
    setPropBusyId(id);
    try {
      await api.decideProposal(id, decision);
      await queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] });
    } finally {
      setPropBusyId(null);
    }
  }

  const columns = useMemo(
    () => [
      columnHelper.accessor((r) => (isTa ? r.display_name_ta : r.display_name), {
        id: 'member',
        header: 'Member',
        cell: (info) => {
          const r = info.row.original;
          return (
            <div className="flex items-center gap-2.5">
              <MemberAvatar id={r.member_id} name={r.display_name} />
              <div>
                <div className="font-semibold" style={{ color: 'var(--text-primary)' }}>
                  {isTa ? r.display_name_ta : r.display_name}
                </div>
                <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                  {r.product_name}
                </div>
              </div>
            </div>
          );
        },
      }),
      columnHelper.accessor('completed_units', {
        header: 'Done / Assigned',
        cell: (info) => {
          const r = info.row.original;
          const pct = r.assigned_units > 0 ? Math.min(100, Math.round((r.completed_units * 100) / r.assigned_units)) : 0;
          return (
            <div className="flex min-w-[150px] items-center gap-3">
              <span className="font-display w-16 text-sm font-bold">
                {r.completed_units} / {r.assigned_units}
              </span>
              <div className="k-progress flex-1">
                <span style={{ width: `${pct}%` }} />
              </div>
            </div>
          );
        },
      }),
      columnHelper.accessor((r) => r.eta_days ?? 999, {
        id: 'eta',
        header: 'Forecast ETA',
        meta: { className: 'hidden xl:table-cell' },
        cell: (info) => {
          const r = info.row.original;
          return <span>{r.eta_days === null ? '—' : `${r.eta_days}d (due ${r.days_remaining}d)`}</span>;
        },
      }),
      columnHelper.accessor('risk', {
        header: 'Status',
        cell: (info) => <StatusChip kind={info.getValue() === 'on_track' ? 'onTrack' : 'behind'} />,
      }),
      columnHelper.display({
        id: 'log',
        header: 'Action',
        cell: (info) => (
          <button
            type="button"
            className="k-btn k-btn-ghost k-btn-sm"
            onClick={(e) => {
              e.stopPropagation();
              setLogRow(info.row.original);
              setLogUnits('10');
            }}
          >
            <Plus className="h-3.5 w-3.5" aria-hidden="true" />
            Log
          </button>
        ),
      }),
    ],
    [isTa],
  );

  const table = useReactTable({
    data: rows,
    columns,
    state: { sorting },
    onSortingChange: setSorting,
    getCoreRowModel: getCoreRowModel(),
    getSortedRowModel: getSortedRowModel(),
  });

  if (isLoading && !data) {
    return (
      <div className="k-page" aria-busy="true" aria-label="Loading dashboard summary">
        <div className="k-skeleton h-12 w-72" />
        <div className="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-4">
          {[0, 1, 2, 3].map((i) => (
            <div key={i} className="k-skeleton h-28" />
          ))}
        </div>
        <div className="k-skeleton h-72" />
      </div>
    );
  }

  if (error && !data) {
    return (
      <div className="k-card mx-auto max-w-md p-6 text-center">
        <p className="text-sm" style={{ color: 'var(--text-primary)' }}>
          Unable to load dashboard: {error instanceof Error ? error.message : String(error)}
        </p>
        <button type="button" onClick={() => void refetch()} className="k-btn k-btn-primary mt-4">
          Retry
        </button>
      </div>
    );
  }

  const kpis = data?.kpis;
  const firstName = (session?.displayName ?? '').replace(/\(.*?\)/g, '').trim().split(/\s+/)[0] ?? '';
  const todayLabel = new Date().toLocaleDateString('en-IN', {
    weekday: 'short',
    day: '2-digit',
    month: 'short',
    year: 'numeric',
  });

  const aiLine =
    rows.length === 0
      ? 'No active assignments yet. Create an order to get a forecast.'
      : totals.behind > 0
        ? `${totals.behind} of ${rows.length} assignments are behind. Ask for a reassignment plan.`
        : totals.slowest !== null
          ? `On track! At the current pace, active goals complete in about ${totals.slowest} days.`
          : 'Everyone is on pace.';

  return (
    <div className="k-page">
      <PageHeader
        title={`${t.w02.title}, ${firstName || (isTa ? 'தலைவர்' : 'Leader')}!`}
        titleTrailing={
          <span aria-hidden="true" className="text-2xl leading-none">
            👋
          </span>
        }
        subtitle={`Here's how ${data?.group.name ?? 'Mullai SHG'} is doing today · ${totals.members} active members contributing`}
        actions={
          <>
            <span className="k-btn k-btn-ghost pointer-events-none">
              <CalendarDays className="h-4 w-4" aria-hidden="true" />
              {todayLabel}
            </span>
            <button
              type="button"
              onClick={() => navigate('/orders?new=1')}
              className="k-btn k-btn-coral"
            >
              <Plus className="h-4 w-4" aria-hidden="true" />
              New Order
            </button>
            <button
              type="button"
              onClick={() => void refetch()}
              disabled={!isOnline || isFetching}
              title={t.w02.refreshLabel}
              aria-label={t.w02.refreshLabel}
              className="k-btn k-btn-ghost w-10 px-0"
            >
              <RefreshCw className={`h-4 w-4 ${isFetching ? 'animate-spin' : ''}`} aria-hidden="true" />
            </button>
          </>
        }
      />

      <div className="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-4">
        <KpiTile
          data-testid="w02-kpi-active-orders"
          tone="mint"
          label={t.w02.kpiActiveOrders}
          value={String(kpis?.active_orders_count ?? 0)}
          subline={`${totals.members} members working`}
          icon={<Package className="h-6 w-6" aria-hidden="true" />}
          onClick={() => navigate('/orders')}
        />
        <KpiTile
          data-testid="w02-kpi-progress"
          tone="aqua"
          label={t.w02.kpiProgress}
          value={`${kpis?.group_progress_pct ?? 0}%`}
          delta={totals.behind > 0 ? `${totals.behind} behind` : 'On pace'}
          subline={`${totals.done} of ${totals.assigned} units done`}
          icon={<TrendingUp className="h-6 w-6" aria-hidden="true" />}
          onClick={() => navigate('/orders')}
        />
        <KpiTile
          data-testid="w02-kpi-pending"
          tone="peach"
          label={t.w02.kpiPending}
          value={formatPaiseInr(kpis?.pending_payments_paise ?? 0)}
          valueColor="var(--money-pending)"
          subline={`${unpaidMemberCount || awaitingPayout.length} pending · Ready for UPI`}
          icon={<Wallet className="h-6 w-6" aria-hidden="true" />}
          onClick={() => navigate('/finance')}
        />
        <KpiTile
          data-testid="w02-kpi-earnings"
          tone="sage"
          label={t.w02.kpiEarnings}
          value={formatPaiseInr(kpis?.total_earnings_month_paise ?? 0)}
          subline={`Order revenue, last 30 days: ${formatPaiseInr(kpis?.revenue_month_paise ?? 0)}`}
          icon={<BarChart3 className="h-6 w-6" aria-hidden="true" />}
          onClick={() => navigate('/reports')}
        />
      </div>

      <AgentAutopilotPanel onStartVoiceCall={openLiveVoice} />

      <div className="grid grid-cols-1 gap-6 xl:grid-cols-[minmax(0,1fr)_360px]">
        <section className="k-card pb-5" aria-label="Production and revenue trend">
          <CardHead
            icon={<BarChart3 className="h-5 w-5" aria-hidden="true" />}
            title="Production & Revenue Trend (Last 6 Months)"
            action={{ label: 'Analytics', onClick: () => navigate('/reports') }}
          />
          <div className="mt-3 h-[272px] px-4">
            {hasTrend ? (
              <ResponsiveContainer width="100%" height="100%">
                <ComposedChart data={trend} margin={{ top: 14, right: 10, left: 0, bottom: 0 }}>
                  <CartesianGrid vertical={false} stroke="#efe9de" />
                  <XAxis dataKey="label" tickLine={false} axisLine={false} tick={{ fontSize: 12, fill: '#5C6862' }} />
                  <YAxis yAxisId="u" tickLine={false} axisLine={false} tick={{ fontSize: 12, fill: '#5C6862' }} width={46} />
                  <YAxis
                    yAxisId="r"
                    orientation="right"
                    tickLine={false}
                    axisLine={false}
                    tick={{ fontSize: 12, fill: '#5C6862' }}
                    width={68}
                    tickFormatter={(v: number) => formatPaiseInr(v * 100)}
                  />
                  <Tooltip
                    formatter={(v, name) =>
                      name === 'Revenue (₹)' ? formatPaiseInr(Number(v) * 100) : `${v} units`
                    }
                  />
                  <Legend iconType="circle" />
                  <Bar yAxisId="u" dataKey="units" name="Units Produced" fill="#1E9E76" radius={[8, 8, 0, 0]} maxBarSize={44} />
                  <Line
                    yAxisId="r"
                    dataKey="revenue"
                    name="Revenue (₹)"
                    stroke="#EC5D4C"
                    strokeWidth={2.5}
                    dot={{ r: 4, fill: '#fff', stroke: '#EC5D4C', strokeWidth: 2.2 }}
                  />
                </ComposedChart>
              </ResponsiveContainer>
            ) : (
              <div className="flex h-full flex-col items-center justify-center gap-2 text-center text-sm" style={{ color: 'var(--text-secondary)' }}>
                <BarChart3 className="h-8 w-8 opacity-40" aria-hidden="true" />
                No finished units yet. The trend appears after the first progress report.
              </div>
            )}
          </div>
        </section>

        <div className="flex flex-col gap-4">
          <section className="k-card p-5">
            <div className="flex items-center gap-3.5">
              <span
                className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-full"
                style={{ backgroundColor: 'var(--coral-100)', color: 'var(--coral-500)' }}
                aria-hidden="true"
              >
                <Target className="h-6 w-6" />
              </span>
              <div>
                <h2 className="text-xs font-bold" style={{ color: 'var(--text-secondary)' }}>
                  This Month&apos;s Goal
                </h2>
                <div className="font-display text-2xl leading-tight font-bold">
                  {totals.assigned.toLocaleString('en-IN')} units
                </div>
              </div>
            </div>
            <div className="k-progress k-progress-lg mt-3.5">
              <span style={{ width: `${totals.pct}%`, backgroundColor: '#1E9E76' }} />
            </div>
            <div className="mt-2 text-xs font-semibold" style={{ color: 'var(--text-secondary)' }}>
              {totals.done.toLocaleString('en-IN')} / {totals.assigned.toLocaleString('en-IN')} units ({totals.pct}%)
            </div>
          </section>

          <button
            type="button"
            onClick={openAi}
            className="k-card flex items-start gap-3.5 border p-5 text-left transition-colors hover:bg-[#ddf2e7]"
            style={{ backgroundColor: 'var(--tile-mint)', borderColor: '#CBEBD9' }}
          >
            <Sparkles className="mt-0.5 h-5 w-5 shrink-0" style={{ color: 'var(--primary-600)' }} aria-hidden="true" />
            <span className="flex-1">
              <span className="block text-sm font-bold" style={{ color: 'var(--text-primary)' }}>
                AI Coordinator
              </span>
              <span className="mt-1 block text-xs leading-relaxed" style={{ color: 'var(--text-secondary)' }}>
                {aiLine}
              </span>
            </span>
            <ChevronRight className="mt-1 h-4 w-4 shrink-0 opacity-60" aria-hidden="true" />
          </button>

          <div className="grid grid-cols-2 gap-3">
            <button
              type="button"
              onClick={() => navigate('/orders?new=1')}
              className="k-subcard flex items-center gap-2.5 text-left text-xs font-bold transition-colors hover:bg-[#eef7f2]"
            >
              <PackagePlus className="h-4 w-4 shrink-0" style={{ color: 'var(--coral-500)' }} aria-hidden="true" />
              Create Order
            </button>
            <button
              type="button"
              onClick={() => navigate('/finance')}
              className="k-subcard flex items-center gap-2.5 text-left text-xs font-bold transition-colors hover:bg-[#eef7f2]"
            >
              <CreditCard className="h-4 w-4 shrink-0" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
              Pay Members
            </button>
            <button
              type="button"
              onClick={() => navigate('/members')}
              className="k-subcard flex items-center gap-2.5 text-left text-xs font-bold transition-colors hover:bg-[#eef7f2]"
            >
              <UserPlus className="h-4 w-4 shrink-0" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
              Add Member
            </button>
            <button
              type="button"
              onClick={() => navigate('/announcements')}
              className="k-subcard flex items-center gap-2.5 text-left text-xs font-bold transition-colors hover:bg-[#eef7f2]"
            >
              <MessageSquare className="h-4 w-4 shrink-0" style={{ color: 'var(--info-500)' }} aria-hidden="true" />
              Broadcast
            </button>
          </div>
        </div>
      </div>

      <div className="grid grid-cols-1 items-start gap-6 lg:grid-cols-2 min-[1700px]:grid-cols-[1.2fr_1fr_0.9fr]">
        <section className="k-card pb-3" aria-label="Orders due soon">
          <CardHead
            icon={<CalendarRange className="h-5 w-5" aria-hidden="true" />}
            title="Orders Due Soon"
            action={{ label: 'View All', onClick: () => navigate('/orders') }}
          />
          <div className="k-table-wrap mt-3">
            <table className="k-table">
              <thead>
                <tr>
                  <th>Client &amp; Order</th>
                  <th className="text-right">Due</th>
                </tr>
              </thead>
              <tbody>
                {dueSoon.map((o) => {
                  const st = orderStatusKind(o);
                  return (
                    <tr key={o.id} data-clickable="true" onClick={() => navigate(`/orders/${o.id}`)}>
                      <td className="k-td-fluid">
                        <div className="flex items-center gap-2.5">
                          <ProductThumbnail productName={o.product_name} size="sm" />
                          <div className="min-w-0">
                            <div className="truncate font-semibold">{o.buyer_name}</div>
                            <div className="truncate text-xs" style={{ color: 'var(--text-secondary)' }}>
                              {isTa ? o.product_name_ta : o.product_name} · {o.quantity} units
                            </div>
                          </div>
                        </div>
                      </td>
                      <td className="w-[1%] text-right">
                        <StatusChip kind={st.kind} label={st.label} />
                        <div className="mt-1 text-[11px] whitespace-nowrap" style={{ color: 'var(--text-secondary)' }}>
                          {formatDeadline(o.deadline)} · {daysLeftLabel(o.deadline)}
                        </div>
                      </td>
                    </tr>
                  );
                })}
                {dueSoon.length === 0 && (
                  <tr>
                    <td colSpan={2} className="py-8 text-center" style={{ color: 'var(--text-secondary)' }}>
                      No open orders. Create one from Clients &amp; Orders.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </section>

        <section className="k-card pb-3" aria-label="Pending payments">
          <CardHead
            icon={<Wallet className="h-5 w-5" aria-hidden="true" />}
            title="Pending Payments"
            action={{ label: 'View All', onClick: () => navigate('/finance') }}
          />
          <div className="k-table-wrap mt-3">
            <table className="k-table">
              <thead>
                <tr>
                  <th>Member</th>
                  <th className="text-right">Amount</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {unpaidMemberRows.length > 0 ? (
                  unpaidMemberRows.slice(0, MAX_UNPAID_ROWS).map((row) => (
                    <tr key={`${row.ledgerId}_${row.memberId}`}>
                      <td className="k-td-fluid">
                        <div className="flex min-w-0 items-center gap-2.5">
                          <MemberAvatar id={row.memberId} name={row.name} />
                          <div className="min-w-0">
                            <div className="truncate font-semibold">{row.name}</div>
                            <div className="truncate text-xs" style={{ color: 'var(--text-secondary)' }}>
                              {row.orderLabel}
                            </div>
                          </div>
                        </div>
                      </td>
                      <td className="font-display text-right font-bold whitespace-nowrap">{formatPaiseInr(row.amountPaise)}</td>
                      <td className="w-[1%] text-right">
                        <button
                          type="button"
                          className="k-btn k-btn-primary k-btn-sm"
                          onClick={() => navigate(`/finance/${row.ledgerId}?pay=${row.memberId}`)}
                        >
                          Pay now
                        </button>
                      </td>
                    </tr>
                  ))
                ) : awaitingPayout.length > 0 ? (
                  awaitingPayout.map((l) => (
                    <tr key={l.ledger_id}>
                      <td>
                        <div className="font-semibold">{l.product_name}</div>
                        <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                          {l.quorum.allowed ? 'Ready for UPI' : `Missing: ${l.quorum.missing.join(', ') || 'checks'}`}
                        </div>
                      </td>
                      <td className="font-display font-bold">{formatPaiseInr(l.total_net_paise)}</td>
                      <td className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                        {l.order_id}
                      </td>
                      <td className="text-right">
                        <button
                          type="button"
                          className="k-btn k-btn-primary k-btn-sm"
                          onClick={() => navigate(`/finance/${l.ledger_id}`)}
                        >
                          {l.quorum.allowed ? 'Pay now' : 'Review'}
                        </button>
                      </td>
                    </tr>
                  ))
                ) : (
                  <tr>
                    <td colSpan={4} className="py-8 text-center" style={{ color: 'var(--text-secondary)' }}>
                      Nothing waiting. Every ledger is paid.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </section>

        <section className="k-card pb-5 lg:col-span-2 min-[1700px]:col-span-1" aria-label="Recent activity">
          <CardHead
            icon={<Activity className="h-5 w-5" aria-hidden="true" />}
            title={t.w02.recentActivity}
            action={{ label: 'View All', onClick: () => navigate('/audit') }}
          />
          {(data?.recent_activity ?? []).length === 0 ? (
            <p className="px-6 py-8 text-center text-sm" style={{ color: 'var(--text-secondary)' }}>
              {t.w02.noAudit}
            </p>
          ) : (
            <div className="relative mt-4 px-5">
              <div
                className="pointer-events-none absolute top-4 bottom-4 left-[29px] w-px"
                style={{ backgroundColor: 'var(--border)' }}
                aria-hidden="true"
              />
              <ul className="space-y-4">
                {data!.recent_activity.slice(0, 5).map((act) => {
                  const vis = activityVisual(act.action, act.actor_kind);
                  return (
                    <li key={act.id} className="relative flex items-start gap-3">
                      <span
                        className="relative z-10 mt-2.5 h-2.5 w-2.5 shrink-0 rounded-full ring-4 ring-white"
                        style={{ backgroundColor: vis.dot }}
                        aria-hidden="true"
                      />
                      <span
                        className="mt-0.5 inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-full"
                        style={{ backgroundColor: vis.bg, color: vis.fg }}
                        aria-hidden="true"
                      >
                        {vis.icon === 'bot' ? (
                          <Bot className="h-4 w-4" />
                        ) : vis.icon === 'plus' ? (
                          <Plus className="h-4 w-4" />
                        ) : vis.icon === 'users' ? (
                          <Users className="h-4 w-4" />
                        ) : vis.icon === 'wallet' ? (
                          <Wallet className="h-4 w-4" />
                        ) : (
                          <Check className="h-4 w-4" />
                        )}
                      </span>
                      <div className="min-w-0 flex-1">
                        <div className="truncate text-sm font-semibold" style={{ color: 'var(--text-primary)' }}>
                          {act.actor_name} · {act.action.replace(/_/g, ' ')}
                        </div>
                        <div className="truncate text-xs" style={{ color: 'var(--text-secondary)' }}>
                          {act.entity} {act.entity_id} · {formatTimeHms(act.at)}
                        </div>
                      </div>
                    </li>
                  );
                })}
              </ul>
            </div>
          )}
        </section>
      </div>

      <section className="k-card overflow-hidden">
        <div className="flex items-center justify-between pr-6">
          <CardHead icon={<Users className="h-5 w-5" aria-hidden="true" />} title={t.w02.productionTitle} />
          <span className="mt-5 text-xs font-semibold" style={{ color: 'var(--text-secondary)' }}>
            {rows.length} assignments
          </span>
        </div>
        <div className="k-table-wrap mt-3">
          <table className="k-table">
            <thead>
              {table.getHeaderGroups().map((hg) => (
                <tr key={hg.id}>
                  {hg.headers.map((header) => (
                    <th key={header.id} className={columnClass(header.column.columnDef.meta)}>
                      {header.column.getCanSort() ? (
                        <button type="button" onClick={header.column.getToggleSortingHandler()} className="k-th-btn">
                          {flexRender(header.column.columnDef.header, header.getContext())}
                          <ArrowUpDown className="h-3 w-3 opacity-50" aria-hidden="true" />
                        </button>
                      ) : (
                        flexRender(header.column.columnDef.header, header.getContext())
                      )}
                    </th>
                  ))}
                </tr>
              ))}
            </thead>
            <tbody>
              {table.getRowModel().rows.slice(0, showAllRows ? undefined : PRODUCTION_PREVIEW_ROWS).map((row) => (
                <tr key={row.id} data-clickable="true" onClick={() => navigate(`/orders/${row.original.order_id}`)}>
                  {row.getVisibleCells().map((cell) => (
                    <td key={cell.id} className={columnClass(cell.column.columnDef.meta)}>
                      {flexRender(cell.column.columnDef.cell, cell.getContext())}
                    </td>
                  ))}
                </tr>
              ))}
              {rows.length === 0 && (
                <tr>
                  <td colSpan={5} className="py-8 text-center" style={{ color: 'var(--text-secondary)' }}>
                    No active production assignments.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
        {rows.length > PRODUCTION_PREVIEW_ROWS && (
          <div className="border-t px-6 py-3.5 text-center" style={{ borderColor: 'var(--border)' }}>
            <button type="button" onClick={() => setShowAllRows((v) => !v)} className="k-link">
              {showAllRows ? 'Show fewer' : `Show all ${rows.length} assignments`}
            </button>
          </div>
        )}
      </section>

      {(data?.agent_inbox ?? []).length > 0 && (
        <section className="k-card p-6" aria-label={t.w02.agentInbox}>
          <h2 className="k-card-title mb-3.5">
            <CheckCircle2 className="h-5 w-5" aria-hidden="true" />
            {t.w02.agentInbox}
          </h2>
          <ul className="grid gap-3.5 md:grid-cols-2">
            {data!.agent_inbox.map((prop) => (
              <li
                key={prop.id}
                className="flex flex-col justify-between gap-3 rounded-2xl border p-4"
                style={{ backgroundColor: 'var(--primary-50)', borderColor: 'var(--border)' }}
              >
                <div>
                  <div className="text-sm font-semibold">{isTa ? prop.reason_ta : prop.reason_en}</div>
                  <div className="mt-1 text-xs" style={{ color: 'var(--text-secondary)' }}>
                    {prop.kind} · {prop.order_id ?? 'Group'} · {prop.status}
                  </div>
                </div>
                <div className="flex flex-wrap items-center gap-2">
                  {prop.order_id && (
                    <button
                      type="button"
                      onClick={() => navigate(`/orders/${prop.order_id}`)}
                      className="k-btn k-btn-ghost k-btn-sm"
                    >
                      Inspect
                    </button>
                  )}
                  <button
                    type="button"
                    disabled={propBusyId === prop.id}
                    onClick={() => void handleProposalDecision(prop.id, 'approved')}
                    className="k-btn k-btn-primary k-btn-sm"
                  >
                    <Check className="h-3.5 w-3.5" aria-hidden="true" />
                    Approve
                  </button>
                  <button
                    type="button"
                    disabled={propBusyId === prop.id}
                    onClick={() => void handleProposalDecision(prop.id, 'dismissed')}
                    className="k-btn k-btn-ghost k-btn-sm"
                  >
                    <X className="h-3.5 w-3.5" aria-hidden="true" />
                    Dismiss
                  </button>
                </div>
              </li>
            ))}
          </ul>
        </section>
      )}

      <Modal
        open={Boolean(logRow)}
        onClose={() => setLogRow(null)}
        title="Record Member Progress"
        subtitle={logRow ? `${logRow.display_name} · ${logRow.product_name}` : undefined}
        maxWidthClass="max-w-md"
        footer={
          <>
            <button type="button" onClick={() => setLogRow(null)} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button type="submit" form="home-log-progress-form" disabled={logBusy} className="k-btn k-btn-primary">
              {logBusy ? 'Saving...' : 'Save Progress'}
            </button>
          </>
        }
      >
        <form id="home-log-progress-form" onSubmit={handleLogProgress} className="space-y-3">
          <div>
            <label htmlFor="home-log-units" className="mb-1 block text-xs font-semibold">
              Completed Units Today
            </label>
            <input
              id="home-log-units"
              type="number"
              min={1}
              max={10000}
              required
              value={logUnits}
              onChange={(e) => setLogUnits(e.target.value)}
              className="k-input w-full"
            />
          </div>
          <div>
            <label htmlFor="home-log-date" className="mb-1 block text-xs font-semibold">
              Work Date
            </label>
            <input
              id="home-log-date"
              type="date"
              required
              value={logDate}
              onChange={(e) => setLogDate(e.target.value)}
              className="k-input w-full"
            />
          </div>
        </form>
      </Modal>
    </div>
  );
}
