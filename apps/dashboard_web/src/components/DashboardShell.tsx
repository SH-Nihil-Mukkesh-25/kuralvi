import { useQuery } from '@tanstack/react-query';
import {
  BarChart3,
  Bell,
  ChevronDown,
  ClipboardList,
  CreditCard,
  FileCheck2,
  History,
  Home,
  LogOut,
  Menu,
  MessageSquare,
  Package,
  RefreshCw,
  RotateCcw,
  Search,
  Settings,
  Sparkles,
  Users,
  Wifi,
  WifiOff,
  X,
} from 'lucide-react';
import { useEffect, useState, type ReactNode } from 'react';
import { NavLink, Outlet, useNavigate } from 'react-router-dom';
import type { DashboardSummaryDto } from '../api/types';
import { useApp } from '../context/AppContext';
import { formatTimeHms } from '../domain/money';
import { getTranslations } from '../i18n/translations';
import { AiCoordinatorRail } from './AiCoordinatorRail';
import { CollectiveIllustration } from './Illustration';
import { SearchModal } from './SearchModal';

export interface ShellOutletContext {
  openAi: () => void;
  openLiveVoice: () => void;
  summary: DashboardSummaryDto | undefined;
}

interface NavDestination {
  group: 'work' | 'money' | 'group';
  to: string;
  labelKey: keyof ReturnType<typeof getTranslations>['nav'];
  icon: ReactNode;
  end?: boolean;
  badgeType?: 'orders' | 'approvals';
}

const ICON = 'h-[18px] w-[18px]';

const NAV_DESTINATIONS: NavDestination[] = [
  { group: 'work', to: '/', labelKey: 'dashboard', icon: <Home className={ICON} aria-hidden="true" />, end: true },
  {
    group: 'work',
    to: '/orders',
    labelKey: 'orders',
    icon: <ClipboardList className={ICON} aria-hidden="true" />,
    badgeType: 'orders',
  },
  { group: 'work', to: '/members', labelKey: 'members', icon: <Users className={ICON} aria-hidden="true" /> },
  { group: 'money', to: '/finance', labelKey: 'finance', icon: <CreditCard className={ICON} aria-hidden="true" /> },
  {
    group: 'money',
    to: '/approvals',
    labelKey: 'approvals',
    icon: <FileCheck2 className={ICON} aria-hidden="true" />,
    badgeType: 'approvals',
  },
  {
    group: 'group',
    to: '/announcements',
    labelKey: 'announcements',
    icon: <MessageSquare className={ICON} aria-hidden="true" />,
  },
  { group: 'work', to: '/inventory', labelKey: 'inventory', icon: <Package className={ICON} aria-hidden="true" /> },
  { group: 'money', to: '/reports', labelKey: 'reports', icon: <BarChart3 className={ICON} aria-hidden="true" /> },
  { group: 'group', to: '/audit', labelKey: 'audit', icon: <History className={ICON} aria-hidden="true" /> },
  { group: 'group', to: '/settings', labelKey: 'settings', icon: <Settings className={ICON} aria-hidden="true" /> },
];

const NAV_GROUPS: { id: NavDestination['group']; en: string; ta: string }[] = [
  { id: 'work', en: 'Work', ta: 'வேலை' },
  { id: 'money', en: 'Money', ta: 'பணம்' },
  { id: 'group', en: 'Group', ta: 'குழு' },
];

function initialsOf(name: string): string {
  const parts = name.replace(/\(.*?\)/g, '').trim().split(/\s+/).filter(Boolean);
  return parts.slice(0, 2).map((p) => p.charAt(0).toUpperCase()).join('') || 'K';
}

