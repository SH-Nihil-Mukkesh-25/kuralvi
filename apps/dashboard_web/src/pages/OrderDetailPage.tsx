import { useQuery, useQueryClient } from '@tanstack/react-query';
import { ArrowLeft, Plus } from 'lucide-react';
import { useMemo, useState, type FormEvent } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import {
  CartesianGrid,
  Legend,
  Line,
  LineChart,
  ReferenceLine,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from 'recharts';
import { MemberAvatar } from '../components/MemberAvatar';
import { Modal } from '../components/Modal';
import { PageHeader } from '../components/PageHeader';
import { ProductThumbnail } from '../components/ProductThumbnail';
import { StatusChip } from '../components/StatusChip';
import { useApp } from '../context/AppContext';
import { costOrder, formatPaiseInr, formatTimeHms } from '../domain/money';
import { orderStatusKind } from '../domain/orderView';

type OrderTab = 'overview' | 'allocation' | 'progress' | 'ledger' | 'activity';

export function OrderDetailPage() {
  const { orderId = '' } = useParams<{ orderId: string }>();
  const { api, locale, session } = useApp();
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const isTa = locale === 'ta';
  const [activeTab, setActiveTab] = useState<OrderTab>('overview');
  const [logOpen, setLogOpen] = useState(false);
  const [logMemberId, setLogMemberId] = useState('');
  const [logUnits, setLogUnits] = useState('10');
  const [logBusy, setLogBusy] = useState(false);

  const detailQuery = useQuery({
    queryKey: ['order-detail', orderId],
    queryFn: () => api.getOrderDetail(orderId),
    enabled: Boolean(session && orderId),
  });

  const ledgerQuery = useQuery({
    queryKey: ['order-ledger', orderId],
    queryFn: async () => {
      try {
        return await api.getOrderLedger(orderId);
      } catch {
        return null;
      }
    },
    enabled: Boolean(session && orderId),
  });

  const { data: members = [] } = useQuery({
    queryKey: ['dashboard-members'],
    queryFn: () => api.getMembers(),
    enabled: Boolean(session),
  });

  const costing = useMemo(() => {
    const d = detailQuery.data;
    if (!d) return null;
    const o = d.order;
    if (o.quantity <= 0) return null;
    const matPerUnit = Math.trunc(d.materials_paise / o.quantity);
    return costOrder({
      orderValuePaise: o.order_value_paise,
      quantity: o.quantity,
      bomLines: [{ item: 'Materials', qtyPerUnitMilli: 1000, unitPricePaise: matPerUnit }],
      ratePaisePerUnit: o.rate_paise_per_unit,
      otherFixedPaise: d.other_expenses_paise,
    });
  }, [detailQuery.data]);

  const chartData = useMemo(() => {
    const d = detailQuery.data;
    if (!d) return [];
    const points = d.daily_progress;
    if (points.length === 0) return [];
    const base = points.map((p, i) => ({
      label: p.work_date,
      dayIndex: i + 1,
      actual: p.cumulative_units,
      forecast: i === points.length - 1 ? p.cumulative_units : (null as number | null),
    }));
    const last = points[points.length - 1];
    const slope = last.cumulative_units / Math.max(1, d.days_elapsed);
    const projected = Math.min(
      Math.round(d.order.quantity * 1.15),
      Math.round(last.cumulative_units + slope * d.days_remaining),
    );
    if (d.days_remaining > 0) {
      base.push({
        label: 'Deadline',
        dayIndex: points.length + d.days_remaining,
        actual: null as unknown as number,
        forecast: projected,
      });
    }
    return base;
  }, [detailQuery.data]);

  async function handleRecordProgress(e: FormEvent) {
    e.preventDefault();
    if (!logMemberId || logBusy) return;
    const units = Math.max(1, Number.parseInt(logUnits, 10) || 1);
    setLogBusy(true);
    try {
      await api.recordProgress(orderId, { member_id: logMemberId, units });
      setLogOpen(false);
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['order-detail', orderId] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-orders'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
      ]);
    } finally {
      setLogBusy(false);
    }
  }

  if (detailQuery.isLoading) {
    return (
      <div className="k-page" aria-busy="true">
        <div className="k-skeleton h-12 w-72" />
        <div className="k-skeleton h-72" />
      </div>
    );
  }

  if (detailQuery.error || !detailQuery.data) {
    return (
      <div className="k-card p-6 text-sm" style={{ color: 'var(--danger-500)' }}>
        Error loading order:{' '}
        {detailQuery.error instanceof Error
          ? detailQuery.error.message
          : 'Not found'}
      </div>
    );
  }

  const detail = detailQuery.data;
  const order = detail.order;
  const ledger = ledgerQuery.data;
  const st = orderStatusKind(order);

  const tabs: Array<{ id: OrderTab; label: string }> = [
    { id: 'overview', label: 'Overview' },
    { id: 'allocation', label: 'Allocation' },
    { id: 'progress', label: 'Progress' },
    { id: 'ledger', label: 'Ledger' },
    { id: 'activity', label: 'Activity' },
  ];

  const candidateMembers = detail.member_progress.length > 0
    ? detail.member_progress.map((m) => ({ id: m.member_id, name: m.display_name }))
    : members.map((m) => ({ id: m.id, name: m.display_name }));

  return (
    <div className="k-page">
      <div className="flex flex-wrap items-center gap-3">
        <button
          type="button"
          onClick={() => navigate('/orders')}
          className="k-btn k-btn-ghost k-btn-sm"
        >
          <ArrowLeft className="h-3.5 w-3.5" aria-hidden="true" />
          <span>Clients &amp; Orders</span>
        </button>
      </div>

      <PageHeader
        icon={<ProductThumbnail productName={order.product_name} size="lg" />}
        iconBg="transparent"
        title={`${isTa ? order.product_name_ta : order.product_name} (${order.id})`}
        subtitle={`Buyer: ${order.buyer_name} · Deadline ${order.deadline} (${detail.days_remaining}d remaining)`}
        badge={<StatusChip kind={st.kind} label={st.label} />}
        actions={
          <button
            type="button"
            onClick={() => {
              setLogMemberId(candidateMembers[0]?.id ?? '');
              setLogOpen(true);
            }}
            className="k-btn k-btn-primary"
          >
            <Plus className="h-4 w-4" aria-hidden="true" />
            Record Progress
          </button>
        }
      />

      <div className="k-tabs" role="tablist" aria-label="Order detail tabs">
        {tabs.map((tab) => (
          <button
            key={tab.id}
            type="button"
            role="tab"
            aria-selected={activeTab === tab.id}
            onClick={() => setActiveTab(tab.id)}
            className="k-tab"
          >
            {tab.label}
          </button>
        ))}
      </div>

      {activeTab === 'overview' && (
        <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
          <div className="k-card space-y-2.5 p-5">
            <h2 className="k-card-title">Buyer: {order.buyer_name}</h2>
            <p className="text-sm">
              Quantity: <strong className="font-display">{order.completed_units} / {order.quantity}</strong> ({order.progress_pct}%)
            </p>
            <div className="k-progress k-progress-lg">
              <span style={{ width: `${Math.min(100, order.progress_pct)}%` }} />
            </div>
            <p className="text-sm">
              Order Value:{' '}
              <strong className="font-display">{formatPaiseInr(order.order_value_paise)}</strong>{' '}
              (Rate: {formatPaiseInr(order.rate_paise_per_unit)}/unit)
            </p>
            <p className="text-xs" style={{ color: 'var(--text-secondary)' }}>
              Materials: {formatPaiseInr(detail.materials_paise)} · Other Expenses:{' '}
              {formatPaiseInr(detail.other_expenses_paise)}
            </p>
            {detail.notes && (
              <p className="rounded-xl p-3 text-xs" style={{ backgroundColor: 'var(--bg)', color: 'var(--text-primary)' }}>
                <strong>Client Notes:</strong> {detail.notes}
              </p>
            )}
          </div>

          {costing && (
            <div className="k-card space-y-3 p-5">
              <div className="flex items-center justify-between">
                <h2 className="k-card-title">Deterministic Profitability</h2>
                <StatusChip
                  kind={
                    costing.status === 'OK'
                      ? 'ok'
                      : costing.status === 'THIN'
                        ? 'thin'
                        : 'loss'
                  }
                />
              </div>
              <div className="grid grid-cols-2 gap-3 pt-1 text-sm">
                <div className="k-subcard">
                  <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    Total Cost (Est.)
                  </div>
                  <div className="font-display text-xl font-bold">
                    {formatPaiseInr(costing.totalCostPaise)}
                  </div>
                </div>
                <div className="k-subcard">
                  <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    Margin / Unit
                  </div>
                  <div className="font-display text-xl font-bold" style={{ color: 'var(--success-500)' }}>
                    {formatPaiseInr(costing.marginPerUnitPaise)}
                  </div>
                </div>
              </div>
            </div>
          )}
        </div>
      )}

      {activeTab === 'allocation' && (
        <div className="space-y-4">
          {detail.allocation_versions.length === 0 ? (
            <div className="k-card p-6 text-center text-sm" style={{ color: 'var(--text-secondary)' }}>
              No allocation versions recorded.
            </div>
          ) : (
            detail.allocation_versions.map((v) => (
              <div key={v.version} className="k-card overflow-hidden">
                <div className="k-card-head pb-3">
                  <h2 className="k-card-title">
                    Version v{v.version} · Approved by {v.approved_by_name}
                  </h2>
                </div>
                <table className="k-table">
                  <thead>
                    <tr>
                      <th>Member</th>
                      <th>Assigned Units</th>
                      <th>Reason</th>
                      <th>Change</th>
                    </tr>
                  </thead>
                  <tbody>
                    {v.lines.map((ln) => (
                      <tr key={`${v.version}-${ln.member_id}`}>
                        <td>
                          <span className="flex items-center gap-2.5">
                            <MemberAvatar id={ln.member_id} name={ln.member_name} />
                            <span className="font-semibold">{ln.member_name}</span>
                          </span>
                        </td>
                        <td className="font-display font-bold">{ln.units} units</td>
                        <td className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                          {isTa ? ln.reason_ta : ln.reason_en}
                        </td>
                        <td>
                          {v.version > 1 && ln.delta !== 0 ? (
                            <span
                              className="rounded-full px-3 py-0.5 text-xs font-bold"
                              style={{
                                backgroundColor:
                                  ln.delta > 0 ? 'var(--success-100)' : 'var(--warning-100)',
                                color: ln.delta > 0 ? 'var(--success-500)' : 'var(--warning-500)',
                              }}
                            >
                              {ln.delta > 0 ? `+${ln.delta}` : String(ln.delta)}
                            </span>
                          ) : (
                            '—'
                          )}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            ))
          )}
        </div>
      )}

      {activeTab === 'progress' && (
        <div className="space-y-4">
          <div className="k-card p-5">
            <h2 className="k-card-title mb-4">
              Completed (Green) vs Forecast (Amber) vs Target (Red)
            </h2>
            {chartData.length === 0 ? (
              <p className="py-12 text-center text-sm" style={{ color: 'var(--text-secondary)' }}>
                No daily progress yet.
              </p>
            ) : (
              <div className="h-64 w-full">
                <ResponsiveContainer width="100%" height="100%">
                  <LineChart data={chartData}>
                    <CartesianGrid strokeDasharray="3 3" stroke="#ECE6DC" />
                    <XAxis dataKey="label" tick={{ fontSize: 12 }} />
                    <YAxis domain={[0, Math.round(order.quantity * 1.1)]} tick={{ fontSize: 12 }} />
                    <Tooltip />
                    <Legend />
                    <ReferenceLine
                      y={order.quantity}
                      stroke="#C62E4A"
                      strokeDasharray="6 4"
                      label="Target"
                    />
                    <Line
                      type="monotone"
                      dataKey="actual"
                      name="Completed"
                      stroke="#0F6E55"
                      strokeWidth={3}
                      connectNulls={false}
                    />
                    <Line
                      type="monotone"
                      dataKey="forecast"
                      name="Forecast"
                      stroke="#D97706"
                      strokeWidth={2}
                      strokeDasharray="5 5"
                      connectNulls
                    />
                  </LineChart>
                </ResponsiveContainer>
              </div>
            )}
          </div>

          <div className="k-card overflow-hidden">
            <table className="k-table">
              <thead>
                <tr>
                  <th>Member</th>
                  <th>Completed / Assigned</th>
                  <th>ETA</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {detail.member_progress.map((m) => (
                  <tr key={m.member_id}>
                    <td className="font-semibold">
                      {isTa ? m.display_name_ta : m.display_name}
                    </td>
                    <td className="font-display font-bold">
                      {m.completed_units} / {m.assigned_units}
                    </td>
                    <td>{m.eta_days !== null ? `${m.eta_days}d` : '—'}</td>
                    <td>
                      <StatusChip kind={m.risk === 'on_track' ? 'onTrack' : 'behind'} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      {activeTab === 'ledger' && (
        <div className="k-card p-5">
          {!ledger ? (
            <p className="text-sm" style={{ color: 'var(--text-secondary)' }}>
              Ledger not yet computed for this order.
            </p>
          ) : (
            <div className="space-y-3">
              <div className="flex flex-wrap items-center justify-between gap-2 border-b pb-3" style={{ borderColor: 'var(--border)' }}>
                <div>
                  <div className="text-base font-bold">
                    Ledger {ledger.ledger_id} · Status: {ledger.status}
                  </div>
                  <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    Net: {formatPaiseInr(ledger.total_net_paise)} · Verified:{' '}
                    {ledger.verified ? 'Yes' : 'Pending/Mismatch'}
                  </div>
                </div>
                <StatusChip kind={ledger.verified ? 'verified' : 'unverified'} />
              </div>
              <ul className="divide-y" style={{ borderColor: 'var(--border)' }}>
                {ledger.lines.map((ln) => (
                  <li key={ln.id} className="py-2.5">
                    <div className="flex justify-between text-sm font-semibold">
                      <span>{ln.member_id ?? ln.kind}</span>
                      <span className="font-display">{formatPaiseInr(ln.amount_paise)}</span>
                    </div>
                    <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                      {isTa ? ln.explanation_ta : ln.explanation_en}
                    </div>
                  </li>
                ))}
              </ul>
            </div>
          )}
        </div>
      )}

      {activeTab === 'activity' && (
        <div className="k-card p-5">
          {detail.activity.length === 0 ? (
            <p className="text-sm" style={{ color: 'var(--text-secondary)' }}>
              No audit entries for this order.
            </p>
          ) : (
            <ul className="divide-y" style={{ borderColor: 'var(--border)' }}>
              {detail.activity.map((a) => (
                <li key={a.id} className="flex items-center justify-between py-2.5">
                  <div>
                    <div className="text-sm font-semibold">
                      {a.action} · {a.actor_name}
                    </div>
                    <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                      {a.after_json ?? a.entity_id}
                    </div>
                  </div>
                  <span className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    {formatTimeHms(a.at)}
                  </span>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}

      <Modal
        open={logOpen}
        onClose={() => setLogOpen(false)}
        title="Record Production Progress"
        subtitle={`${order.id} · ${order.product_name}`}
        maxWidthClass="max-w-sm"
        footer={
          <>
            <button type="button" onClick={() => setLogOpen(false)} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button type="submit" form="order-detail-log-form" disabled={logBusy} className="k-btn k-btn-primary">
              {logBusy ? 'Saving...' : 'Save Progress'}
            </button>
          </>
        }
      >
        <form id="order-detail-log-form" onSubmit={handleRecordProgress} className="space-y-3">
          <div>
            <label htmlFor="od-member" className="mb-1 block text-xs font-semibold">
              Member
            </label>
            <select
              id="od-member"
              value={logMemberId}
              onChange={(e) => setLogMemberId(e.target.value)}
              className="k-input w-full"
            >
              {candidateMembers.map((m) => (
                <option key={m.id} value={m.id}>
                  {m.name}
                </option>
              ))}
            </select>
          </div>
          <div>
            <label htmlFor="od-units" className="mb-1 block text-xs font-semibold">
              Units Completed
            </label>
            <input
              id="od-units"
              type="number"
              min={1}
              required
              value={logUnits}
              onChange={(e) => setLogUnits(e.target.value)}
              className="k-input w-full"
            />
          </div>
        </form>
      </Modal>
    </div>
  );
}
