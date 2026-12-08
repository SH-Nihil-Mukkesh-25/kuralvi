import { useQuery, useQueryClient } from '@tanstack/react-query';
import {
  createColumnHelper,
  flexRender,
  getCoreRowModel,
  getSortedRowModel,
  type SortingState,
  useReactTable,
} from '@tanstack/react-table';
import {
  ArrowUpDown,
  CheckCircle2,
  Gauge,
  Search,
  Sparkles,
  UserPlus,
  Users,
  Wallet,
  X,
} from 'lucide-react';
import { useEffect, useMemo, useState, type FormEvent } from 'react';
import { useNavigate, useParams } from 'react-router-dom';
import type { DashboardMemberItemDto } from '../api/types';
import { KpiTile } from '../components/KpiTile';
import { MemberAvatar } from '../components/MemberAvatar';
import { Modal } from '../components/Modal';
import { PageHeader } from '../components/PageHeader';
import { StatusChip } from '../components/StatusChip';
import { useApp } from '../context/AppContext';
import { formatPaiseInr } from '../domain/money';
import { getTranslations } from '../i18n/translations';

/** Optional per-column class (e.g. hide a low-priority column on narrow screens). */
const columnClass = (meta: unknown): string | undefined => (meta as { className?: string } | undefined)?.className;


const columnHelper = createColumnHelper<DashboardMemberItemDto>();

