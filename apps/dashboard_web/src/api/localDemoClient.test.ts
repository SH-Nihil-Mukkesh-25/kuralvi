import { beforeEach, describe, expect, it } from 'vitest';
import { LocalDemoApiClient, resetLocalDemoState } from './localDemoClient';

describe('offline demo data', () => {
  beforeEach(() => {
    window.localStorage.clear();
    resetLocalDemoState();
  });

  it('shows the same figures as the phone app', async () => {
    const api = new LocalDemoApiClient();
    const { group, kpis } = await api.getSummary();
    expect(group.village).toBe('Perur');
    expect(kpis.pending_payments_paise).toBe(1_019_000);
    expect(kpis.revenue_month_paise).toBe(3_600_000);
    expect(kpis.active_orders_count).toBe(2);
    expect(await api.getMembers()).toHaveLength(15);
    expect((await api.getOrders()).map((o) => o.id).sort()).toEqual([
      'ORD-0105',
      'ORD-0107',
      'ORD-0108',
      'ORD-0109',
    ]);
  });

  it('adds new work to what is owed and pays only the difference', async () => {
    const api = new LocalDemoApiClient();
    const rate = (await api.getOrderDetail('ORD-0108')).order.rate_paise_per_unit;
    await api.recordProgress('ORD-0108', { member_id: 'mem_meena', units: 10 });
    const owed = (await api.getSummary()).kpis.pending_payments_paise;
    expect(owed).toBe(1_019_000 + 10 * rate);

    const ledger = (await api.getLedgers()).items.find((l) => l.order_id === 'ORD-0108')!;
    const batch = await api.payMemberUpi({
      ledgerId: ledger.ledger_id,
      memberId: 'mem_meena',
      upiApp: 'GPay',
    });
    const meena = batch.txns.filter((t) => t.member_id === 'mem_meena');
    expect(meena).toHaveLength(2);
    expect(meena[1].amount_paise).toBe(10 * rate);
    expect((await api.getSummary()).kpis.pending_payments_paise).toBe(1_019_000);
  });

  it('completes an order when the last unit is done and numbers orders from the highest', async () => {
    const api = new LocalDemoApiClient();
    const created = await api.createOrder({
      product_name: 'Cloth Bag',
      buyer_name: 'Town Store',
      quantity: 5,
      rate_paise_per_unit: 4000,
      order_value_paise: 40_000,
      deadline: '2099-01-01',
    });
    expect(created.id).toBe('ORD-0110');
    const detail = await api.recordProgress(created.id, { member_id: 'mem_meena', units: 5 });
    expect(detail.order.status).toBe('completed');
    expect((await api.getSummary()).kpis.revenue_month_paise).toBe(3_640_000);
  });
});
