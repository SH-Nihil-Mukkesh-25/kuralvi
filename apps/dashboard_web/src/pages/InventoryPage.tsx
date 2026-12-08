import { useQuery, useQueryClient } from '@tanstack/react-query';
import {
  AlertTriangle,
  Boxes,
  CheckCircle2,
  Download,
  Minus,
  Package,
  Plus,
  Search,
  Wallet,
} from 'lucide-react';
import { useMemo, useState, type FormEvent } from 'react';
import type { InventoryItemDto } from '../api/types';
import { KpiTile } from '../components/KpiTile';
import { Modal } from '../components/Modal';
import { PageHeader } from '../components/PageHeader';
import { StatusChip } from '../components/StatusChip';
import { useApp } from '../context/AppContext';
import { formatPaiseInr } from '../domain/money';
import { getTranslations } from '../i18n/translations';

export function InventoryPage() {
  const { api, locale, session } = useApp();
  const t = getTranslations(locale);
  const queryClient = useQueryClient();
  const isTa = locale === 'ta';

  const [search, setSearch] = useState('');
  const [categoryFilter, setCategoryFilter] = useState('all');

  // Add material modal
  const [addOpen, setAddOpen] = useState(false);
  const [name, setName] = useState('');
  const [nameTa, setNameTa] = useState('');
  const [category, setCategory] = useState('Fabric');
  const [qty, setQty] = useState('100');
  const [unit, setUnit] = useState('meters');
  const [reorder, setReorder] = useState('40');
  const [unitCostInr, setUnitCostInr] = useState('90');
  const [supplier, setSupplier] = useState('');
  const [addBusy, setAddBusy] = useState(false);

  // Stock adjust modal
  const [adjustTarget, setAdjustTarget] = useState<{ item: InventoryItemDto; mode: 'restock' | 'use' } | null>(null);
  const [adjustAmt, setAdjustAmt] = useState('25');
  const [adjustBusy, setAdjustBusy] = useState(false);

  const { data: items = [], isLoading } = useQuery({
    queryKey: ['dashboard-inventory'],
    queryFn: () => api.getInventory(),
    enabled: Boolean(session),
  });

  const categories = useMemo(
    () => [...new Set(items.map((i) => i.category))],
    [items],
  );

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return items.filter((it) => {
      if (categoryFilter !== 'all' && it.category !== categoryFilter) return false;
      if (!q) return true;
      return (
        it.name.toLowerCase().includes(q) ||
        it.name_ta.toLowerCase().includes(q) ||
        it.supplier.toLowerCase().includes(q)
      );
    });
  }, [items, search, categoryFilter]);

  const kpi = useMemo(() => {
    const totalSkus = items.length;
    const lowStock = items.filter((i) => i.quantity <= i.reorder_level).length;
    const totalValue = items.reduce((s, i) => s + i.quantity * i.unit_cost_paise, 0);
    return { totalSkus, lowStock, totalValue, categoriesCount: categories.length };
  }, [items, categories.length]);

  async function handleCreateItem(e: FormEvent) {
    e.preventDefault();
    if (!name.trim() || addBusy) return;
    setAddBusy(true);
    try {
      await api.createInventoryItem({
        name: name.trim(),
        name_ta: nameTa.trim() || name.trim(),
        category,
        quantity: Math.max(0, Number.parseInt(qty, 10) || 0),
        unit: unit.trim() || 'units',
        reorder_level: Math.max(0, Number.parseInt(reorder, 10) || 0),
        unit_cost_paise: Math.max(0, Math.round((Number.parseFloat(unitCostInr) || 0) * 100)),
        supplier: supplier.trim() || 'Local Supplier',
      });
      setAddOpen(false);
      setName('');
      setNameTa('');
      setSupplier('');
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-inventory'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-audit'] }),
      ]);
    } finally {
      setAddBusy(false);
    }
  }

  async function handleAdjustSubmit(e: FormEvent) {
    e.preventDefault();
    if (!adjustTarget || adjustBusy) return;
    const amount = Math.max(1, Number.parseInt(adjustAmt, 10) || 0);
    const delta = adjustTarget.mode === 'restock' ? amount : -amount;
    setAdjustBusy(true);
    try {
      await api.adjustInventoryItem(adjustTarget.item.id, delta);
      setAdjustTarget(null);
      await Promise.all([
        queryClient.invalidateQueries({ queryKey: ['dashboard-inventory'] }),
        queryClient.invalidateQueries({ queryKey: ['dashboard-audit'] }),
      ]);
    } finally {
      setAdjustBusy(false);
    }
  }

  function exportInventoryCsv() {
    const csv = [
      'name,category,quantity,unit,reorder_level,unit_cost_inr,supplier',
      ...items.map((i) =>
        `${i.name},${i.category},${i.quantity},${i.unit},${i.reorder_level},${Math.trunc(i.unit_cost_paise / 100)},${i.supplier}`,
      ),
    ].join('\n');
    const blob = new Blob([csv], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'kuralvi_inventory.csv';
    a.click();
    URL.revokeObjectURL(url);
  }

  return (
    <div className="k-page">
      <PageHeader
        icon={<Package className="h-6 w-6" aria-hidden="true" />}
        title={t.nav.inventory}
        subtitle="Track raw fabric, yarn, trims, packaging stock, and low-stock reorder alerts."
        actions={
          <>
            <button type="button" onClick={exportInventoryCsv} className="k-btn k-btn-ghost">
              <Download className="h-4 w-4" aria-hidden="true" />
              Export CSV
            </button>
            <button
              type="button"
              data-testid="inv-add-btn"
              onClick={() => setAddOpen(true)}
              className="k-btn k-btn-primary"
            >
              <Plus className="h-4 w-4" aria-hidden="true" />
              Add material
            </button>
          </>
        }
      />

      <div className="grid grid-cols-1 gap-6 sm:grid-cols-2 xl:grid-cols-4">
        <KpiTile tone="mint" label="Total Materials" value={String(kpi.totalSkus)} icon={<Package className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile
          tone={kpi.lowStock > 0 ? 'blush' : 'sage'}
          label="Low Stock Alerts"
          value={String(kpi.lowStock)}
          valueColor={kpi.lowStock > 0 ? 'var(--danger-500)' : undefined}
          icon={<AlertTriangle className="h-6 w-6" aria-hidden="true" />}
        />
        <KpiTile tone="cream" label="Stock Valuation" value={formatPaiseInr(kpi.totalValue)} icon={<Wallet className="h-6 w-6" aria-hidden="true" />} />
        <KpiTile tone="aqua" label="Categories" value={String(kpi.categoriesCount)} icon={<Boxes className="h-6 w-6" aria-hidden="true" />} />
      </div>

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
              placeholder="Search material or supplier…"
              className="k-input w-full pl-9"
            />
          </div>
          <select
            aria-label="Filter materials by category"
            value={categoryFilter}
            onChange={(e) => setCategoryFilter(e.target.value)}
            className="k-input"
          >
            <option value="all">All categories</option>
            {categories.map((c) => (
              <option key={c} value={c}>
                {c}
              </option>
            ))}
          </select>
        </div>

        {isLoading ? (
          <div className="p-6">
            <div className="k-skeleton h-40" />
          </div>
        ) : (
          <div className="k-table-wrap">
            <table className="k-table">
              <thead>
                <tr>
                  <th>Material</th>
                  <th className="hidden xl:table-cell">Category</th>
                  <th>Stock</th>
                  <th className="hidden xl:table-cell">Reorder At</th>
                  <th>Unit Cost</th>
                  <th className="hidden xl:table-cell">Supplier</th>
                  <th>Status</th>
                  <th>Actions</th>
                </tr>
              </thead>
              <tbody>
                {filtered.map((item) => {
                  const low = item.quantity <= item.reorder_level;
                  return (
                    <tr key={item.id}>
                      <td className="k-td-fluid">
                        <div className="truncate font-semibold">{isTa ? item.name_ta : item.name}</div>
                        <div className="truncate text-xs" style={{ color: 'var(--text-secondary)' }}>
                          {isTa ? item.name : item.name_ta}
                        </div>
                      </td>
                      <td className="hidden xl:table-cell">{item.category}</td>
                      <td className="whitespace-nowrap">
                        <div className="font-display font-bold">
                          {item.quantity} {item.unit}
                        </div>
                        <div className="text-xs xl:hidden" style={{ color: 'var(--text-secondary)' }}>
                          Reorder at {item.reorder_level}
                        </div>
                      </td>
                      <td className="hidden whitespace-nowrap xl:table-cell">
                        {item.reorder_level} {item.unit}
                      </td>
                      <td>{formatPaiseInr(item.unit_cost_paise)}</td>
                      <td className="hidden text-xs xl:table-cell" style={{ color: 'var(--text-secondary)' }}>
                        {item.supplier}
                      </td>
                      <td>
                        <StatusChip
                          kind={low ? 'waiting' : 'onTrack'}
                          label={low ? 'Low Stock' : 'In Stock'}
                        />
                      </td>
                      <td>
                        <div className="flex items-center gap-1.5">
                          <button
                            type="button"
                            onClick={() => {
                              setAdjustAmt('25');
                              setAdjustTarget({ item, mode: 'restock' });
                            }}
                            className="k-btn k-btn-primary k-btn-sm"
                          >
                            <Plus className="h-3 w-3" aria-hidden="true" />
                            Restock
                          </button>
                          <button
                            type="button"
                            onClick={() => {
                              setAdjustAmt('10');
                              setAdjustTarget({ item, mode: 'use' });
                            }}
                            className="k-btn k-btn-ghost k-btn-sm"
                          >
                            <Minus className="h-3 w-3" aria-hidden="true" />
                            Use
                          </button>
                        </div>
                      </td>
                    </tr>
                  );
                })}
                {filtered.length === 0 && (
                  <tr>
                    <td colSpan={8} className="py-10 text-center" style={{ color: 'var(--text-secondary)' }}>
                      <CheckCircle2 className="mx-auto mb-2 h-6 w-6 opacity-40" aria-hidden="true" />
                      No matching inventory items.
                    </td>
                  </tr>
                )}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <Modal
        open={addOpen}
        onClose={() => setAddOpen(false)}
        title="Add Raw Material"
        subtitle="Add a new material SKU to Mullai SHG inventory."
        maxWidthClass="max-w-md"
        footer={
          <>
            <button type="button" onClick={() => setAddOpen(false)} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button type="submit" form="inv-add-form" disabled={addBusy} className="k-btn k-btn-primary">
              {addBusy ? 'Saving...' : 'Save Material'}
            </button>
          </>
        }
      >
        <form id="inv-add-form" onSubmit={handleCreateItem} className="space-y-3">
          <div>
            <label htmlFor="inv-name" className="mb-1 block text-xs font-semibold">
              Material Name (English) *
            </label>
            <input
              id="inv-name"
              data-testid="inv-name-input"
              required
              value={name}
              onChange={(e) => setName(e.target.value)}
              placeholder="e.g. Organic Cotton Thread"
              className="k-input w-full"
            />
          </div>
          <div>
            <label htmlFor="inv-name-ta" className="mb-1 block text-xs font-semibold">
              Material Name (Tamil)
            </label>
            <input
              id="inv-name-ta"
              value={nameTa}
              onChange={(e) => setNameTa(e.target.value)}
              placeholder="e.g. பருத்தி நூல்"
              className="k-input w-full"
            />
          </div>
          <div className="grid grid-cols-2 gap-3">
            <div>
              <label htmlFor="inv-cat" className="mb-1 block text-xs font-semibold">
                Category
              </label>
              <select id="inv-cat" value={category} onChange={(e) => setCategory(e.target.value)} className="k-input w-full">
                <option value="Fabric">Fabric</option>
                <option value="Trims">Trims</option>
                <option value="Hardware">Hardware</option>
                <option value="Finishing">Finishing</option>
                <option value="Packaging">Packaging</option>
              </select>
            </div>
            <div>
              <label htmlFor="inv-unit" className="mb-1 block text-xs font-semibold">
                Unit
              </label>
              <input id="inv-unit" value={unit} onChange={(e) => setUnit(e.target.value)} className="k-input w-full" />
            </div>
          </div>
          <div className="grid grid-cols-3 gap-3">
            <div>
              <label htmlFor="inv-qty" className="mb-1 block text-xs font-semibold">
                Quantity
              </label>
              <input id="inv-qty" type="number" min={0} value={qty} onChange={(e) => setQty(e.target.value)} className="k-input w-full" />
            </div>
            <div>
              <label htmlFor="inv-reorder" className="mb-1 block text-xs font-semibold">
                Reorder At
              </label>
              <input id="inv-reorder" type="number" min={0} value={reorder} onChange={(e) => setReorder(e.target.value)} className="k-input w-full" />
            </div>
            <div>
              <label htmlFor="inv-cost" className="mb-1 block text-xs font-semibold">
                Cost (₹/u)
              </label>
              <input id="inv-cost" type="number" min={0} value={unitCostInr} onChange={(e) => setUnitCostInr(e.target.value)} className="k-input w-full" />
            </div>
          </div>
          <div>
            <label htmlFor="inv-supplier" className="mb-1 block text-xs font-semibold">
              Supplier
            </label>
            <input
              id="inv-supplier"
              value={supplier}
              onChange={(e) => setSupplier(e.target.value)}
              placeholder="e.g. Coimbatore Looms"
              className="k-input w-full"
            />
          </div>
        </form>
      </Modal>

      <Modal
        open={Boolean(adjustTarget)}
        onClose={() => setAdjustTarget(null)}
        title={adjustTarget?.mode === 'restock' ? 'Restock Material' : 'Record Material Usage'}
        subtitle={adjustTarget ? `${adjustTarget.item.name} (current: ${adjustTarget.item.quantity} ${adjustTarget.item.unit})` : undefined}
        maxWidthClass="max-w-sm"
        footer={
          <>
            <button type="button" onClick={() => setAdjustTarget(null)} className="k-btn k-btn-ghost">
              Cancel
            </button>
            <button type="submit" form="inv-adjust-form" disabled={adjustBusy} className="k-btn k-btn-primary">
              {adjustBusy ? 'Updating...' : 'Update Stock'}
            </button>
          </>
        }
      >
        <form id="inv-adjust-form" onSubmit={handleAdjustSubmit}>
          <label htmlFor="inv-adjust-amt" className="mb-1 block text-xs font-semibold">
            {adjustTarget?.mode === 'restock' ? 'Quantity Added' : 'Quantity Used'} ({adjustTarget?.item.unit ?? 'units'})
          </label>
          <input
            id="inv-adjust-amt"
            type="number"
            min={1}
            required
            value={adjustAmt}
            onChange={(e) => setAdjustAmt(e.target.value)}
            className="k-input w-full"
          />
        </form>
      </Modal>
    </div>
  );
}
