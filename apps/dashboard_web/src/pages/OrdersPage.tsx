import { useQuery, useQueryClient } from '@tanstack/react-query';
import {
  createColumnHelper,
  flexRender,
  getCoreRowModel,
  getPaginationRowModel,
  getSortedRowModel,
  type SortingState,
  useReactTable,
} from '@tanstack/react-table';
import {
  ArrowUpDown,
  Building2,
  CalendarClock,
  Check,
  CheckCircle2,
  ChevronLeft,
  ChevronRight,
  ClipboardList,
  Layers,
  NotebookPen,
  PackageOpen,
  Plus,
  Search,
  Store,
  Users,
  Wallet,
  X,
} from 'lucide-react';
import { useEffect, useMemo, useState, type FormEvent } from 'react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import type { DashboardOrderDetailDto, DashboardOrderSummaryDto } from '../api/types';
import { KpiTile } from '../components/KpiTile';
import { MemberAvatar } from '../components/MemberAvatar';
import { Modal } from '../components/Modal';
import { PageHeader } from '../components/PageHeader';
import { ProductThumbnail } from '../components/ProductThumbnail';
import { StatusChip } from '../components/StatusChip';
import { useApp } from '../context/AppContext';
import { costOrder, formatPaiseInr } from '../domain/money';
import {
  daysLeftLabel,
  formatDeadline,
  ORDER_PIPELINE,
  orderStatusKind,
  pipelineIndex,
} from '../domain/orderView';
import { getTranslations } from '../i18n/translations';

const columnHelper = createColumnHelper<DashboardOrderSummaryDto>();
const PAGE_SIZE = 5;

type Tab = 'orders' | 'clients';

const STATUS_FROM_PIPELINE = ['draft', 'inProgress', 'completed', 'delivered', 'paid'] as const;

interface ClientRow {
  name: string;
  orders: number;
  revenuePaise: number;
  lastDeadline: string;
}

