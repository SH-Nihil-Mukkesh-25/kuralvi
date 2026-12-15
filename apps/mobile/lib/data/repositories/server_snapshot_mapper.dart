import 'package:kuralvi_api/kuralvi_api.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/data/seed/mullai_demo_seed.dart';
import 'package:kuralvi_mobile/features/leader/order_detail/progress_math.dart'
    show formatRupees;
import 'package:kuralvi_ui/kuralvi_ui.dart';

const int _paisePerRupee = 100;
const int _avatarColorCount = 8;

/// Member id the server logs when one payment run covers everyone.
const String _allPendingMembers = 'all_pending';

/// The app shows whole rupees; half a rupee rounds up.
int rupeesFromPaise(int paise) =>
    (paise + _paisePerRupee ~/ 2) ~/ _paisePerRupee;

int buyerPriceRupees(AppOrderDto order) =>
    rupeesFromPaise(order.orderValuePaise ~/ order.quantity);

/// Builds the app state from the server rows.
///
/// Server rows win. The phone keeps only what the server does not hold: direct
/// messages, read marks, UPI ids and avatar colours.
KuralviDemoSnapshot mapServerSnapshot(
  AppSnapshotDto server, {
  required KuralviDemoSnapshot local,
  required String languageCode,
}) {
  final members = _members(server, local.members);
  return KuralviDemoSnapshot(
    shg: Shg(
      id: server.group.id,
      name: server.group.name,
      village: server.group.village,
      district: server.group.district,
      state: server.group.state,
      leaderId: server.group.leaderId,
    ),
    members: members,
    orders: server.orders.map(_order).toList(growable: false),
    progressReports: [
      for (final p in server.progress)
        ProgressReport(
          id: p.id,
          orderId: p.orderId,
          memberId: p.memberId,
          units: p.units,
          transcript: p.transcript,
          reportedAt: _time(p.reportedAtMs),
        ),
    ],
    payments: [
      for (final p in server.payments)
        Payment(
          id: p.id,
          orderId: p.orderId,
          memberId: p.memberId,
          amount: rupeesFromPaise(p.amountPaise),
          status: p.isPaid ? PaymentStatus.paid : PaymentStatus.due,
          paidAt: p.paidAtMs == null ? null : _time(p.paidAtMs!),
          method: p.method,
        ),
    ],
    messages: _messages(server, local.messages, languageCode),
    activity: _activity(server, members),
  );
}

DateTime _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

/// Work is due by the end of the deadline day on the phone's own clock.
DateTime _deadline(String isoDate) {
  final day = DateTime.parse(isoDate);
  return DateTime(day.year, day.month, day.day, 23, 59, 59);
}

List<Member> _members(AppSnapshotDto server, List<Member> local) {
  final known = {for (final m in local) m.id: m};
  return [
    for (final (index, m) in server.members.indexed)
      Member(
        id: m.id,
        name: m.displayName,
        initials: MemberAvatar.initialsFor(m.displayName),
        role: m.role == 'leader' ? MemberRole.leader : MemberRole.member,
        skills: m.skills,
        phone: _displayPhone(m.phoneE164),
        upiId: known[m.id]?.upiId ?? '',
        avatarColorIndex:
            known[m.id]?.avatarColorIndex ?? index % _avatarColorCount,
      ),
  ];
}

String _displayPhone(String e164) {
  final match = RegExp(r'^\+91(\d{5})(\d{5})$').firstMatch(e164);
  return match == null ? e164 : '+91 ${match.group(1)} ${match.group(2)}';
}

Order _order(AppOrderDto o) {
  final price = buyerPriceRupees(o);
  final total = rupeesFromPaise(o.orderValuePaise);
  return Order(
    id: o.id,
    product: o.productName,
    productTa: o.productNameTa,
    quantity: o.quantity,
    unit: o.unit,
    ratePerUnit: rupeesFromPaise(o.ratePaisePerUnit),
    buyerName: o.buyerName,
    buyerPricePerUnit: price,
    buyerTotal: total == price * o.quantity ? null : total,
    createdAt: _time(o.createdAtMs),
    deadline: _deadline(o.deadline),
    completedAt: o.completedAtMs == null ? null : _time(o.completedAtMs!),
    status: KuralviOrderStatus.values.byName(o.status),
    transcript: o.transcript,
    notes: o.notes,
    createdVia: o.intakeChannel == 'voice'
        ? OrderSource.voice
        : OrderSource.manual,
    allocations: [
      for (final a in o.allocations)
        Allocation(
          memberId: a.memberId,
          assigned: a.assignedUnits,
          completed: a.completedUnits,
        ),
    ],
  );
}

