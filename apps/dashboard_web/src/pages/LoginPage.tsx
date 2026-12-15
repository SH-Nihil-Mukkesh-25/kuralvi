import { CheckCircle2, Eye, EyeOff, Lock, ShieldCheck, User } from 'lucide-react';
import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router-dom';
import { ApiError } from '../api/types';
import { CollectiveIllustration } from '../components/Illustration';
import { useApp } from '../context/AppContext';
import { getTranslations } from '../i18n/translations';

const DEFAULT_LEADER_USERNAME = 'kavitha@mullai.shg';
const DEFAULT_LEADER_PASSWORD = 'kuralvi@123';
const NON_LEADER_IDS = new Set(['selvi', 'selvi@mullai.shg', '+919000001014', 'operator', 'member']);
const LEADER_USERNAMES = new Set([DEFAULT_LEADER_USERNAME, 'kavitha', '+919000001000']);
const LEADER_PASSWORDS = new Set([DEFAULT_LEADER_PASSWORD, '123456']);

export function LoginPage() {
  const { api, setSession, enterLocalMode, locale, setLocale } = useApp();
  const t = getTranslations(locale);
  const navigate = useNavigate();

  const [username, setUsername] = useState(DEFAULT_LEADER_USERNAME);
  const [password, setPassword] = useState(DEFAULT_LEADER_PASSWORD);
  const [showPassword, setShowPassword] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (busy) return;
    setError(null);

    const normalizedUser = username.trim().toLowerCase();
    const rawPassword = password.trim();

    if (NON_LEADER_IDS.has(normalizedUser)) {
      setError('This web dashboard is for the Group Leader only.');
      return;
    }

    if (!LEADER_USERNAMES.has(normalizedUser) || !LEADER_PASSWORDS.has(rawPassword)) {
      setError('Invalid username or password.');
      return;
    }

    setBusy(true);
    try {
      const res = await api.verifyOtp({
        phoneE164: '+919000001000',
        otp: '123456',
        deviceId: 'web_dashboard_browser',
      });
      if (res.role === 'leader') {
        setSession({
          accessToken: res.access_token,
          profileId: res.profile_id,
          groupId: res.group_id,
          role: res.role,
          displayName: 'Kavitha',
        });
        navigate('/', { replace: true });
        return;
      }
      if (res.role === 'onboarding') {
        enterLocalMode();
        navigate('/', { replace: true });
        return;
      }
      setError('This web dashboard is for the Group Leader only.');
    } catch (err) {
      if (err instanceof ApiError && err.code === 'NETWORK_ERROR') {
        enterLocalMode();
        navigate('/', { replace: true });
        return;
      }
      setError(err instanceof ApiError ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  }

  return (
    <div
      className="flex min-h-screen items-center justify-center p-4 sm:p-6"
      style={{ background: 'linear-gradient(155deg, #EEF7F2 0%, #F6F7F4 60%, #FDEDE4 100%)' }}
    >
      <div className="kuralvi-card grid w-full max-w-[880px] overflow-hidden md:grid-cols-[360px_minmax(0,1fr)]">
        {/* Left Deep Forest Brand Panel */}
        <div
          className="hidden flex-col justify-between text-white md:flex"
          style={{ background: 'linear-gradient(180deg, var(--sidebar-top), var(--sidebar-bottom))' }}
        >
          <div className="p-7 pb-3">
            <div className="flex items-center gap-3">
              <span
                className="inline-flex h-10 w-10 items-center justify-center rounded-2xl text-lg font-bold text-white shadow-sm"
                style={{ backgroundColor: 'var(--coral-500)' }}
                aria-hidden="true"
              >
                கு
              </span>
              <div>
                <div className="font-display text-lg leading-tight font-bold">{t.brandTitle}</div>
                <div className="text-[11px] text-white/75">{t.brandSubtitle}</div>
              </div>
            </div>

            <h2 className="font-display mt-6 text-2xl leading-snug font-bold text-white">
              {locale === 'ta'
                ? 'உங்கள் மகளிர் சுயஉதவிக் குழுவை தெளிவுடன் வழிநடத்துங்கள்.'
                : 'Lead your SHG collective with clarity.'}
            </h2>

            <ul className="mt-4 space-y-2.5 text-xs text-white/85">
              <li className="flex items-center gap-2">
                <CheckCircle2 className="h-4 w-4 shrink-0 text-[#9CE0BE]" aria-hidden="true" />
                <span>{locale === 'ta' ? 'ஆர்டர் & பணி ஒதுக்கீடு' : 'Orders & Member Work Allocation'}</span>
              </li>
              <li className="flex items-center gap-2">
                <CheckCircle2 className="h-4 w-4 shrink-0 text-[#9CE0BE]" aria-hidden="true" />
                <span>{locale === 'ta' ? 'சரிபார்க்கப்பட்ட கட்டணப் பேரேடு' : 'Verified Payout & UPI Ledger'}</span>
              </li>
              <li className="flex items-center gap-2">
                <CheckCircle2 className="h-4 w-4 shrink-0 text-[#9CE0BE]" aria-hidden="true" />
                <span>{locale === 'ta' ? 'தமிழ் & ஆங்கிலம் இருமொழி ஆதரவு' : 'Bilingual Tamil & English Workspace'}</span>
              </li>
            </ul>
          </div>

          <div className="mt-2 overflow-hidden" style={{ backgroundColor: 'var(--sidebar-bottom)' }}>
            <CollectiveIllustration className="block w-full object-cover" />
          </div>
        </div>

        {/* Right Sign-In Form */}
        <div className="p-6 sm:p-10">
          <div className="flex items-start justify-between gap-3">
            <div className="flex items-center gap-3">
              <img
                src="/images/shg-group-avatar.png"
                alt="Mullai SHG"
                className="h-11 w-11 shrink-0 rounded-full object-cover ring-2 ring-[#E8E4DC]"
              />
              <div>
                <h1 className="font-display text-2xl font-bold" style={{ color: 'var(--text-primary)' }}>
                  {t.w01.title}
                </h1>
                <p className="text-xs" style={{ color: 'var(--text-secondary)' }}>
                  {t.w01.subtitle}
                </p>
              </div>
            </div>

            <div
              role="group"
              aria-label="Language switch"
              className="inline-flex shrink-0 rounded-full border p-0.5"
              style={{ borderColor: 'var(--border)', backgroundColor: 'var(--bg)' }}
            >
              {(['en', 'ta'] as const).map((loc) => (
                <button
                  key={loc}
                  type="button"
                  onClick={() => setLocale(loc)}
                  aria-pressed={locale === loc}
                  className={`rounded-full px-2.5 py-1 text-[11px] font-bold transition-colors ${
                    locale === loc ? 'bg-[#0F6E55] text-white' : 'text-[#5C6862]'
                  }`}
                >
                  {loc === 'en' ? 'EN' : 'தமிழ்'}
                </button>
              ))}
            </div>
          </div>

          <div
            className="mt-5 flex items-center gap-2 rounded-xl px-3.5 py-2.5 text-xs font-bold"
            style={{ backgroundColor: 'var(--tile-mint)', color: 'var(--primary-700)' }}
          >
            <ShieldCheck className="h-4 w-4 shrink-0" aria-hidden="true" />
            <span>{t.w01.leaderOnlyBadge} · Mullai SHG</span>
          </div>

          <form onSubmit={handleSubmit} className="mt-6 space-y-4">
            <div>
              <label
                htmlFor="w01-username"
                className="mb-1.5 block text-xs font-semibold"
                style={{ color: 'var(--text-secondary)' }}
              >
                {t.w01.usernameLabel}
              </label>
              <div className="relative">
                <User
                  className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2"
                  style={{ color: 'var(--text-secondary)' }}
                  aria-hidden="true"
                />
                <input
                  id="w01-username"
                  data-testid="w01-username-field"
                  type="text"
                  autoComplete="username"
                  value={username}
                  onChange={(e) => setUsername(e.target.value)}
                  placeholder={t.w01.usernamePlaceholder}
                  className="k-input h-11 w-full pl-10 placeholder:text-[#98A49E] placeholder:opacity-80"
                />
              </div>
            </div>

            <div>
              <label
                htmlFor="w01-password"
                className="mb-1.5 block text-xs font-semibold"
                style={{ color: 'var(--text-secondary)' }}
              >
                {t.w01.passwordLabel}
              </label>
              <div className="relative">
                <Lock
                  className="pointer-events-none absolute top-1/2 left-3.5 h-4 w-4 -translate-y-1/2"
                  style={{ color: 'var(--text-secondary)' }}
                  aria-hidden="true"
                />
                <input
                  id="w01-password"
                  data-testid="w01-password-field"
                  type={showPassword ? 'text' : 'password'}
                  autoComplete="current-password"
                  value={password}
                  onChange={(e) => setPassword(e.target.value)}
                  placeholder={t.w01.passwordPlaceholder}
                  className="k-input h-11 w-full pr-10 pl-10 placeholder:text-[#98A49E] placeholder:opacity-80"
                />
                <button
                  type="button"
                  onClick={() => setShowPassword((prev) => !prev)}
                  aria-label={showPassword ? 'Hide password' : 'Show password'}
                  className="absolute top-1/2 right-2.5 -translate-y-1/2 rounded-lg p-1.5 hover:bg-black/5"
                  style={{ color: 'var(--text-secondary)' }}
                >
                  {showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                </button>
              </div>
            </div>

            {error && (
              <p className="text-xs font-semibold" style={{ color: 'var(--danger-500)' }}>
                {error}
              </p>
            )}

            <button
              type="submit"
              data-testid="w01-verify-btn"
              disabled={busy}
              className="k-btn k-btn-primary mt-2 h-11 w-full"
            >
              {busy ? t.w01.signingIn : t.w01.signIn}
            </button>
          </form>
        </div>
      </div>
    </div>
  );
}