function OrderPanel({
  order,
  detail,
  loading,
  onClose,
  onOpen,
  onEditAllocation,
  onAdvancePipeline,
  onQuickLog,
  advancing,
}: {
  order: DashboardOrderSummaryDto;
  detail: DashboardOrderDetailDto | undefined;
  loading: boolean;
  onClose: () => void;
  onOpen: () => void;
  onEditAllocation: () => void;
  onAdvancePipeline: (nextStatus: string) => void;
  onQuickLog: (memberId: string, name: string) => void;
  advancing: boolean;
}) {
  const st = orderStatusKind(order);
  const costing = useMemo(() => {
    if (!detail || order.quantity <= 0) return null;
    return costOrder({
      orderValuePaise: order.order_value_paise,
      quantity: order.quantity,
      bomLines: [
        {
          item: 'Materials',
          qtyPerUnitMilli: 1000,
          unitPricePaise: Math.trunc(detail.materials_paise / order.quantity),
        },
      ],
      ratePaisePerUnit: order.rate_paise_per_unit,
      otherFixedPaise: detail.other_expenses_paise,
    });
  }, [detail, order]);

  const profitPaise = costing ? order.order_value_paise - costing.totalCostPaise : 0;
  const marginPct =
    costing && order.order_value_paise > 0 ? Math.round((profitPaise * 100) / order.order_value_paise) : 0;
  const stage = pipelineIndex(order.status);

  return (
    <aside className="k-panel flex max-h-[calc(100vh-145px)] flex-col overflow-hidden" aria-label="Order details">
      <div className="flex items-center justify-between border-b px-5 py-3.5" style={{ borderColor: 'var(--border)' }}>
        <h2 className="text-lg font-bold">Order Details</h2>
        <button type="button" onClick={onClose} aria-label="Close order details" className="rounded-lg p-1.5 hover:bg-black/5">
          <X className="h-5 w-5" />
        </button>
      </div>

      <div className="min-w-0 flex-1 space-y-4 overflow-x-hidden overflow-y-auto p-5">
        <div className="flex items-start gap-3.5">
          <ProductThumbnail productName={order.product_name} size="lg" />
          <div className="min-w-0">
            <div className="flex flex-wrap items-center gap-2">
              <span className="font-display text-base font-bold" style={{ color: 'var(--primary-700)' }}>
                {order.id}
              </span>
              <StatusChip kind={st.kind} label={st.label} />
            </div>
            <div className="mt-0.5 text-base font-bold">{order.product_name}</div>
            <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
              {order.product_name_ta} · {order.quantity} units at {formatPaiseInr(order.rate_paise_per_unit)} each
            </div>
          </div>
        </div>

        <div className="grid grid-cols-2 gap-3">
          <div className="k-subcard">
            <div className="mb-1.5 flex items-center gap-2 text-xs font-bold" style={{ color: 'var(--text-secondary)' }}>
              <Building2 className="h-4 w-4" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
              Client Information
            </div>
            <div className="text-sm font-bold">{order.buyer_name}</div>
            <div className="mt-1 text-xs" style={{ color: 'var(--text-secondary)' }}>
              Value {formatPaiseInr(order.order_value_paise)}
            </div>
          </div>
          <div className="k-subcard" style={{ backgroundColor: 'var(--tile-cream)' }}>
            <div className="mb-1.5 flex items-center gap-2 text-xs font-bold" style={{ color: 'var(--warning-500)' }}>
              <CalendarClock className="h-4 w-4" aria-hidden="true" />
              Deadline
            </div>
            <div className="font-display text-lg font-bold" style={{ color: 'var(--danger-500)' }}>
              {formatDeadline(order.deadline)}
            </div>
            <div className="mt-0.5 text-xs font-bold" style={{ color: 'var(--success-500)' }}>
              {daysLeftLabel(order.deadline)}
            </div>
          </div>
        </div>

        {detail?.notes && (
          <div
            className="flex items-start gap-2 rounded-xl border px-3.5 py-2.5 text-xs"
            style={{ backgroundColor: '#FFFBF0', borderColor: '#F3DFC1', color: 'var(--text-primary)' }}
          >
            <NotebookPen className="mt-0.5 h-3.5 w-3.5 shrink-0" style={{ color: 'var(--warning-500)' }} aria-hidden="true" />
            <span>
              <strong style={{ color: 'var(--warning-500)' }}>Client Notes: </strong>
              {detail.notes}
            </span>
          </div>
        )}

        <div className="k-subcard">
          <div className="mb-2.5 flex items-center justify-between">
            <div className="flex items-center gap-2 text-sm font-bold">
              <Users className="h-4 w-4" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
              Assigned Members ({detail?.member_progress.length ?? 0})
            </div>
            <button type="button" data-testid="w03-edit-alloc-btn" onClick={onEditAllocation} className="k-link">
              Edit Allocation
            </button>
          </div>
          {loading && !detail ? (
            <div className="k-skeleton h-20" />
          ) : (detail?.member_progress.length ?? 0) === 0 ? (
            <p className="py-3 text-center text-xs" style={{ color: 'var(--text-secondary)' }}>
              No members assigned yet. Click Edit Allocation to assign work.
            </p>
          ) : (
            <ul className="space-y-2.5">
              {detail!.member_progress.map((m) => {
                const pct = m.assigned_units > 0 ? Math.min(100, Math.round((m.completed_units * 100) / m.assigned_units)) : 0;
                return (
                  <li key={`${m.member_id}-${m.order_id}`} className="flex items-center gap-2.5">
                    <MemberAvatar id={m.member_id} name={m.display_name} />
                    <div className="min-w-0 flex-1">
                      <div className="flex items-center justify-between gap-2 text-xs">
                        <span className="truncate font-semibold">{m.display_name}</span>
                        <span className="font-display font-bold">
                          {m.completed_units} / {m.assigned_units}
                        </span>
                      </div>
                      <div className="mt-1 flex items-center gap-2">
                        <div className="k-progress flex-1">
                          <span style={{ width: `${pct}%` }} />
                        </div>
                        <span className="w-8 text-right text-[11px] font-semibold">{pct}%</span>
                      </div>
                    </div>
                    <button
                      type="button"
                      title={`Log progress for ${m.display_name}`}
                      onClick={() => onQuickLog(m.member_id, m.display_name)}
                      className="rounded-lg border px-2 py-1 text-[11px] font-bold hover:bg-[#EEF7F2]"
                      style={{ borderColor: 'var(--border)', color: 'var(--primary-600)' }}
                    >
                      + Log
                    </button>
                  </li>
                );
              })}
            </ul>
          )}
        </div>

        <div className="k-subcard">
          <div className="mb-2 flex items-center justify-between text-sm font-bold">
            <span className="flex items-center gap-2">
              <Layers className="h-4 w-4" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
              Overall Progress
            </span>
            <span className="font-display">{order.progress_pct}%</span>
          </div>
          <div className="k-progress k-progress-lg">
            <span style={{ width: `${Math.min(100, order.progress_pct)}%` }} />
          </div>
          <div className="mt-1.5 text-xs" style={{ color: 'var(--text-secondary)' }}>
            {order.completed_units} / {order.quantity} units finished
          </div>
        </div>

        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <div className="k-subcard">
            <div className="mb-2 flex items-center gap-2 text-sm font-bold">
              <Wallet className="h-4 w-4" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
              Profitability
            </div>
            {costing ? (
              <dl className="space-y-1 text-xs">
                <div className="flex justify-between">
                  <dt>Total Cost (Est.)</dt>
                  <dd className="font-bold">{formatPaiseInr(costing.totalCostPaise)}</dd>
                </div>
                <div className="flex justify-between">
                  <dt>Order Price</dt>
                  <dd className="font-bold">{formatPaiseInr(order.order_value_paise)}</dd>
                </div>
                <div className="flex justify-between" style={{ color: profitPaise < 0 ? 'var(--danger-500)' : 'var(--success-500)' }}>
                  <dt className="font-bold">Expected Profit</dt>
                  <dd className="font-display text-sm font-bold">{formatPaiseInr(profitPaise)}</dd>
                </div>
                <div className="flex items-center justify-between pt-1">
                  <dt>Profit Margin</dt>
                  <dd>
                    <StatusChip
                      kind={costing.status === 'OK' ? 'ok' : costing.status === 'THIN' ? 'thin' : 'loss'}
                      label={`${marginPct}%`}
                    />
                  </dd>
                </div>
              </dl>
            ) : (
              <div className="k-skeleton h-20" />
            )}
          </div>

          <div className="k-subcard">
            <div className="mb-3 flex items-center justify-between gap-2 text-sm font-bold">
              <span className="flex items-center gap-2">
                <ClipboardList className="h-4 w-4" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
                Order Pipeline
              </span>
            </div>
            <ol className="flex items-start justify-between" aria-label="Order pipeline">
              {ORDER_PIPELINE.map((label, i) => {
                const done = i < stage;
                const current = i === stage;
                const targetStatus = STATUS_FROM_PIPELINE[i];
                return (
                  <li key={label} className="relative flex flex-1 flex-col items-center text-center">
                    {i > 0 && (
                      <span
                        className="absolute top-[11px] right-1/2 h-0.5 w-full"
                        style={{ backgroundColor: i <= stage ? 'var(--primary-500)' : 'var(--border)' }}
                        aria-hidden="true"
                      />
                    )}
                    <button
                      type="button"
                      disabled={advancing}
                      title={`Set status to ${label}`}
                      onClick={() => onAdvancePipeline(targetStatus)}
                      className="relative z-10 inline-flex h-6 w-6 items-center justify-center rounded-full border-2 bg-white transition-transform hover:scale-105"
                      style={{
                        borderColor: done || current ? 'var(--primary-500)' : 'var(--border)',
                        backgroundColor: done ? 'var(--primary-500)' : '#fff',
                        color: '#fff',
                      }}
                      aria-current={current ? 'step' : undefined}
                    >
                      {done ? (
                        <Check className="h-3.5 w-3.5" aria-hidden="true" />
                      ) : current ? (
                        <span className="h-2.5 w-2.5 rounded-full" style={{ backgroundColor: 'var(--primary-500)' }} />
                      ) : null}
                    </button>
                    <span
                      className="mt-1.5 text-[10px] leading-tight font-semibold"
                      style={{ color: current ? 'var(--primary-700)' : 'var(--text-secondary)' }}
                    >
                      {label}
                    </span>
                  </li>
                );
              })}
            </ol>
          </div>
        </div>
      </div>

      <div className="border-t p-4" style={{ borderColor: 'var(--border)' }}>
        <button type="button" onClick={onOpen} className="k-btn k-btn-primary w-full">
          Open full order
        </button>
      </div>
    </aside>
  );
}

