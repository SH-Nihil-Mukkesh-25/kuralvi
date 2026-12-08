import { PackageOpen } from 'lucide-react';
import { useState } from 'react';

export type ProductThumbSize = 'sm' | 'md' | 'lg' | 'xl';

const SIZE_CLASSES: Record<ProductThumbSize, string> = {
  sm: 'h-9 w-9 rounded-xl',
  md: 'h-10 w-10 rounded-xl',
  lg: 'h-14 w-14 rounded-2xl',
  xl: 'h-[68px] w-[68px] rounded-2xl',
};

const ICON_CLASSES: Record<ProductThumbSize, string> = {
  sm: 'h-4 w-4',
  md: 'h-5 w-5',
  lg: 'h-6 w-6',
  xl: 'h-7 w-7',
};

function resolveProductImageSrc(productName: string): string {
  const n = productName.toLowerCase();
  if (n.includes('kurti') || n.includes('dress') || n.includes('apparel')) {
    return '/images/products/cotton-kurti.svg';
  }
  if (n.includes('pouch') || n.includes('zipper') || n.includes('clutch')) {
    return '/images/products/handmade-pouch.svg';
  }
  if (n.includes('saree') || n.includes('sari') || n.includes('silk') || n.includes('handloom')) {
    return '/images/products/cotton-saree.svg';
  }
  if (n.includes('embroider') || n.includes('tote') || n.includes('canvas') || n.includes('cotton bag')) {
    return '/images/products/embroidered-tote.svg';
  }
  return '/images/products/jute-bag.svg';
}

export function ProductThumbnail({
  productName,
  size = 'md',
  className = '',
}: {
  productName: string;
  size?: ProductThumbSize;
  className?: string;
}) {
  const [failed, setFailed] = useState(false);
  const sizeClass = SIZE_CLASSES[size];

  if (failed) {
    return (
      <span
        className={`inline-flex shrink-0 items-center justify-center border border-[#EAE3D5] bg-[#FAF7F0] text-[#EC5D4C] ${sizeClass} ${className}`}
        aria-hidden="true"
      >
        <PackageOpen className={ICON_CLASSES[size]} />
      </span>
    );
  }

  return (
    <span
      className={`inline-flex shrink-0 overflow-hidden border border-[#EAE3D5] bg-[#FAF7F0] ${sizeClass} ${className}`}
    >
      <img
        src={resolveProductImageSrc(productName)}
        alt=""
        aria-hidden="true"
        onError={() => setFailed(true)}
        className="h-full w-full object-cover"
      />
    </span>
  );
}
