import { ArrowDownRight, ArrowUpRight, ChevronRight } from 'lucide-react';
import type { ReactNode } from 'react';

export type TileTone = 'mint' | 'sage' | 'aqua' | 'peach' | 'cream' | 'blush' | 'lilac';

const TONE_BG: Record<TileTone, string> = {
  mint: 'var(--tile-mint)',
  sage: 'var(--tile-sage)',
  aqua: 'var(--tile-aqua)',
  peach: 'var(--tile-peach)',
  cream: 'var(--tile-cream)',
  blush: 'var(--tile-blush)',
  lilac: 'var(--tile-lilac)',
};

export interface KpiTileProps {
  label: string;
  value: string;
  icon: ReactNode;
  tone?: TileTone;
  subline?: string;
  /** Change vs previous period, e.g. "+18.2%". Prefix decides pill color/arrow. */
  delta?: string;
  onClick?: () => void;
  valueColor?: string;
  'data-testid'?: string;
}

export function KpiTile({
  label,
  value,
  icon,
  tone = 'mint',
  subline,
  delta,
  onClick,
  valueColor,
  'data-testid': testId,
}: KpiTileProps) {
  const down = delta?.trim().startsWith('-') ?? false;
  const content = (
    <>
      <span className="k-tile-icon">{icon}</span>
      <span className="min-w-0 flex-1">
        <span className="flex items-center justify-between gap-2">
          <span className="k-tile-label line-clamp-2 leading-snug" title={label}>{label}</span>
          {onClick && <ChevronRight className="h-4 w-4 shrink-0 opacity-50" aria-hidden="true" />}
        </span>
        <span className="mt-1 flex flex-wrap items-center gap-x-2.5 gap-y-1">
          <span className="k-tile-value" style={valueColor ? { color: valueColor } : undefined}>
            {value}
          </span>
          {delta && (
            <span className={down ? 'k-badge-trend-down' : 'k-badge-trend-up'}>
              {down ? (
                <ArrowDownRight className="h-3 w-3" aria-hidden="true" />
              ) : (
                <ArrowUpRight className="h-3 w-3" aria-hidden="true" />
              )}
              {delta}
            </span>
          )}
        </span>
        {subline && <span className="k-tile-sub block truncate">{subline}</span>}
      </span>
    </>
  );

  const style = { backgroundColor: TONE_BG[tone] };

  if (onClick) {
    return (
      <button type="button" data-testid={testId} onClick={onClick} className="k-tile" style={style}>
        {content}
      </button>
    );
  }

  return (
    <div data-testid={testId} className="k-tile" style={style}>
      {content}
    </div>
  );
}