export function OrdersPage() {
  const { api, locale, session } = useApp();
  const t = getTranslations(locale);
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const [searchParams, setSearchParams] = useSearchParams();
  const isTa = locale === 'ta';

  const [tab, setTab] = useState<Tab>('orders');
  const [statusFilter, setStatusFilter] = useState('all');
  const [searchText, setSearchText] = useState('');
  const [sorting, setSorting] = useState<SortingState>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [panelClosed, setPanelClosed] = useState(false);

  // Create order modal state
  const [createOpen, setCreateOpen] = useState(() => searchParams.get('new') === '1');
  const [productName, setProductName] = useState('');
  const [productNameTa, setProductNameTa] = useState('');
  const [buyerName, setBuyerName] = useState('');
  const [quantity, setQuantity] = useState('200');
  const [rateInr, setRateInr] = useState('75');
  const [orderValueInr, setOrderValueInr] = useState('20000');
  const [materialsInr, setMaterialsInr] = useState('3500');
  const [otherExpensesInr, setOtherExpensesInr] = useState('1000');
  const [deadline, setDeadline] = useState(() => {
    const d = new Date(Date.now() + 14 * 86_400_000);
    return d.toISOString().slice(0, 10);
  });
  const [notes, setNotes] = useState('');
  const [autoAllocate, setAutoAllocate] = useState(true);
  const [createBusy, setCreateBusy] = useState(false);
  const [createError, setCreateError] = useState<string | null>(null);

  // Allocation editor modal state
  const [allocOpen, setAllocOpen] = useState(false);
  const [allocDraft, setAllocDraft] = useState<Record<string, number>>({});
  const [allocBusy, setAllocBusy] = useState(false);

  // Quick log progress modal
  const [quickLogTarget, setQuickLogTarget] = useState<{ memberId: string; name: string } | null>(null);
  const [quickLogUnits, setQuickLogUnits] = useState('10');
  const [quickLogBusy, setQuickLogBusy] = useState(false);
  const [advancing, setAdvancing] = useState(false);

  useEffect(() => {
    if (searchParams.get('new') === '1') {
      setCreateOpen(true);
    }
  }, [searchParams]);

  const { data = [], isLoading, error } = useQuery({
    queryKey: ['dashboard-orders'],
    queryFn: () => api.getOrders(),
    enabled: Boolean(session),
  });

  const { data: members = [] } = useQuery({
    queryKey: ['dashboard-members'],
    queryFn: () => api.getMembers(),
    enabled: Boolean(session),
  });

  const filtered = useMemo(() => {
    const q = searchText.trim().toLowerCase();
    return data.filter((o) => {
      if (statusFilter !== 'all' && o.status !== statusFilter) return false;
      if (!q) return true;
      return (
        o.product_name.toLowerCase().includes(q) ||
        o.product_name_ta.toLowerCase().includes(q) ||
        o.buyer_name.toLowerCase().includes(q) ||
        o.id.toLowerCase().includes(q)
      );
    });
  }, [data, statusFilter, searchText]);

  const kpi = useMemo(() => {
    const active = data.filter((o) => o.status !== 'paid' && o.status !== 'completed').length;
    const completed = data.filter((o) => o.status === 'completed' || o.status === 'paid').length;
    const clients = new Set(data.map((o) => o.buyer_name)).size;
    const revenue = data.reduce((sum, o) => sum + o.order_value_paise, 0);
    return { active, completed, clients, revenue };
  }, [data]);

  const clients = useMemo<ClientRow[]>(() => {
    const map = new Map<string, ClientRow>();
    for (const o of data) {
      const cur = map.get(o.buyer_name) ?? { name: o.buyer_name, orders: 0, revenuePaise: 0, lastDeadline: '' };
      cur.orders += 1;
      cur.revenuePaise += o.order_value_paise;
      if (o.deadline > cur.lastDeadline) cur.lastDeadline = o.deadline;
      map.set(o.buyer_name, cur);
    }
    return [...map.values()].sort((a, b) => b.revenuePaise - a.revenuePaise);
  }, [data]);

  const selected = useMemo(() => {
    if (panelClosed) return null;
    return filtered.find((o) => o.id === selectedId) ?? filtered[0] ?? null;
  }, [filtered, selectedId, panelClosed]);

  const detailQuery = useQuery({
    queryKey: ['order-detail', selected?.id],
    queryFn: () => api.getOrderDetail(selected!.id),
    enabled: Boolean(session && selected),
  });

  const previewCosting = useMemo(() => {
    const qty = Math.max(1, Number.parseInt(quantity, 10) || 1);
    const valPaise = Math.max(0, Math.round((Number.parseFloat(orderValueInr) || 0) * 100));
    const ratePaise = Math.max(0, Math.round((Number.parseFloat(rateInr) || 0) * 100));
    const matPaise = Math.max(0, Math.round((Number.parseFloat(materialsInr) || 0) * 100));
    const expPaise = Math.max(0, Math.round((Number.parseFloat(otherExpensesInr) || 0) * 100));
    return costOrder({
      orderValuePaise: valPaise,
      quantity: qty,
      bomLines: [{ item: 'Materials', qtyPerUnitMilli: 1000, unitPricePaise: Math.trunc(matPaise / qty) }],
      ratePaisePerUnit: ratePaise,
      otherFixedPaise: expPaise,
    });
  }, [quantity, orderValueInr, rateInr, materialsInr, otherExpensesInr]);

  function closeCreateModal() {
    setCreateOpen(false);
    setCreateError(null);
    if (searchParams.has('new')) {
      searchParams.delete('new');
      setSearchParams(searchParams, { replace: true });
    }
  }

  async function handleCreateOrder(e: FormEvent) {
    e.preventDefault();
    if (createBusy) return;
    if (!productName.trim() || !buyerName.trim()) {
      setCreateError('Please enter both product name and client name.');
      return;
    }
    setCreateBusy(true);
    setCreateError(null);
    try {
      const qty = Math.max(1, Number.parseInt(quantity, 10) || 1);
      const ratePaise = Math.max(0, Math.round((Number.parseFloat(rateInr) || 0) * 100));
      const valPaise = Math.max(0, Math.round((Number.parseFloat(orderValueInr) || 0) * 100));
      const matPaise = Math.max(0, Math.round((Number.parseFloat(materialsInr) || 0) * 100));
      const expPaise = Math.max(0, Math.round((Number.parseFloat(otherExpensesInr) || 0) * 100));
      const created = await api.createOrder({
        product_name: productName.trim(),
        product_name_ta: productNameTa.trim() || productName.trim(),
        buyer_name: buyerName.trim(),
        quantity: qty,
        rate_paise_per_unit: ratePaise,
        order_value_paise: valPaise,
        materials_paise: matPaise,
        other_expenses_paise: expPaise,
        deadline,
        notes: notes.trim() || undefined,
        auto_allocate: autoAllocate,
      });
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-orders'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
      ]);
      setSelectedId(created.id);
      setPanelClosed(false);
      setProductName('');
      setProductNameTa('');
      setBuyerName('');
      setNotes('');
      closeCreateModal();
    } catch (err) {
      setCreateError(err instanceof Error ? err.message : String(err));
    } finally {
      setCreateBusy(false);
    }
  }

  function openAllocationModal() {
    if (!selected) return;
    const currentMap: Record<string, number> = {};
    for (const m of members) {
      currentMap[m.id] = 0;
    }
    for (const row of detailQuery.data?.member_progress ?? []) {
      currentMap[row.member_id] = row.assigned_units;
    }
    setAllocDraft(currentMap);
    setAllocOpen(true);
  }

  function autoBalanceAllocation() {
    if (!selected) return;
    const active = members.filter((m) => m.active);
    if (active.length === 0) return;
    const weights = active.map((m) => Math.max(1, m.daily_rate_units));
    const sumW = weights.reduce((s, w) => s + w, 0);
    const shares = weights.map((w) => Math.floor((selected.quantity * w) / sumW));
    let rem = selected.quantity - shares.reduce((s, u) => s + u, 0);
    let idx = 0;
    while (rem > 0) {
      shares[idx % shares.length] += 1;
      rem -= 1;
      idx += 1;
    }
    const next: Record<string, number> = {};
    active.forEach((m, i) => {
      next[m.id] = shares[i];
    });
    setAllocDraft(next);
  }

  async function saveAllocation(e: FormEvent) {
    e.preventDefault();
    if (!selected || allocBusy) return;
    setAllocBusy(true);
    try {
      const lines = Object.entries(allocDraft)
        .filter(([, u]) => u > 0)
        .map(([member_id, units]) => ({ member_id, units }));
      await api.updateOrderAllocation(selected.id, { lines });
      setAllocOpen(false);
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['order-detail', selected.id] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
      ]);
    } finally {
      setAllocBusy(false);
    }
  }

  async function handlePipelineChange(nextStatus: string) {
    if (!selected || advancing || selected.status === nextStatus) return;
    setAdvancing(true);
    try {
      await api.updateOrder(selected.id, { status: nextStatus });
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-orders'] }),
        queryClient.invalidateQueries({ queryKey: ['order-detail', selected.id] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
      ]);
    } finally {
      setAdvancing(false);
    }
  }

  async function handleQuickLogSave(e: FormEvent) {
    e.preventDefault();
    if (!selected || !quickLogTarget || quickLogBusy) return;
    const unitsNum = Math.max(1, Number.parseInt(quickLogUnits, 10) || 1);
    setQuickLogBusy(true);
    try {
      await api.recordProgress(selected.id, {
        member_id: quickLogTarget.memberId,
        units: unitsNum,
      });
      setQuickLogTarget(null);
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-orders'] }),
        queryClient.invalidateQueries({ queryKey: ['order-detail', selected.id] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
      ]);
    } finally {
      setQuickLogBusy(false);
    }
  }

  const compact = Boolean(selected) && tab === 'orders';

  const columns = useMemo(
    () => [
      columnHelper.accessor('id', {
        header: 'Order ID',
        cell: (info) => (
          <span className="font-display font-bold" style={{ color: 'var(--primary-700)' }}>
            {info.getValue()}
          </span>
        ),
      }),
      columnHelper.accessor('buyer_name', {
        header: 'Client',
        cell: (info) => (
          <span className="flex items-center gap-2">
            <span
              className="inline-flex h-7 w-7 shrink-0 items-center justify-center rounded-lg"
              style={{ backgroundColor: 'var(--coral-100)', color: 'var(--coral-500)' }}
              aria-hidden="true"
            >
              <Store className="h-3.5 w-3.5" />
            </span>
            <span className="block max-w-[180px] truncate font-semibold" title={info.getValue()}>
              {info.getValue()}
            </span>
          </span>
        ),
      }),
      columnHelper.accessor((o) => (isTa ? o.product_name_ta : o.product_name), {
        id: 'product',
        header: 'Product',
        cell: (info) => {
          const row = info.row.original;
          return (
            <span className="flex items-center gap-2.5">
              <ProductThumbnail productName={row.product_name} size="md" />
              <span className="min-w-0">
                <span className={`block truncate font-semibold ${compact ? '' : 'max-w-[200px]'}`} title={info.getValue()}>
                  {info.getValue()}
                </span>
                {compact ? (
                  <span className="block truncate text-xs" style={{ color: 'var(--text-secondary)' }}>
                    <span className="font-display font-bold" style={{ color: 'var(--primary-700)' }}>
                      {row.id}
                    </span>{' '}
                    · {row.buyer_name} · {row.quantity} units
                  </span>
                ) : (
                  <span className="block max-w-[200px] truncate text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                    {isTa ? row.product_name : row.product_name_ta}
                  </span>
                )}
              </span>
            </span>
          );
        },
      }),
      columnHelper.accessor('quantity', { header: 'Quantity' }),
      columnHelper.accessor('rate_paise_per_unit', {
        header: 'Rate',
        cell: (info) => formatPaiseInr(info.getValue()),
      }),
      columnHelper.accessor('deadline', {
        header: 'Deadline',
        cell: (info) => (
          <div>
            <div className="font-medium whitespace-nowrap">{formatDeadline(info.getValue())}</div>
            <div className="text-xs whitespace-nowrap" style={{ color: 'var(--text-secondary)' }}>
              {daysLeftLabel(info.getValue())}
            </div>
          </div>
        ),
      }),
      columnHelper.accessor('status', {
        header: 'Status',
        cell: (info) => {
          const st = orderStatusKind(info.row.original);
          if (!compact) return <StatusChip kind={st.kind} label={st.label} />;
          const due = info.row.original.deadline;
          return (
            <div className="text-right">
              <StatusChip kind={st.kind} label={st.label} />
              <div className="mt-1 text-[11px] whitespace-nowrap" style={{ color: 'var(--text-secondary)' }}>
                {formatDeadline(due)} · {daysLeftLabel(due)}
              </div>
            </div>
          );
        },
      }),
      columnHelper.display({
        id: 'chevron',
        header: '',
        cell: () => <ChevronRight className="h-4 w-4 opacity-40" aria-hidden="true" />,
      }),
    ],
    [isTa, compact],
  );

  const table = useReactTable({
    data: filtered,
    columns,
    state: {
      sorting,
      // Compact two-column table while the detail panel is open, so it fits beside the panel without
      // a horizontal scrollbar: ID, client and quantity move under the product; deadline under the status.
      columnVisibility: compact
        ? {
            id: false,
            buyer_name: false,
            quantity: false,
            rate_paise_per_unit: false,
            deadline: false,
            chevron: false,
          }
        : {},
    },
    initialState: { pagination: { pageSize: PAGE_SIZE } },
    onSortingChange: setSorting,
    getCoreRowModel: getCoreRowModel(),
    getSortedRowModel: getSortedRowModel(),
    getPaginationRowModel: getPaginationRowModel(),
  });

  if (isLoading) {
    return (
      <div className="k-page" aria-busy="true" aria-label="Loading orders">
        <div className="k-skeleton h-12 w-72" />
        <div className="k-skeleton h-24" />
        <div className="k-skeleton h-80" />
      </div>
    );
  }

  if (error) {
    return (
      <div className="k-card p-6 text-sm" style={{ color: 'var(--danger-500)' }}>
        Error loading orders: {error instanceof Error ? error.message : String(error)}
      </div>
    );
  }

  const pageCount = table.getPageCount();
  const pageIndex = table.getState().pagination.pageIndex;
  const allocatedSum = Object.values(allocDraft).reduce((s, u) => s + (u || 0), 0);

  return (
    <div className="k-page">
      <PageHeader
        icon={<ClipboardList className="h-6 w-6" aria-hidden="true" />}
        iconBg="var(--coral-100)"
        iconColor="var(--coral-500)"
        title={t.w03.title}
        subtitle="Manage clients, create orders, assign member shares, and track delivery."
        actions={
          <button
            type="button"
            data-testid="w03-create-order-btn"
            onClick={() => setCreateOpen(true)}
            className="k-btn k-btn-coral h-11 px-6"
          >
            <Plus className="h-4 w-4" aria-hidden="true" />
            Create new order
          </button>
        }
      />

      <div className="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-4">
        <KpiTile tone="mint" label="Active Orders" value={String(kpi.active)} icon={<PackageOpen className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="peach" label="Clients" value={String(kpi.clients)} icon={<Users className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="aqua" label="Completed (This Month)" value={String(kpi.completed)} icon={<CheckCircle2 className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="cream" label="Revenue (This Month)" value={formatPaiseInr(kpi.revenue)} icon={<Wallet className="h-6 w-6" aria-hidden="true" />} />
      </div>

      <div className={`grid items-start gap-5 ${selected && tab === 'orders' ? 'xl:grid-cols-[minmax(0,1fr)_420px]' : ''}`}>
        <section className="k-card overflow-hidden">
          <div className="k-tabs px-6 pt-2" role="tablist" aria-label="Orders or clients">
            {(['orders', 'clients'] as const).map((id) => (
              <button
                key={id}
                type="button"
                role="tab"
                aria-selected={tab === id}
                onClick={() => setTab(id)}
                className="k-tab capitalize"
              >
                {id}
              </button>
            ))}
          </div>

          {tab === 'orders' ? (
            <>
              <div className="flex flex-wrap items-center gap-3 px-6 py-5">
                <select
                  aria-label="Filter orders by status"
                  value={statusFilter}
                  onChange={(e) => setStatusFilter(e.target.value)}
                  className="k-input"
                >
                  <option value="all">{t.w03.allStatuses}</option>
                  <option value="inProgress">{t.w03.inProgress}</option>
                  <option value="completed">{t.w03.completed}</option>
                  <option value="delivered">Delivered</option>
                  <option value="paid">{t.w03.paid}</option>
                  <option value="draft">{t.w03.draft}</option>
                </select>
                <div className="relative min-w-[220px] flex-1">
                  <Search
                    className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2"
                    style={{ color: 'var(--text-secondary)' }}
                    aria-hidden="true"
                  />
                  <input
                    value={searchText}
                    onChange={(e) => setSearchText(e.target.value)}
                    placeholder={t.w03.searchPlaceholder}
                    aria-label="Search orders"
                    className="k-input w-full pl-9"
                  />
                </div>
              </div>

              <div className="k-table-wrap">
                <table className="k-table">
                  <thead>
                    {table.getHeaderGroups().map((hg) => (
                      <tr key={hg.id}>
                        {hg.headers.map((header) => (
                          <th key={header.id}>
                            <button type="button" onClick={header.column.getToggleSortingHandler()} className="k-th-btn">
                              {flexRender(header.column.columnDef.header, header.getContext())}
                              <ArrowUpDown className="h-3 w-3 opacity-50" aria-hidden="true" />
                            </button>
                          </th>
                        ))}
                      </tr>
                    ))}
                  </thead>
                  <tbody>
                    {table.getRowModel().rows.map((row) => (
                      <tr
                        key={row.id}
                        data-clickable="true"
                        data-selected={selected?.id === row.original.id}
                        onClick={() => {
                          setSelectedId(row.original.id);
                          setPanelClosed(false);
                        }}
                      >
                        {row.getVisibleCells().map((cell) => (
                          <td key={cell.id} className={compact && cell.column.id === 'product' ? 'k-td-fluid' : undefined}>
                            {flexRender(cell.column.columnDef.cell, cell.getContext())}
                          </td>
                        ))}
                      </tr>
                    ))}
                    {filtered.length === 0 && (
                      <tr>
                        <td colSpan={8} className="py-10 text-center" style={{ color: 'var(--text-secondary)' }}>
                          No matching orders found. Clear filters or create a new order.
                        </td>
                      </tr>
                    )}
                  </tbody>
                </table>
              </div>

              <div className="flex items-center justify-between border-t px-6 py-4 text-xs" style={{ borderColor: 'var(--border)', color: 'var(--text-secondary)' }}>
                <span>
                  Showing {filtered.length === 0 ? 0 : pageIndex * PAGE_SIZE + 1}–
                  {Math.min((pageIndex + 1) * PAGE_SIZE, filtered.length)} of {filtered.length} orders
                </span>
                <div className="flex items-center gap-1.5">
                  <button
                    type="button"
                    aria-label="Previous page"
                    className="k-page-btn"
                    disabled={!table.getCanPreviousPage()}
                    onClick={() => table.previousPage()}
                  >
                    <ChevronLeft className="h-4 w-4" />
                  </button>
                  {Array.from({ length: Math.max(1, pageCount) }, (_, idx) => (
                    <button
                      key={idx}
                      type="button"
                      data-active={pageIndex === idx ? 'true' : undefined}
                      onClick={() => table.setPageIndex(idx)}
                      className="k-page-btn"
                    >
                      {idx + 1}
                    </button>
                  ))}
                  <button
                    type="button"
                    aria-label="Next page"
                    className="k-page-btn"
                    disabled={!table.getCanNextPage()}
                    onClick={() => table.nextPage()}
                  >
                    <ChevronRight className="h-4 w-4" />
                  </button>
                </div>
              </div>
            </>
          ) : (
            <div className="k-table-wrap">
              <table className="k-table">
                <thead>
                  <tr>
                    <th>Client</th>
                    <th>Orders</th>
                    <th>Total value</th>
                    <th>Latest deadline</th>
                  </tr>
                </thead>
                <tbody>
                  {clients.map((c) => (
                    <tr
                      key={c.name}
                      data-clickable="true"
                      onClick={() => {
                        setSearchText(c.name);
                        setTab('orders');
                      }}
                    >
                      <td className="font-semibold">{c.name}</td>
                      <td>{c.orders}</td>
                      <td className="font-display font-bold">{formatPaiseInr(c.revenuePaise)}</td>
                      <td>{formatDeadline(c.lastDeadline)}</td>
                    </tr>
                  ))}
                  {clients.length === 0 && (
                    <tr>
                      <td colSpan={4} className="py-10 text-center" style={{ color: 'var(--text-secondary)' }}>
                        No clients yet. Clients appear when the first order is created.
                      </td>
                    </tr>
                  )}
                </tbody>
              </table>
            </div>
          )}
        </section>

        {selected && tab === 'orders' && (
          <div className="xl:sticky xl:top-6">
          <OrderPanel
            order={selected}
            detail={detailQuery.data}
            loading={detailQuery.isLoading}
            onClose={() => setPanelClosed(true)}
            onOpen={() => navigate(`/orders/${selected.id}`)}
            onEditAllocation={openAllocationModal}
            onAdvancePipeline={(nextStatus) => void handlePipelineChange(nextStatus)}
            onQuickLog={(memberId, name) => {
              setQuickLogTarget({ memberId, name });
              setQuickLogUnits('10');
            }}
            advancing={advancing}
          />
          </div>
        )}
      </div>

      {/* Create New Order Modal */}
      <Modal
        open={createOpen}
        onClose={closeCreateModal}
        title="Create New Order"
        subtitle="Enter client details, pricing, and delivery deadline."
        maxWidthClass="max-w-xl"
        footer={
          <>
            <button type="button" onClick={closeCreateModal} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button
              type="submit"
              form="create-order-form"
              data-testid="w03-submit-order-btn"
              disabled={createBusy}
              className="k-btn k-btn-coral"
            >
              {createBusy ? 'Creating...' : 'Create Order'}
            </button>
          </>
        }
      >
        <form id="create-order-form" onSubmit={handleCreateOrder} className="space-y-3.5">
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <div>
              <label htmlFor="ord-product" className="mb-1 block text-xs font-semibold">
                Product Name (English) *
              </label>
              <input
                id="ord-product"
                data-testid="w03-order-product"
                required
                value={productName}
                onChange={(e) => setProductName(e.target.value)}
                placeholder="e.g. Jute Gift Bags"
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="ord-product-ta" className="mb-1 block text-xs font-semibold">
                Product Name (Tamil)
              </label>
              <input
                id="ord-product-ta"
                value={productNameTa}
                onChange={(e) => setProductNameTa(e.target.value)}
                placeholder="e.g. சணல் பரிசு பைகள்"
                className="k-input w-full"
              />
            </div>
          </div>

          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
            <div>
              <label htmlFor="ord-buyer" className="mb-1 block text-xs font-semibold">
                Client / Buyer Name *
              </label>
              <input
                id="ord-buyer"
                data-testid="w03-order-buyer"
                required
                value={buyerName}
                onChange={(e) => setBuyerName(e.target.value)}
                placeholder="e.g. Madurai Co-op Store"
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="ord-deadline" className="mb-1 block text-xs font-semibold">
                Deadline *
              </label>
              <input
                id="ord-deadline"
                type="date"
                required
                value={deadline}
                onChange={(e) => setDeadline(e.target.value)}
                className="k-input w-full"
              />
            </div>
          </div>

          <div className="grid grid-cols-3 gap-3">
            <div>
              <label htmlFor="ord-qty" className="mb-1 block text-xs font-semibold">
                Quantity *
              </label>
              <input
                id="ord-qty"
                type="number"
                min={1}
                required
                value={quantity}
                onChange={(e) => setQuantity(e.target.value)}
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="ord-rate" className="mb-1 block text-xs font-semibold">
                Member Rate (₹/unit)
              </label>
              <input
                id="ord-rate"
                type="number"
                min={0}
                value={rateInr}
                onChange={(e) => setRateInr(e.target.value)}
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="ord-value" className="mb-1 block text-xs font-semibold">
                Order Price (₹)
              </label>
              <input
                id="ord-value"
                type="number"
                min={0}
                value={orderValueInr}
                onChange={(e) => setOrderValueInr(e.target.value)}
                className="k-input w-full"
              />
            </div>
          </div>

          <div className="grid grid-cols-2 gap-3">
            <div>
              <label htmlFor="ord-mat" className="mb-1 block text-xs font-semibold">
                Materials Cost (₹)
              </label>
              <input
                id="ord-mat"
                type="number"
                min={0}
                value={materialsInr}
                onChange={(e) => setMaterialsInr(e.target.value)}
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="ord-exp" className="mb-1 block text-xs font-semibold">
                Other Expenses (₹)
              </label>
              <input
                id="ord-exp"
                type="number"
                min={0}
                value={otherExpensesInr}
                onChange={(e) => setOtherExpensesInr(e.target.value)}
                className="k-input w-full"
              />
            </div>
          </div>

          <div>
            <label htmlFor="ord-notes" className="mb-1 block text-xs font-semibold">
              Client Notes / Quality Instructions
            </label>
            <input
              id="ord-notes"
              value={notes}
              onChange={(e) => setNotes(e.target.value)}
              placeholder="e.g. Double-stitch handles and send 10 samples first"
              className="k-input w-full"
            />
          </div>

          <div
            className="flex flex-wrap items-center justify-between gap-2 rounded-xl border p-3 text-xs"
            style={{ backgroundColor: 'var(--bg)', borderColor: 'var(--border)' }}
          >
            <div>
              <div className="font-bold">Live Profitability Preview</div>
              <div style={{ color: 'var(--text-secondary)' }}>
                Est. Total Cost: {formatPaiseInr(previewCosting.totalCostPaise)} · Margin/unit:{' '}
                {formatPaiseInr(previewCosting.marginPerUnitPaise)}
              </div>
            </div>
            <StatusChip
              kind={
                previewCosting.status === 'OK'
                  ? 'ok'
                  : previewCosting.status === 'THIN'
                    ? 'thin'
                    : 'loss'
              }
            />
          </div>

          <label className="flex items-center gap-2 text-xs font-semibold">
            <input
              type="checkbox"
              checked={autoAllocate}
              onChange={(e) => setAutoAllocate(e.target.checked)}
              className="h-4 w-4 accent-[#0F6E55]"
            />
            Auto-assign initial units across active SHG members by capacity
          </label>

          {createError && (
            <p className="text-xs font-semibold" style={{ color: 'var(--danger-500)' }}>
              {createError}
            </p>
          )}
        </form>
      </Modal>

      {/* Edit Allocation Modal */}
      <Modal
        open={allocOpen && Boolean(selected)}
        onClose={() => setAllocOpen(false)}
        title={`Edit Allocation · ${selected?.id ?? ''}`}
        subtitle={`Target order quantity: ${selected?.quantity ?? 0} units (currently assigned: ${allocatedSum})`}
        maxWidthClass="max-w-xl"
        footer={
          <>
            <button type="button" onClick={autoBalanceAllocation} className="k-btn k-btn-ghost mr-auto">
              Auto-balance by capacity
            </button>
            <button type="button" onClick={() => setAllocOpen(false)} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button
              type="submit"
              form="alloc-editor-form"
              data-testid="w03-save-alloc-btn"
              disabled={allocBusy}
              className="k-btn k-btn-primary"
            >
              {allocBusy ? 'Saving...' : 'Save Allocation'}
            </button>
          </>
        }
      >
        <form id="alloc-editor-form" onSubmit={saveAllocation} className="space-y-2.5">
          {members.map((m) => (
            <div
              key={m.id}
              className="flex items-center justify-between gap-3 rounded-xl border px-3.5 py-2.5"
              style={{ borderColor: 'var(--border)' }}
            >
              <div className="flex min-w-0 items-center gap-2.5">
                <MemberAvatar id={m.id} name={m.display_name} />
                <div className="min-w-0">
                  <div className="truncate text-sm font-semibold">{m.display_name}</div>
                  <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    Capacity {m.daily_rate_units}/day · {m.active ? 'Active' : 'Inactive'}
                  </div>
                </div>
              </div>
              <input
                type="number"
                min={0}
                aria-label={`Units for ${m.display_name}`}
                value={allocDraft[m.id] ?? 0}
                onChange={(e) =>
                  setAllocDraft((prev) => ({
                    ...prev,
                    [m.id]: Math.max(0, Number.parseInt(e.target.value, 10) || 0),
                  }))
                }
                className="k-input w-24 text-right font-bold"
              />
            </div>
          ))}
        </form>
      </Modal>

      {/* Quick Record Progress Modal */}
      <Modal
        open={Boolean(quickLogTarget)}
        onClose={() => setQuickLogTarget(null)}
        title={`Record Progress · ${quickLogTarget?.name ?? ''}`}
        subtitle={selected ? `${selected.id} · ${selected.product_name}` : undefined}
        maxWidthClass="max-w-sm"
        footer={
          <>
            <button type="button" onClick={() => setQuickLogTarget(null)} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button type="submit" form="orders-quick-log-form" disabled={quickLogBusy} className="k-btn k-btn-primary">
              {quickLogBusy ? 'Saving...' : 'Save'}
            </button>
          </>
        }
      >
        <form id="orders-quick-log-form" onSubmit={handleQuickLogSave}>
          <label htmlFor="orders-quick-units" className="mb-1 block text-xs font-semibold">
            Units Completed
          </label>
          <input
            id="orders-quick-units"
            type="number"
            min={1}
            required
            value={quickLogUnits}
            onChange={(e) => setQuickLogUnits(e.target.value)}
            className="k-input w-full"
          />
        </form>
      </Modal>
    </div>
  );
}