List<Message> _messages(
  AppSnapshotDto server,
  List<Message> local,
  String languageCode,
) {
  final readIds = {
    for (final m in local)
      if (m.isRead) m.id,
  };
  return [
    for (final a in server.announcements)
      Message(
        id: a.id,
        senderName: server.group.name,
        body: _announcementBody(a, languageCode),
        sentAt: _time(a.createdAtMs),
        isRead: readIds.contains(a.id),
        kind: MessageKind.announcement,
      ),
    for (final m in local)
      if (m.kind == MessageKind.direct) m,
  ];
}

String _announcementBody(AppAnnouncementDto a, String languageCode) {
  final (preferred, other) = languageCode == 'ta'
      ? (a.textTa, a.textEn)
      : (a.textEn, a.textTa);
  return preferred.trim().isEmpty ? other : preferred;
}

List<ActivityItem> _activity(AppSnapshotDto server, List<Member> members) {
  final orders = {for (final o in server.orders) o.id: o};
  final names = {for (final m in members) m.id: m.name};
  return [
    for (final a in server.activity)
      if (_activityText(
            a,
            order: orders[a.orderId],
            memberName: names[a.memberId],
            groupName: server.group.name,
          )
          case final text?)
        ActivityItem(
          id: a.id,
          title: text.title,
          subtitle: text.subtitle,
          occurredAt: _time(a.atMs),
          kind: text.kind,
          orderId: a.orderId,
          memberId: a.memberId,
        ),
  ];
}

/// Null for bookkeeping entries that mean nothing to the group.
({String title, String subtitle, ActivityKind kind})? _activityText(
  AppActivityDto a, {
  required AppOrderDto? order,
  required String? memberName,
  required String groupName,
}) {
  final orderId = a.orderId ?? '';
  final product = order?.productName ?? '';
  final name = a.memberId == _allPendingMembers
      ? 'all members'
      : memberName ?? 'Member';
  switch (a.action) {
    case 'create_order':
      return (
        title: '$orderId created',
        subtitle: order == null
            ? ''
            : '$product · ${order.quantity} ${order.unit}',
        kind: ActivityKind.orderCreated,
      );
    case 'cancel_order':
      return (
        title: '$orderId cancelled',
        subtitle: product,
        kind: ActivityKind.orderCreated,
      );
    case 'update_order':
      return (
        title: '$orderId updated',
        subtitle: product,
        kind: ActivityKind.orderCreated,
      );
    case 'update_allocation':
      return (
        title: 'Allocation saved for $orderId',
        subtitle: product,
        kind: ActivityKind.allocation,
      );
    case 'record_progress':
      return (
        title: '$name reported ${a.units ?? 0} ${order?.unit ?? 'pcs'}',
        subtitle: '$orderId · $product',
        kind: ActivityKind.progress,
      );
    case 'pay_member_simulated_upi':
      return (
        title:
            'Payment ${formatRupees(rupeesFromPaise(a.amountPaise ?? 0))} '
            'to $name',
        subtitle: '$orderId · UPI',
        kind: ActivityKind.payment,
      );
    case 'release_simulated_payout':
      return (
        title: 'Payments released for $orderId',
        subtitle: product,
        kind: ActivityKind.payment,
      );
    case 'add_member':
      return (
        title: '$name joined $groupName',
        subtitle: '',
        kind: ActivityKind.allocation,
      );
    case 'publish_announcement':
      return (
        title: 'Announcement sent',
        subtitle: groupName,
        kind: ActivityKind.alert,
      );
    default:
      return null;
  }
}