export function MembersPage() {
  const { memberId } = useParams<{ memberId?: string }>();
  const { api, locale, session } = useApp();
  const t = getTranslations(locale);
  const navigate = useNavigate();
  const queryClient = useQueryClient();
  const isTa = locale === 'ta';
  const [sorting, setSorting] = useState<SortingState>([]);
  const [search, setSearch] = useState('');
  const [roleFilter, setRoleFilter] = useState('all');

  // Add Member modal
  const [addOpen, setAddOpen] = useState(false);
  const [newName, setNewName] = useState('');
  const [newNameTa, setNewNameTa] = useState('');
  const [newPhone, setNewPhone] = useState('+919000001099');
  const [newRole, setNewRole] = useState('member');
  const [newRate, setNewRate] = useState('3');
  const [newAiConsent, setNewAiConsent] = useState(true);
  const [addBusy, setAddBusy] = useState(false);

  // Edit Member panel
  const [editName, setEditName] = useState('');
  const [editNameTa, setEditNameTa] = useState('');
  const [editRole, setEditRole] = useState('member');
  const [editRate, setEditRate] = useState('2');
  const [editActive, setEditActive] = useState(true);
  const [editConsent, setEditConsent] = useState(true);
  const [saveBusy, setSaveBusy] = useState(false);
  const [saveNotice, setSaveNotice] = useState<string | null>(null);

  const { data: members = [], isLoading, error } = useQuery({
    queryKey: ['dashboard-members'],
    queryFn: () => api.getMembers(),
    enabled: Boolean(session),
  });

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return members.filter((m) => {
      if (roleFilter !== 'all' && m.role !== roleFilter) return false;
      if (!q) return true;
      return (
        m.display_name.toLowerCase().includes(q) ||
        m.display_name_ta.toLowerCase().includes(q) ||
        m.role.toLowerCase().includes(q)
      );
    });
  }, [members, search, roleFilter]);

  const selected = useMemo(
    () => (memberId ? members.find((m) => m.id === memberId) ?? null : null),
    [members, memberId],
  );

  useEffect(() => {
    if (!selected) return;
    setEditName(selected.display_name);
    setEditNameTa(selected.display_name_ta);
    setEditRole(selected.role);
    setEditRate(String(selected.daily_rate_units));
    setEditActive(selected.active);
    setEditConsent(selected.cloud_ai_consented);
    setSaveNotice(null);
  }, [selected]);

  const kpi = useMemo(() => {
    const total = members.length;
    const active = members.filter((m) => m.active).length;
    const capacity = members.filter((m) => m.active).reduce((s, m) => s + m.daily_rate_units, 0);
    const earned = members.reduce((s, m) => s + m.total_earned_paise, 0);
    return { total, active, capacity, earned };
  }, [members]);

  async function handleAddMember(e: FormEvent) {
    e.preventDefault();
    if (!newName.trim() || addBusy) return;
    setAddBusy(true);
    try {
      const created = await api.createMember({
        display_name: newName.trim(),
        display_name_ta: newNameTa.trim() || newName.trim(),
        phone_e164: newPhone.trim(),
        role: newRole,
        daily_rate_units: Math.max(1, Number.parseInt(newRate, 10) || 2),
        cloud_ai_consented: newAiConsent,
      });
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-members'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
      ]);
      setAddOpen(false);
      setNewName('');
      setNewNameTa('');
      navigate(`/members/${created.id}`);
    } finally {
      setAddBusy(false);
    }
  }

  async function handleSaveMember(e: FormEvent) {
    e.preventDefault();
    if (!selected || saveBusy) return;
    setSaveBusy(true);
    setSaveNotice(null);
    try {
      await api.updateMember(selected.id, {
        display_name: editName.trim(),
        display_name_ta: editNameTa.trim(),
        role: editRole,
        daily_rate_units: Math.max(1, Number.parseInt(editRate, 10) || 1),
        active: editActive,
        cloud_ai_consented: editConsent,
      });
      setSaveNotice('Saved member profile');
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-members'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] }),
      ]);
    } finally {
      setSaveBusy(false);
    }
  }

  const columns = useMemo(
    () => [
      columnHelper.accessor((m) => (isTa ? m.display_name_ta : m.display_name), {
        id: 'name',
        header: 'Member',
        cell: (info) => {
          const m = info.row.original;
          return (
            <div className="flex items-center gap-3">
              <MemberAvatar id={m.id} name={m.display_name} />
              <div>
                <div className="font-semibold" style={{ color: 'var(--text-primary)' }}>
                  {isTa ? m.display_name_ta : m.display_name}
                </div>
                <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                  {isTa ? m.display_name : m.display_name_ta}
                </div>
              </div>
            </div>
          );
        },
      }),
      columnHelper.accessor('role', {
        header: 'Role',
        cell: (info) => (
          <span
            className="rounded-full px-2.5 py-0.5 text-xs font-bold capitalize"
            style={{
              backgroundColor: 'var(--primary-50)',
              color: 'var(--primary-700)',
            }}
          >
            {info.getValue()}
          </span>
        ),
      }),
      columnHelper.accessor('daily_rate_units', {
        header: 'Capacity',
        meta: { className: 'hidden xl:table-cell' },
        cell: (info) => `${info.getValue()}/day`,
      }),
      columnHelper.accessor('completed_units', {
        header: 'Done / Assigned',
        cell: (info) => {
          const m = info.row.original;
          const pct = m.assigned_units > 0 ? Math.min(100, Math.round((m.completed_units * 100) / m.assigned_units)) : 0;
          return (
            <div className="flex min-w-[130px] items-center gap-2.5">
              <span className="font-display w-14 text-xs font-bold">
                {m.completed_units}/{m.assigned_units}
              </span>
              <div className="k-progress flex-1">
                <span style={{ width: `${pct}%` }} />
              </div>
            </div>
          );
        },
      }),
      columnHelper.accessor('total_earned_paise', {
        header: 'Total Earned',
        cell: (info) => (
          <span className="font-display font-bold">
            {formatPaiseInr(info.getValue())}
          </span>
        ),
      }),
      columnHelper.accessor('active', {
        header: 'Status',
        cell: (info) => (
          <StatusChip
            kind={info.getValue() ? 'onTrack' : 'waiting'}
            label={info.getValue() ? 'Active' : 'Inactive'}
          />
        ),
      }),
      columnHelper.accessor('cloud_ai_consented', {
        header: 'Cloud AI',
        meta: { className: 'hidden xl:table-cell' },
        cell: (info) => (
          <span
            className="rounded-full px-2.5 py-0.5 text-xs font-semibold"
            style={{
              backgroundColor: info.getValue()
                ? 'var(--success-100)'
                : 'var(--warning-100)',
              color: info.getValue() ? 'var(--success-500)' : 'var(--warning-500)',
            }}
          >
            {info.getValue() ? 'Consented' : 'Off'}
          </span>
        ),
      }),
    ],
    [isTa],
  );

  const table = useReactTable({
    data: filtered,
    columns,
    state: { sorting },
    onSortingChange: setSorting,
    getCoreRowModel: getCoreRowModel(),
    getSortedRowModel: getSortedRowModel(),
  });

  if (isLoading) {
    return (
      <div className="k-page" aria-busy="true">
        <div className="k-skeleton h-12 w-72" />
        <div className="k-skeleton h-24" />
        <div className="k-skeleton h-80" />
      </div>
    );
  }

  if (error) {
    return (
      <div className="k-card p-6 text-sm" style={{ color: 'var(--danger-500)' }}>
        Error loading members: {error instanceof Error ? error.message : String(error)}
      </div>
    );
  }

  return (
    <div className="k-page">
      <PageHeader
        icon={<Users className="h-6 w-6" aria-hidden="true" />}
        title={t.w05.title}
        subtitle="Manage SHG members, daily production capacity, active status, and AI voice consent."
        actions={
          <button
            type="button"
            data-testid="w05-add-member-btn"
            onClick={() => setAddOpen(true)}
            className="k-btn k-btn-primary h-11 px-5"
          >
            <UserPlus className="h-4 w-4" aria-hidden="true" />
            Add member
          </button>
        }
      />

      <div className="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-4">
        <KpiTile tone="mint" label="Total Members" value={String(kpi.total)} icon={<Users className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="sage" label="Active Members" value={String(kpi.active)} icon={<CheckCircle2 className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="aqua" label="Daily Capacity" value={`${kpi.capacity} u/day`} icon={<Gauge className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="cream" label="Total Earned" value={formatPaiseInr(kpi.earned)} icon={<Wallet className="h-6 w-6" aria-hidden="true" />} />
      </div>

      <div className={`grid items-start gap-5 ${selected ? 'xl:grid-cols-[minmax(0,1fr)_360px]' : ''}`}>
        <section className="k-card overflow-hidden">
          <div className="flex flex-wrap items-center gap-2.5 p-4">
            <div className="relative min-w-[200px] flex-1">
              <Search
                className="pointer-events-none absolute top-1/2 left-3 h-4 w-4 -translate-y-1/2"
                style={{ color: 'var(--text-secondary)' }}
                aria-hidden="true"
              />
              <input
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Search members by name (EN / தமிழ்)…"
                className="k-input w-full pl-9"
              />
            </div>
            <select
              aria-label="Filter members by role"
              value={roleFilter}
              onChange={(e) => setRoleFilter(e.target.value)}
              className="k-input"
            >
              <option value="all">All roles</option>
              <option value="leader">Leader</option>
              <option value="approver">Approver</option>
              <option value="member">Member</option>
            </select>
          </div>

          <div className="k-table-wrap">
            <table className="k-table">
              <thead>
                {table.getHeaderGroups().map((hg) => (
                  <tr key={hg.id}>
                    {hg.headers.map((header) => (
                      <th key={header.id} className={columnClass(header.column.columnDef.meta)}>
                        <button
                          type="button"
                          onClick={header.column.getToggleSortingHandler()}
                          className="k-th-btn"
                        >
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
                    onClick={() => navigate(`/members/${row.original.id}`)}
                  >
                    {row.getVisibleCells().map((cell) => (
                      <td key={cell.id} className={columnClass(cell.column.columnDef.meta)}>
                        {flexRender(cell.column.columnDef.cell, cell.getContext())}
                      </td>
                    ))}
                  </tr>
                ))}
                {filtered.length === 0 && (
                  <tr>
                    <td colSpan={7} className="py-10 text-center" style={{ color: 'var(--text-secondary)' }}>
                      No matching members found.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        </section>

        {selected && (
          <aside className="k-panel flex flex-col overflow-hidden" aria-label="Edit member">
            <div className="flex items-center justify-between border-b px-5 py-3.5" style={{ borderColor: 'var(--border)' }}>
              <h2 className="text-base font-bold">Manage Member</h2>
              <button
                type="button"
                onClick={() => navigate('/members')}
                aria-label="Close member panel"
                className="rounded-lg p-1.5 hover:bg-black/5"
              >
                <X className="h-4 w-4" />
              </button>
            </div>
            <form onSubmit={handleSaveMember} className="space-y-3.5 p-5">
              <div className="flex items-center gap-3">
                <MemberAvatar id={selected.id} name={selected.display_name} />
                <div>
                  <div className="text-sm font-bold">{selected.display_name}</div>
                  <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    Earned {formatPaiseInr(selected.total_earned_paise)}
                  </div>
                </div>
              </div>

              <div>
                <label htmlFor="edit-mem-en" className="mb-1 block text-xs font-semibold">
                  Name (English)
                </label>
                <input
                  id="edit-mem-en"
                  value={editName}
                  onChange={(e) => setEditName(e.target.value)}
                  className="k-input w-full"
                />
              </div>
              <div>
                <label htmlFor="edit-mem-ta" className="mb-1 block text-xs font-semibold">
                  Name (Tamil)
                </label>
                <input
                  id="edit-mem-ta"
                  value={editNameTa}
                  onChange={(e) => setEditNameTa(e.target.value)}
                  className="k-input w-full"
                />
              </div>
              <div className="grid grid-cols-2 gap-3">
                <div>
                  <label htmlFor="edit-mem-role" className="mb-1 block text-xs font-semibold">
                    Role
                  </label>
                  <select
                    id="edit-mem-role"
                    value={editRole}
                    onChange={(e) => setEditRole(e.target.value)}
                    className="k-input w-full"
                  >
                    <option value="member">Member</option>
                    <option value="approver">Approver</option>
                    <option value="leader">Leader</option>
                  </select>
                </div>
                <div>
                  <label htmlFor="edit-mem-rate" className="mb-1 block text-xs font-semibold">
                    Daily Capacity
                  </label>
                  <input
                    id="edit-mem-rate"
                    type="number"
                    min={1}
                    value={editRate}
                    onChange={(e) => setEditRate(e.target.value)}
                    className="k-input w-full"
                  />
                </div>
              </div>

              <label className="flex items-center justify-between rounded-xl border px-3 py-2.5 text-xs font-semibold" style={{ borderColor: 'var(--border)' }}>
                <span>Active for new orders</span>
                <input
                  type="checkbox"
                  checked={editActive}
                  onChange={(e) => setEditActive(e.target.checked)}
                  className="h-4 w-4 accent-[#0F6E55]"
                />
              </label>

              <label className="flex items-center justify-between rounded-xl border px-3 py-2.5 text-xs font-semibold" style={{ borderColor: 'var(--border)' }}>
                <span className="flex items-center gap-1.5">
                  <Sparkles className="h-3.5 w-3.5" style={{ color: 'var(--primary-500)' }} aria-hidden="true" />
                  Cloud AI voice consent
                </span>
                <input
                  type="checkbox"
                  checked={editConsent}
                  onChange={(e) => setEditConsent(e.target.checked)}
                  className="h-4 w-4 accent-[#0F6E55]"
                />
              </label>

              {saveNotice && (
                <p className="text-xs font-bold" style={{ color: 'var(--success-500)' }}>
                  {saveNotice} ✓
                </p>
              )}

              <button type="submit" disabled={saveBusy} className="k-btn k-btn-primary w-full">
                {saveBusy ? 'Saving...' : 'Save Changes'}
              </button>
            </form>
          </aside>
        )}
      </div>

      <Modal
        open={addOpen}
        onClose={() => setAddOpen(false)}
        title="Add SHG Member"
        subtitle="New member will sync to the group roster immediately."
        maxWidthClass="max-w-md"
        footer={
          <>
            <button type="button" onClick={() => setAddOpen(false)} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button
              type="submit"
              form="add-member-form"
              data-testid="w05-submit-member-btn"
              disabled={addBusy}
              className="k-btn k-btn-primary"
            >
              {addBusy ? 'Adding...' : 'Add Member'}
            </button>
          </>
        }
      >
        <form id="add-member-form" onSubmit={handleAddMember} className="space-y-3">
          <div>
            <label htmlFor="add-mem-en" className="mb-1 block text-xs font-semibold">
              Display Name (English) *
            </label>
            <input
              id="add-mem-en"
              data-testid="w05-member-name"
              required
              value={newName}
              onChange={(e) => setNewName(e.target.value)}
              placeholder="e.g. Kalpana"
              className="k-input w-full"
            />
          </div>
          <div>
            <label htmlFor="add-mem-ta" className="mb-1 block text-xs font-semibold">
              Display Name (Tamil)
            </label>
            <input
              id="add-mem-ta"
              value={newNameTa}
              onChange={(e) => setNewNameTa(e.target.value)}
              placeholder="e.g. கல்பனா"
              className="k-input w-full"
            />
          </div>
          <div>
            <label htmlFor="add-mem-phone" className="mb-1 block text-xs font-semibold">
              Phone (E.164, used only for login) *
            </label>
            <input
              id="add-mem-phone"
              required
              value={newPhone}
              onChange={(e) => setNewPhone(e.target.value)}
              className="k-input w-full"
            />
          </div>
          <div className="grid grid-cols-2 gap-3">
            <div>
              <label htmlFor="add-mem-role" className="mb-1 block text-xs font-semibold">
                Role
              </label>
              <select
                id="add-mem-role"
                value={newRole}
                onChange={(e) => setNewRole(e.target.value)}
                className="k-input w-full"
              >
                <option value="member">Member</option>
                <option value="approver">Approver</option>
              </select>
            </div>
            <div>
              <label htmlFor="add-mem-rate" className="mb-1 block text-xs font-semibold">
                Daily Rate (units/day)
              </label>
              <input
                id="add-mem-rate"
                type="number"
                min={1}
                value={newRate}
                onChange={(e) => setNewRate(e.target.value)}
                className="k-input w-full"
              />
            </div>
          </div>
          <label className="flex items-center gap-2 text-xs font-semibold">
            <input
              type="checkbox"
              checked={newAiConsent}
              onChange={(e) => setNewAiConsent(e.target.checked)}
              className="h-4 w-4 accent-[#0F6E55]"
            />
            Member gave spoken Cloud AI voice consent
          </label>
        </form>
      </Modal>
    </div>
  );
}