export function DashboardShell() {
  const {
    api,
    session,
    setSession,
    isLocalMode,
    resetLocalData,
    locale,
    setLocale,
    isOnline,
    setIsOnline,
    pollingIntervalMs,
    clearChat,
  } = useApp();
  const t = getTranslations(locale);
  const navigate = useNavigate();

  const [mobileNavOpen, setMobileNavOpen] = useState(false);
  const [aiOpen, setAiOpen] = useState(false);
  const [startLiveVoice, setStartLiveVoice] = useState(false);
  const [searchOpen, setSearchOpen] = useState(false);
  const [profileOpen, setProfileOpen] = useState(false);

  const summaryQuery = useQuery({
    queryKey: ['dashboard-summary'],
    queryFn: () => api.getSummary(),
    enabled: Boolean(session) && isOnline,
    refetchInterval: isOnline ? pollingIntervalMs : false,
  });
  const summary = summaryQuery.data;

  useEffect(() => {
    function handleKeyDown(e: KeyboardEvent) {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        setSearchOpen((prev) => !prev);
      }
      if (e.key === 'Escape') {
        setAiOpen(false);
        setProfileOpen(false);
      }
    }
    window.addEventListener('keydown', handleKeyDown);
    return () => window.removeEventListener('keydown', handleKeyDown);
  }, []);

  const pendingProposals = summary?.agent_inbox.filter((p) => p.status === 'pending').length ?? 0;
  const activeOrdersCount = summary?.kpis.active_orders_count ?? 0;
  const displayName = session?.displayName ?? 'Kavitha';

  function handleSignOut() {
    clearChat();
    setSession(null);
    navigate('/login');
  }

  function renderBadge(item: NavDestination, isActive: boolean) {
    if (item.badgeType === 'orders' && activeOrdersCount > 0) {
      return (
        <span
          className="shrink-0 rounded-full px-2 py-0.5 text-[10px] font-bold whitespace-nowrap"
          style={
            isActive
              ? { backgroundColor: '#0F6E55', color: '#fff' }
              : { backgroundColor: 'rgba(221, 245, 232, 0.18)', color: '#DDF5E8' }
          }
        >
          {activeOrdersCount} {locale === 'ta' ? 'செயல்' : 'Active'}
        </span>
      );
    }
    if (item.badgeType === 'approvals' && pendingProposals > 0) {
      return (
        <span
          className="rounded-full px-2 py-0.5 text-[10px] font-bold"
          style={{ backgroundColor: 'var(--coral-500)', color: '#fff' }}
        >
          {pendingProposals}
        </span>
      );
    }
    return null;
  }

  const sidebarContent = (
    <div
      className="flex h-full w-[264px] flex-col text-white"
      style={{ background: 'linear-gradient(180deg, var(--sidebar-top), var(--sidebar-bottom))' }}
    >
      <div className="flex items-center gap-3 px-6 pt-6 pb-5">
        <span
          className="inline-flex h-10 w-10 items-center justify-center rounded-2xl text-lg font-bold text-white shadow-sm"
          style={{ backgroundColor: 'var(--coral-500)' }}
          aria-hidden="true"
        >
          கு
        </span>
        <div>
          <div className="font-display text-[1.15rem] leading-tight font-bold">{t.brandTitle}</div>
          <div className="text-[11px] text-white/75">{t.brandSubtitle}</div>
        </div>
      </div>

      <nav className="k-scroll-thin min-h-0 flex-1 overflow-y-auto px-3.5 pb-3" aria-label="Main navigation">
        {NAV_GROUPS.map((group) => (
          <div key={group.id} className="mb-3 last:mb-0">
            <p className="px-3.5 pt-2 pb-1.5 text-[11px] font-semibold text-white/50">
              {locale === 'ta' ? group.ta : group.en}
            </p>
            <div className="space-y-0.5">
        {NAV_DESTINATIONS.filter((item) => item.group === group.id).map((item) => (
          <NavLink
            key={item.to}
            to={item.to}
            end={item.end}
            onClick={() => setMobileNavOpen(false)}
            className={({ isActive }) =>
              `group flex items-center justify-between gap-2 rounded-xl px-3.5 py-[9px] text-[0.88rem] font-semibold transition-colors ${
                isActive ? 'shadow-sm' : 'hover:bg-white/10'
              }`
            }
            style={({ isActive }) =>
              isActive
                ? { backgroundColor: 'var(--sidebar-active-bg)', color: 'var(--sidebar-active-fg)' }
                : { color: 'var(--sidebar-text)' }
            }
          >
            {({ isActive }) => (
              <>
                <span className="flex min-w-0 items-center gap-3">
                  <span className="shrink-0">{item.icon}</span>
                  <span className="truncate whitespace-nowrap">{t.nav[item.labelKey]}</span>
                </span>
                {renderBadge(item, isActive)}
              </>
            )}
          </NavLink>
        ))}
            </div>
          </div>
        ))}
      </nav>

      <div className="mx-3.5 mb-3">
        <button
          type="button"
          onClick={() => setIsOnline(!isOnline)}
          className="w-full rounded-2xl border border-white/10 bg-white/[0.07] px-3.5 py-3 text-left text-xs transition-colors hover:bg-white/[0.12]"
        >
          <div className="flex items-center gap-2 font-bold">
            {isOnline ? (
              <Wifi className="h-4 w-4 text-[#addac3]" aria-hidden="true" />
            ) : (
              <WifiOff className="h-4 w-4 text-[#ffd79a]" aria-hidden="true" />
            )}
            <span>{isOnline ? 'Sync & Connectivity' : 'Offline Mode'}</span>
            <span
              className="ml-auto rounded-full px-2 py-0.5 text-[10px] font-bold"
              style={
                isOnline
                  ? { backgroundColor: 'rgba(173,218,195,0.22)', color: '#d6ede1' }
                  : { backgroundColor: '#F2A31B', color: '#14231D' }
              }
            >
              {isOnline ? 'Online' : 'Active'}
            </span>
          </div>
          <div className="mt-1 flex items-center gap-1.5 text-[11px] text-white/75">
            <RefreshCw className="h-3 w-3" aria-hidden="true" />
            <span>
              {t.topbar.lastSynced}: {formatTimeHms(summary?.last_synced_at_ms)}
            </span>
          </div>
        </button>
      </div>

      <div className="overflow-hidden" style={{ backgroundColor: 'var(--sidebar-bottom)' }}>
        <div className="relative">
          <div
            className="pointer-events-none absolute inset-x-0 top-0 h-5"
            style={{ background: 'linear-gradient(180deg, var(--sidebar-bottom), transparent)' }}
          />
          <CollectiveIllustration className="k-sidebar-art block w-full object-cover" />
        </div>
        <div className="k-sidebar-tagline px-4 pt-2 pb-4 text-center" style={{ backgroundColor: 'var(--sidebar-bottom)' }}>
          <p className="font-display text-[0.95rem] leading-snug font-bold text-[#ddf5e8]">
            {t.empoweringTagline}
          </p>
          <p className="mt-0.5 text-[10.5px] leading-tight text-white/65">
            {locale === 'ta'
              ? 'ஆர்டர்கள், வேலை மற்றும் கட்டணங்களை எளிதாக நிர்வகிக்கவும்.'
              : 'Manage orders, work, payments and grow together.'}
          </p>
        </div>
      </div>
    </div>
  );

  return (
    <div className="flex h-screen w-full overflow-hidden" style={{ backgroundColor: 'var(--bg)' }}>
      <aside className="hidden md:flex md:shrink-0">{sidebarContent}</aside>

      {mobileNavOpen && (
        <div className="fixed inset-0 z-40 flex bg-black/45 md:hidden" onClick={() => setMobileNavOpen(false)}>
          <div onClick={(e) => e.stopPropagation()} className="relative h-full">
            {sidebarContent}
            <button
              type="button"
              onClick={() => setMobileNavOpen(false)}
              aria-label="Close navigation menu"
              className="absolute top-3 right-3 rounded-lg bg-white/15 p-1 text-white"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>
      )}

      <div className="flex min-w-0 flex-1 flex-col overflow-hidden">
        <header
          className="sticky top-0 z-20 flex min-h-[64px] flex-wrap items-center gap-x-3 gap-y-2 border-b sm:min-h-[76px] sm:gap-x-4 bg-white/90 px-5 py-3 backdrop-blur-md lg:px-10"
          style={{ borderColor: 'var(--border)' }}
        >
          <button
            type="button"
            onClick={() => setMobileNavOpen(true)}
            aria-label="Open navigation menu"
            className="rounded-xl border p-2 md:hidden"
            style={{ borderColor: 'var(--border)' }}
          >
            <Menu className="h-5 w-5" />
          </button>

          <button
            type="button"
            onClick={() => navigate('/settings')}
            className="flex items-center gap-3 rounded-xl px-1.5 py-1 text-left transition-colors hover:bg-[#F6F7F4]"
          >
            <img
              src="/images/shg-group-avatar.png"
              alt="Mullai SHG"
              className="h-11 w-11 shrink-0 rounded-full object-cover ring-2 ring-[#E8E4DC]"
            />
            <span className="leading-tight">
              <span className="flex items-center gap-1 text-[1rem] font-bold" style={{ color: 'var(--text-primary)' }}>
                {summary?.group.name ?? 'Mullai SHG'}
                <ChevronDown className="h-3.5 w-3.5 opacity-55" aria-hidden="true" />
              </span>
              <span className="block text-xs" style={{ color: 'var(--text-secondary)' }}>
                {summary ? `${summary.group.village}, ${summary.group.district}` : 'Tamil Nadu'}
              </span>
            </span>
          </button>

          <button
            type="button"
            onClick={() => setSearchOpen(true)}
            className="mx-auto hidden h-11 min-w-[220px] max-w-[440px] flex-1 items-center gap-3 rounded-full border px-4 text-left text-sm transition-colors hover:border-[#addac3] sm:inline-flex"
            style={{ borderColor: 'var(--border)', color: 'var(--text-secondary)', backgroundColor: '#FAF9F6' }}
          >
            <Search className="h-4 w-4" aria-hidden="true" />
            <span className="flex-1 truncate">{t.topbar.searchPlaceholder}</span>
            <kbd className="rounded-md border bg-white px-1.5 py-0.5 text-[10px] font-semibold" style={{ borderColor: 'var(--border)' }}>
              Ctrl+K
            </kbd>
          </button>

          <div className="ml-auto flex items-center gap-2 sm:gap-3">
            <span
              className="k-chip hidden py-1.5 sm:inline-flex"
              style={{
                backgroundColor: isOnline ? '#EAF7F0' : 'var(--warning-100)',
                color: isOnline ? 'var(--success-500)' : 'var(--warning-500)',
              }}
            >
              {isOnline ? <Wifi className="h-3.5 w-3.5" aria-hidden="true" /> : <WifiOff className="h-3.5 w-3.5" aria-hidden="true" />}
              <span>{isOnline ? t.topbar.online : t.topbar.offline}</span>
              {isOnline && <span className="hidden font-semibold opacity-80 2xl:inline">· All data synced</span>}
            </span>

            <div
              data-testid="web-lang-toggle"
              role="group"
              aria-label="Language switch"
              className="inline-flex rounded-full border p-0.5"
              style={{ borderColor: 'var(--border)', backgroundColor: 'var(--bg)' }}
            >
              {(['en', 'ta'] as const).map((loc) => (
                <button
                  key={loc}
                  type="button"
                  onClick={() => setLocale(loc)}
                  aria-pressed={locale === loc}
                  className={`rounded-full px-3 py-1 text-xs font-bold transition-colors ${
                    locale === loc ? 'bg-[#0F6E55] text-white' : 'text-[#5C6862]'
                  }`}
                >
                  {loc === 'en' ? 'English' : 'தமிழ்'}
                </button>
              ))}
            </div>

            <button
              type="button"
              onClick={() => setAiOpen(true)}
              aria-label="Notifications and AI proposals"
              className="relative inline-flex h-10 w-10 items-center justify-center rounded-full hover:bg-black/5"
            >
              <Bell className="h-5 w-5" aria-hidden="true" />
              {pendingProposals > 0 && (
                <span
                  className="absolute top-1 right-1 inline-flex h-4 min-w-4 items-center justify-center rounded-full px-1 text-[10px] font-bold text-white"
                  style={{ backgroundColor: 'var(--coral-500)' }}
                >
                  {pendingProposals}
                </span>
              )}
            </button>

            <div className="relative">
              <button
                type="button"
                onClick={() => setProfileOpen((v) => !v)}
                aria-expanded={profileOpen}
                aria-haspopup="menu"
                className="flex items-center gap-2.5 rounded-full py-1 pr-2 pl-1 hover:bg-black/5"
              >
                <span
                  className="inline-flex h-9 w-9 items-center justify-center rounded-full text-xs font-bold text-white"
                  style={{ backgroundColor: 'var(--primary-500)' }}
                  aria-hidden="true"
                >
                  {initialsOf(displayName)}
                </span>
                <span className="hidden text-left leading-tight lg:block">
                  <span className="block text-sm font-bold" style={{ color: 'var(--text-primary)' }}>
                    {displayName}
                  </span>
                  <span className="block text-[11px]" style={{ color: 'var(--text-secondary)' }}>
                    {t.topbar.roleLabel}
                  </span>
                </span>
                <ChevronDown className="h-4 w-4 opacity-55" aria-hidden="true" />
              </button>
              {profileOpen && (
                <div role="menu" className="k-card absolute right-0 z-30 mt-2 w-52 p-1.5">
                  <button
                    type="button"
                    role="menuitem"
                    onClick={() => {
                      setProfileOpen(false);
                      navigate('/settings');
                    }}
                    className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-sm font-semibold hover:bg-[#EEF7F2]"
                    style={{ color: 'var(--text-primary)' }}
                  >
                    <Settings className="h-4 w-4" aria-hidden="true" />
                    {t.nav.settings}
                  </button>
                  {isLocalMode && (
                    <button
                      type="button"
                      role="menuitem"
                      onClick={() => {
                        setProfileOpen(false);
                        resetLocalData();
                      }}
                      className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-sm font-semibold hover:bg-[#EEF7F2]"
                      style={{ color: 'var(--primary-600)' }}
                    >
                      <RotateCcw className="h-4 w-4" aria-hidden="true" />
                      Reset Local Data
                    </button>
                  )}
                  <button
                    type="button"
                    role="menuitem"
                    onClick={handleSignOut}
                    className="flex w-full items-center gap-2 rounded-xl px-3 py-2 text-sm font-semibold hover:bg-[#fde7ec]"
                    style={{ color: 'var(--danger-500)' }}
                  >
                    <LogOut className="h-4 w-4" aria-hidden="true" />
                    {t.topbar.signOut}
                  </button>
                </div>
              )}
            </div>
          </div>
        </header>

        <main className="flex-1 overflow-y-auto px-5 pt-7 pb-28 lg:px-10 lg:pt-9">
          <div className="mx-auto w-full max-w-[1480px]">
            <Outlet
              context={
                {
                  openAi: () => {
                    setStartLiveVoice(false);
                    setAiOpen(true);
                  },
                  openLiveVoice: () => {
                    setStartLiveVoice(true);
                    setAiOpen(true);
                  },
                  summary,
                } satisfies ShellOutletContext
              }
            />
          </div>
        </main>
      </div>

      <button
        type="button"
        data-testid="w09-fab-toggle"
        onClick={() => {
          setStartLiveVoice(false);
          setAiOpen(true);
        }}
        className="k-btn k-btn-primary k-fab fixed right-6 bottom-6 z-30 h-12 px-5"
      >
        <Sparkles className="h-4 w-4" aria-hidden="true" />
        <span>{locale === 'ta' ? 'AI உதவியாளர்' : 'AI Assistant'}</span>
      </button>

      {aiOpen && (
        <div
          className="fixed inset-0 z-40 flex justify-end bg-black/40"
          onClick={() => {
            setAiOpen(false);
            setStartLiveVoice(false);
          }}
        >
          <div
            className="h-full w-full max-w-[440px] bg-white shadow-2xl"
            onClick={(e) => e.stopPropagation()}
            role="dialog"
            aria-label="AI Coordinator"
          >
            <AiCoordinatorRail
              summary={summary}
              autoStartVoice={startLiveVoice}
              onClose={() => {
                setAiOpen(false);
                setStartLiveVoice(false);
              }}
            />
          </div>
        </div>
      )}

      <SearchModal open={searchOpen} onClose={() => setSearchOpen(false)} summary={summary} />
    </div>
  );
}
