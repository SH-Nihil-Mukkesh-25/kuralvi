import type { ReactNode } from 'react';

export interface PageHeaderProps {
  icon?: ReactNode;
  iconBg?: string;
  iconColor?: string;
  title: string;
  titleTrailing?: ReactNode;
  subtitle?: string;
  badge?: ReactNode;
  actions?: ReactNode;
}

export function PageHeader({
  icon,
  iconBg = 'var(--tile-mint)',
  iconColor = 'var(--primary-600)',
  title,
  titleTrailing,
  subtitle,
  badge,
  actions,
}: PageHeaderProps) {
  return (
    <div className="flex flex-wrap items-center justify-between gap-x-6 gap-y-4 pt-1">
      <div className="flex min-w-0 items-center gap-4">
        {icon && (
          <span
            className="hidden h-14 w-14 shrink-0 items-center justify-center rounded-[18px] sm:inline-flex"
            style={{ backgroundColor: iconBg, color: iconColor }}
            aria-hidden="true"
          >
            {icon}
          </span>
        )}
        <div className="min-w-0">
          <div className="flex flex-wrap items-center gap-2.5">
            <h1 className="k-h1">{title}</h1>
            {titleTrailing}
            {badge}
          </div>
          {subtitle && <p className="k-sub mt-1">{subtitle}</p>}
        </div>
      </div>
      {actions && <div className="flex flex-wrap items-center gap-2.5">{actions}</div>}
    </div>
  );
}
