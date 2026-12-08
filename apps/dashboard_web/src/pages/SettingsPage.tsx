import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Info, RotateCcw, Save, Settings } from 'lucide-react';
import { useEffect, useState, type FormEvent } from 'react';
import { PageHeader } from '../components/PageHeader';
import { useApp } from '../context/AppContext';
import { getTranslations } from '../i18n/translations';

const DISCLOSURES = [
  {
    title: 'Leader Sign-In (Sandbox Auth)',
    body: 'Uses local SHG Group Leader credentials with automatic offline workspace support.',
  },
  {
    title: 'UPI Payouts (Simulated — no real money moved)',
    body: 'SIMULATED_UPI generates synthetic SIM_UPI_* references and never moves real funds or stores full VPA IDs.',
  },
  {
    title: 'Buyer Notification Sandbox',
    body: 'Buyer deadline-extension messages are stored in Sandbox status and are not sent via WhatsApp/SMS.',
  },
  {
    title: 'LokOS Integration (Simulated / Sandbox)',
    body: 'Federation/MIS sync uses a local Sandbox format and does not transmit live records to SRLM LokOS servers.',
  },
  {
    title: 'Groq Cloud LLM & Whisper STT (USA)',
    body: 'Used strictly when Cloud AI consent is enabled for hard utterances, explanations, and coordinator fallback. Voice is not stored by Kuralvi and Groq API data is not used for model training.',
  },
  {
    title: 'Lyzr Studio Web Coordinator',
    body: 'Receives PII-minimized read-only snapshots (entity IDs, first names, unit counts, totals) excluding phone numbers and PINs; never computes money or writes.',
  },
];

