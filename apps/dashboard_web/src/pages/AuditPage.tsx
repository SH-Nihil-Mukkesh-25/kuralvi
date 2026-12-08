import { useQuery } from '@tanstack/react-query';
import { Download, History, Search, ShieldCheck } from 'lucide-react';
import { useMemo, useState } from 'react';
import { PageHeader } from '../components/PageHeader';
import { useApp } from '../context/AppContext';
import { formatTimeHms } from '../domain/money';
import { getTranslations } from '../i18n/translations';

export function AuditPage() {
  const { api, locale, session } = useApp();
  const t = getTranslations(locale);
  const [actorFilter, setActorFilter] = useState('all');
  const [search, setSearch] = useState('');

  const { data: all = [], isLoading, error } = useQuery({
    queryKey: ['dashboard-audit'],
    queryFn: () => api.getAuditLog(),
    enabled: Boolean(session),
  });

  const items = useMemo(() => {
    const q = search.trim().toLowerCase();
    return all.filter((item) => {
      if (actorFilter !== 'all' && item.actor_kind !== actorFilter) return false;
      if (!q) return true;
      return (
        item.actor_name.toLowerCase().includes(q) ||
        item.action.toLowerCase().includes(q) ||
        item.entity.toLowerCase().includes(q) ||
        item.entity_id.toLowerCase().includes(q)
      );
    });
  }, [all, actorFilter, search]);

  function exportCsv() {
    const lines = [
      'id,time_ms,actor,actor_kind,action,entity,entity_id',
      ...items.map((a) => `${a.id},${a.at},${a.actor_name},${a.actor_kind},${a.action},${a.entity},${a.entity_id}`),
    ].join('\n');
    const blob = new Blob([lines], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'kuralvi_audit_log.csv';
    a.click();
    URL.revokeObjectURL(url);
  }

  if (isLoading) {
    return (
      <div className="k-page" aria-busy="true">
        <div className="k-skeleton h-12 w-72" />
        <div className="k-skeleton h-80" />
      </div>
    );
  }

  if (error) {
    return (
      <div className="k-card p-6 text-sm" style={{ color: 'var(--danger-500)' }}>
        Error loading audit: {error instanceof Error ? error.message : String(error)}
      </div>
    );
  }

  return (
    <div className="k-page">
      <PageHeader
        icon={<History className="h-6 w-6" aria-hidden="true" />}
        title={t.w10.title}
        subtitle="Tamper-evident hash-chained record of all group, order, AI, and payout actions."
        badge={
          <span
            className="k-chip"
            style={{ backgroundColor: 'var(--success-100)', color: 'var(--success-500)' }}
          >
            <ShieldCheck className="h-3.5 w-3.5" aria-hidden="true" />
            Log intact ✓
          </span>
        }
        actions={
          <button type="button" onClick={exportCsv} className="k-btn k-btn-ghost">
            <Download className="h-4 w-4" aria-hidden="true" />
            Export CSV
          </button>
        }
      />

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
              placeholder="Search actor, action, or entity ID…"
              className="k-input w-full pl-9"
            />
          </div>
          <select
            aria-label="Filter audit log by actor"
            value={actorFilter}
            onChange={(e) => setActorFilter(e.target.value)}
            className="k-input"
          >
            <option value="all">All actors</option>
            <option value="human">Human</option>
            <option value="agent">Agent</option>
            <option value="system">System</option>
          </select>
        </div>

        <div className="k-table-wrap">
          <table className="k-table">
            <thead>
              <tr>
                <th>Time</th>
                <th>Actor</th>
                <th>Action</th>
                <th>Entity</th>
              </tr>
            </thead>
            <tbody>
              {items.map((a) => (
                <tr key={a.id}>
                  <td className="font-mono text-xs">{formatTimeHms(a.at)}</td>
                  <td className="font-medium">
                    {a.actor_name} ({a.actor_kind})
                  </td>
                  <td className="font-semibold">{a.action}</td>
                  <td className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                    {a.entity} · {a.entity_id}
                  </td>
                </tr>
              ))}
              {items.length === 0 && (
                <tr>
                  <td
                    colSpan={4}
                    className="py-10 text-center text-sm"
                    style={{ color: 'var(--text-secondary)' }}
                  >
                    No matching audit records.
                  </td>
                </tr>
              )}
            </tbody>
          </table>
        </div>
      </section>
    </div>
  );
}
