import { useState } from 'react';

/** Editorial illustration of three SHG women collaborating — sidebar & login footer. Decorative only. */
export function CollectiveIllustration({ className }: { className?: string }) {
  const [failed, setFailed] = useState(false);

  if (!failed) {
    return (
      <img
        src="/images/sidebar-women-collective.png"
        alt=""
        aria-hidden="true"
        onError={() => setFailed(true)}
        className={className}
      />
    );
  }

  return (
    <svg
      viewBox="0 0 240 150"
      className={className}
      role="presentation"
      aria-hidden="true"
      focusable="false"
    >
      <ellipse cx="120" cy="146" rx="112" ry="8" fill="#0a251b" opacity="0.45" />
      <g>
        <path d="M18 146c2-34 12-56 30-60l14 2c12 8 16 30 14 58z" fill="#ee5f57" />
        <path d="M30 100c10 4 22 6 34 2l-2 10c-12 4-26 2-34-4z" fill="#f9c74f" />
        <circle cx="46" cy="66" r="16" fill="#b9714a" />
        <path d="M30 62c2-16 28-20 32-2-6-4-20-6-32 2z" fill="#1d1410" />
        <circle cx="40" cy="52" r="3.5" fill="#fff6de" />
      </g>
      <g>
        <path d="M80 146c0-40 10-64 40-66 28 2 38 26 38 66z" fill="#6c4bb8" />
        <path d="M96 104c14 6 34 8 52-2l2 12c-18 8-40 6-54-2z" fill="#f4a261" />
        <circle cx="122" cy="52" r="19" fill="#a2623c" />
        <path d="M102 50c0-22 38-26 42 0-10-8-30-10-42 0z" fill="#150f0c" />
        <circle cx="136" cy="40" r="4" fill="#fff6de" />
        <circle cx="122" cy="40" r="2" fill="#ee5f57" />
      </g>
      <g>
        <path d="M168 146c-2-36 8-58 28-62l12 2c14 8 18 32 16 60z" fill="#2e8a63" />
        <path d="M178 104c10 4 24 4 34 0l2 10c-12 4-26 4-38-2z" fill="#f9c74f" />
        <circle cx="198" cy="68" r="16" fill="#c28156" />
        <path d="M182 64c2-16 28-20 32-2-6-4-20-6-32 2z" fill="#1d1410" />
        <rect x="150" y="110" width="40" height="30" rx="7" fill="#e9b872" />
        <path d="M156 110c0-16 28-16 28 0" fill="none" stroke="#c98d3f" strokeWidth="4" />
        <path d="M156 120h28M156 130h28" stroke="#c98d3f" strokeWidth="2" />
      </g>
    </svg>
  );
}
