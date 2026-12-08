import { useQuery, useQueryClient } from '@tanstack/react-query';
import { FileCheck2 } from 'lucide-react';
import { useMemo, useState } from 'react';
import { ApiError, type PayoutBatchDto } from '../api/types';
import { PageHeader } from '../components/PageHeader';
import { QuorumChecklist } from '../components/QuorumChecklist';
import { StatusChip } from '../components/StatusChip';
import { useApp } from '../context/AppContext';
import { formatPaiseInr } from '../domain/money';
import { getTranslations } from '../i18n/translations';

export function ApprovalsPage() {
  const { api, locale, session, isOnline } = useApp();
  const t = getTranslations(locale);
  const queryClient = useQueryClient();

  const [releasing, setReleasing] = useState(false);
  const [releaseError, setReleaseError] = useState<string | null>(null);
  const [releasedBatch, setReleasedBatch] = useState<PayoutBatchDto | null>(null);

  const isLeader = session?.role === 'leader';

  const { data, isLoading, error } = useQuery({
    queryKey: ['dashboard-ledgers'],
    queryFn: () => api.getLedgers(),
    enabled: Boolean(session),
  });

  const { data: members = [] } = useQuery({
    queryKey: ['dashboard-members'],
    queryFn: () => api.getMembers(),
    enabled: Boolean(session),
  });

  const memberNameById = useMemo(
    () => new Map(members.map((m) => [m.id, locale === 'ta' ? m.display_name_ta : m.display_name])),
    [members, locale],
  );

  if (isLoading) {
    return (
      <div className="k-page" aria-busy="true">
        <div className="k-skeleton h-12 w-72" />
        <div className="k-skeleton h-72" />
      </div>
    );
  }

  if (error || !data) {
    return (
      <div className="k-card p-6 text-sm" style={{ color: 'var(--danger-500)' }}>
        Error loading approvals:{' '}
        {error instanceof Error ? error.message : String(error)}
      </div>
    );
  }

  const item = data.items[0] ?? null;
  const batch = releasedBatch ?? item?.payout_batch ?? null;

  async function handleRelease(ledgerId: string) {
    if (releasing || !isOnline) return;
    setReleasing(true);
    setReleaseError(null);
    try {
      const next = await api.releasePayout(ledgerId);
      setReleasedBatch(next);
      await queryClient.invalidateQueries({ queryKey: ['dashboard-ledgers'] });
    } catch (err) {
      if (err instanceof ApiError) {
        setReleaseError(`${err.code}: ${err.message}`);
      } else {
        setReleaseError(String(err));
      }
    } finally {
      setReleasing(false);
    }
  }

  return (
    <div className="k-page">
      <PageHeader
        icon={<FileCheck2 className="h-6 w-6" aria-hidden="true" />}
        title={t.w07.title}
        subtitle="Verify group quorum requirements and authorize simulated SHG payout batches."
      />

      <div
        data-testid="w07-simulated-disclaimer"
        className="rounded-2xl px-4 py-3 text-sm font-bold"
        style={{
          backgroundColor: 'var(--info-100)',
          color: 'var(--info-500)',
        }}
      >
        {data.disclaimer}
      </div>

      {!item ? (
        <div className="k-card p-6 text-sm" style={{ color: 'var(--text-secondary)' }}>
          No ledger awaiting approval.
        </div>
      ) : (
        <>
          <QuorumChecklist
            items={[
              {
                label: 'Server verification',
                actor: item.verified ? 'Hash matched' : 'Needs verify',
                completed: item.verified,
              },
              {
                label: 'Leader approval',
                actor: 'Group Leader',
                completed: item.quorum.leader_approved,
              },
              {
                label: 'Second approver (≠ leader)',
                actor: 'Second Approver',
                completed: item.quorum.second_approver_approved,
              },
              {
                label: `Member acknowledgements (${item.quorum.effective_acks}/${item.quorum.required_acks})`,
                actor: `${item.quorum.members_with_lines} members with lines`,
                completed: item.quorum.effective_acks >= item.quorum.required_acks,
              },
              {
                label: 'Dispute window closed & 0 open disputes',
                actor: `${item.quorum.open_disputes} open disputes`,
                completed:
                  item.quorum.dispute_window_closed &&
                  item.quorum.open_disputes === 0,
              },
            ]}
            primaryLabel={releasing ? t.w07.releasing : t.w07.releaseBtn}
            disabledReason={
              !isOnline
                ? 'Payout release is online-only.'
                : !isLeader
                  ? 'Only group leader can trigger payout release.'
                  : item.quorum.missing.length === 0
                    ? null
                    : `Waiting for: ${item.quorum.missing.join(', ')}`
            }
            busy={releasing}
            onPrimaryPressed={
              isOnline && isLeader && item.quorum.allowed && !releasing
                ? () => void handleRelease(item.ledger_id)
                : null
            }
          />

          {releaseError && (
            <p className="text-xs font-semibold" style={{ color: 'var(--danger-500)' }}>
              {releaseError}
            </p>
          )}

          <section className="k-card overflow-hidden">
            <div className="k-card-head pb-3">
              <h2 className="k-card-title">{t.w07.txnsTitle}</h2>
            </div>

            {!batch ? (
              <p className="px-5 pb-5 text-sm" style={{ color: 'var(--text-secondary)' }}>
                No payout batch released yet.
              </p>
            ) : (
              <div className="k-table-wrap">
                <table className="k-table">
                  <thead>
                    <tr>
                      <th>Member</th>
                      <th className="text-right">Amount</th>
                      <th>Status</th>
                      <th>Simulated Ref</th>
                      <th className="text-right">Attempts</th>
                    </tr>
                  </thead>
                  <tbody>
                    {batch.txns.map((txn) => (
                      <tr key={txn.id}>
                        <td className="font-semibold">
                          {memberNameById.get(txn.member_id) ?? txn.member_id}
                        </td>
                        <td className="font-display text-right font-bold">
                          {formatPaiseInr(txn.amount_paise)}
                        </td>
                        <td>
                          <StatusChip
                            kind={txn.status === 'done' ? 'paidSimulated' : 'waiting'}
                          />
                        </td>
                        <td className="font-mono text-xs">
                          {txn.provider_ref ?? '—'}
                        </td>
                        <td className="text-right">{txn.attempts}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
        </>
      )}
    </div>
  );
}