export function SettingsPage() {
  const { api, session, isLocalMode, resetLocalData, isOnline, setIsOnline, apiBaseUrl, locale } = useApp();
  const t = getTranslations(locale);
  const queryClient = useQueryClient();

  const { data: summary } = useQuery({
    queryKey: ['dashboard-summary'],
    queryFn: () => api.getSummary(),
    enabled: Boolean(session) && isOnline,
  });

  const [groupName, setGroupName] = useState('');
  const [village, setVillage] = useState('');
  const [district, setDistrict] = useState('');
  const [language, setLanguage] = useState('ta');
  const [saving, setSaving] = useState(false);
  const [savedMsg, setSavedMsg] = useState<string | null>(null);

  useEffect(() => {
    if (!summary?.group) return;
    setGroupName(summary.group.name);
    setVillage(summary.group.village);
    setDistrict(summary.group.district);
    setLanguage(summary.group.language);
  }, [summary?.group]);

  async function handleSaveGroup(e: FormEvent) {
    e.preventDefault();
    if (!groupName.trim() || saving) return;
    setSaving(true);
    setSavedMsg(null);
    try {
      await api.updateGroup({
        name: groupName.trim(),
        village: village.trim(),
        district: district.trim(),
        language,
      });
      setSavedMsg('Group profile saved ✓');
      await queryClient.invalidateQueries({ queryKey: ['dashboard-summary'] });
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="k-page">
      <PageHeader
        icon={<Settings className="h-6 w-6" aria-hidden="true" />}
        title={t.w11.title}
        subtitle="Manage SHG group profile, connectivity mode, and platform transparency disclosures."
      />

      {summary?.group && (
        <form onSubmit={handleSaveGroup} className="k-card space-y-4 p-5">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 className="k-card-title">SHG Group Profile</h2>
            {savedMsg && (
              <span className="text-xs font-bold" style={{ color: 'var(--success-500)' }}>
                {savedMsg}
              </span>
            )}
          </div>
          <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4">
            <div>
              <label htmlFor="grp-name" className="mb-1 block text-xs font-semibold">
                SHG Name
              </label>
              <input
                id="grp-name"
                value={groupName}
                onChange={(e) => setGroupName(e.target.value)}
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="grp-village" className="mb-1 block text-xs font-semibold">
                Village
              </label>
              <input
                id="grp-village"
                value={village}
                onChange={(e) => setVillage(e.target.value)}
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="grp-district" className="mb-1 block text-xs font-semibold">
                District
              </label>
              <input
                id="grp-district"
                value={district}
                onChange={(e) => setDistrict(e.target.value)}
                className="k-input w-full"
              />
            </div>
            <div>
              <label htmlFor="grp-lang" className="mb-1 block text-xs font-semibold">
                Default Group Language
              </label>
              <select
                id="grp-lang"
                value={language}
                onChange={(e) => setLanguage(e.target.value)}
                className="k-input w-full"
              >
                <option value="ta">தமிழ் (Tamil)</option>
                <option value="en">English</option>
              </select>
            </div>
          </div>
          <div className="flex justify-end">
            <button type="submit" disabled={saving || !isOnline} className="k-btn k-btn-primary">
              <Save className="h-4 w-4" aria-hidden="true" />
              {saving ? 'Saving...' : 'Save Group Profile'}
            </button>
          </div>
        </form>
      )}

      <div className="k-card divide-y" style={{ borderColor: 'var(--border)' }}>
        <div className="flex items-center justify-between gap-4 p-5">
          <div>
            <div className="text-sm font-bold" style={{ color: 'var(--text-primary)' }}>
              {t.w11.connectivityTitle}
            </div>
            <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
              {isOnline ? t.w11.onlineDesc : t.w11.offlineDesc}
            </div>
          </div>
          <label className="inline-flex cursor-pointer items-center gap-2">
            <input
              type="checkbox"
              role="switch"
              data-testid="w11-online-toggle"
              aria-label={t.w11.connectivityTitle}
              checked={isOnline}
              onChange={(e) => setIsOnline(e.target.checked)}
              className="h-5 w-5 accent-[#0F6E55]"
            />
            <span className="text-xs font-bold">
              {isOnline ? 'Online' : 'Offline'}
            </span>
          </label>
        </div>

        {isLocalMode && (
          <div className="flex flex-wrap items-center justify-between gap-4 p-5">
            <div>
              <div className="text-sm font-bold" style={{ color: 'var(--text-primary)' }}>
                Local Workspace Storage
              </div>
              <div className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                Stored locally in browser storage. Reset anytime to restore baseline Mullai SHG records.
              </div>
            </div>
            <button type="button" onClick={resetLocalData} className="k-btn k-btn-ghost">
              <RotateCcw className="h-4 w-4" aria-hidden="true" />
              Reset Local Data
            </button>
          </div>
        )}

        <div className="p-5">
          <div className="text-sm font-bold" style={{ color: 'var(--text-primary)' }}>
            {t.w11.apiBaseUrlLabel}
          </div>
          <div className="mt-1 font-mono text-xs" style={{ color: 'var(--text-secondary)' }}>
            {isLocalMode ? 'Local SHG Workspace (Offline-first)' : apiBaseUrl}
          </div>
        </div>
      </div>

      <section className="space-y-3">
        <h2 className="text-base font-bold" style={{ color: 'var(--text-primary)' }}>
          {t.w11.disclosuresHeading}
        </h2>
        <div className="k-card divide-y" style={{ borderColor: 'var(--border)' }}>
          {DISCLOSURES.map((d) => (
            <div key={d.title} className="flex items-start gap-3 p-4">
              <Info
                className="mt-0.5 h-4 w-4 shrink-0"
                style={{ color: 'var(--primary-600)' }}
                aria-hidden="true"
              />
              <div>
                <div className="text-sm font-semibold" style={{ color: 'var(--text-primary)' }}>
                  {d.title}
                </div>
                <div className="mt-0.5 text-xs" style={{ color: 'var(--text-secondary)' }}>
                  {d.body}
                </div>
              </div>
            </div>
          ))}
        </div>
      </section>
    </div>
  );
}
