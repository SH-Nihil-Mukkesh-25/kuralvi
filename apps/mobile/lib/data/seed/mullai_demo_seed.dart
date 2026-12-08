import 'package:flutter/foundation.dart';
import 'package:kuralvi_mobile/data/models/models.dart';

@immutable
final class KuralviDemoSnapshot {
  const KuralviDemoSnapshot({
    required this.shg,
    required this.members,
    required this.orders,
    required this.progressReports,
    required this.payments,
    required this.messages,
    required this.activity,
  });

  factory KuralviDemoSnapshot.fromJson(Map<String, Object?> json) =>
      KuralviDemoSnapshot(
        shg: Shg.fromJson(json['shg']! as Map<String, Object?>),
        members: ((json['members'] as List<Object?>?) ?? const <Object?>[])
            .whereType<Map<String, Object?>>()
            .map(Member.fromJson)
            .toList(growable: false),
        orders: ((json['orders'] as List<Object?>?) ?? const <Object?>[])
            .whereType<Map<String, Object?>>()
            .map(Order.fromJson)
            .toList(growable: false),
        progressReports:
            ((json['progressReports'] as List<Object?>?) ?? const <Object?>[])
                .whereType<Map<String, Object?>>()
                .map(ProgressReport.fromJson)
                .toList(growable: false),
        payments: ((json['payments'] as List<Object?>?) ?? const <Object?>[])
            .whereType<Map<String, Object?>>()
            .map(Payment.fromJson)
            .toList(growable: false),
        messages: ((json['messages'] as List<Object?>?) ?? const <Object?>[])
            .whereType<Map<String, Object?>>()
            .map(Message.fromJson)
            .toList(growable: false),
        activity: ((json['activity'] as List<Object?>?) ?? const <Object?>[])
            .whereType<Map<String, Object?>>()
            .map(ActivityItem.fromJson)
            .toList(growable: false),
      );

  final Shg shg;
  final List<Member> members;
  final List<Order> orders;
  final List<ProgressReport> progressReports;
  final List<Payment> payments;
  final List<Message> messages;
  final List<ActivityItem> activity;

  Map<String, Object?> toJson() => <String, Object?>{
    'shg': shg.toJson(),
    'members': [for (final m in members) m.toJson()],
    'orders': [for (final o in orders) o.toJson()],
    'progressReports': [for (final p in progressReports) p.toJson()],
    'payments': [for (final p in payments) p.toJson()],
    'messages': [for (final m in messages) m.toJson()],
    'activity': [for (final a in activity) a.toJson()],
  };
}

abstract final class MullaiDemoSeed {
  static const String shgId = 'grp_mullai';
  static const String leaderId = 'mem_kavitha';

  static KuralviDemoSnapshot build(DateTime now) {
    const shg = Shg(
      id: shgId,
      name: 'Mullai SHG',
      village: 'Perur',
      district: 'Coimbatore',
      state: 'Tamil Nadu',
      leaderId: leaderId,
    );

    const members = <Member>[
      Member(
        id: 'mem_kavitha',
        name: 'Kavitha R',
        initials: 'KR',
        role: MemberRole.leader,
        skills: ['stitching'],
        phone: '+91 98422 10001',
        upiId: 'kavitha.r@okaxis',
        avatarColorIndex: 0,
      ),
      Member(
        id: 'mem_meena',
        name: 'Meena K',
        initials: 'MK',
        role: MemberRole.member,
        skills: ['stitching'],
        phone: '+91 98422 10002',
        upiId: 'meena.k@okaxis',
        avatarColorIndex: 1,
      ),
      Member(
        id: 'mem_lakshmi',
        name: 'Lakshmi S',
        initials: 'LS',
        role: MemberRole.member,
        // Trained Digital Sakhi: can record work for others with consent.
        skills: ['stitching', 'digital_sakhi'],
        phone: '+91 98422 10003',
        upiId: 'lakshmi.s@okaxis',
        avatarColorIndex: 2,
      ),
      Member(
        id: 'mem_revathi',
        name: 'Revathi V',
        initials: 'RV',
        role: MemberRole.member,
        skills: ['cutting'],
        phone: '+91 98422 10004',
        upiId: 'revathi.v@okaxis',
        avatarColorIndex: 3,
      ),
      Member(
        id: 'mem_kalyani',
        name: 'Kalyani A',
        initials: 'KA',
        role: MemberRole.member,
        skills: ['stitching'],
        phone: '+91 98422 10005',
        upiId: 'kalyani.a@okaxis',
        avatarColorIndex: 4,
      ),
      Member(
        id: 'mem_selvi',
        name: 'Selvi P',
        initials: 'SP',
        role: MemberRole.member,
        skills: ['packing'],
        phone: '+91 98422 10006',
        upiId: 'selvi.p@okaxis',
        avatarColorIndex: 5,
      ),
      Member(
        id: 'mem_jaya',
        name: 'Jaya M',
        initials: 'JM',
        role: MemberRole.member,
        skills: ['weaving'],
        phone: '+91 98422 10007',
        upiId: 'jaya.m@okaxis',
        avatarColorIndex: 6,
      ),
      Member(
        id: 'mem_priya',
        name: 'Priya D',
        initials: 'PD',
        role: MemberRole.member,
        skills: ['weaving'],
        phone: '+91 98422 10008',
        upiId: 'priya.d@okaxis',
        avatarColorIndex: 7,
      ),
      Member(
        id: 'mem_anitha',
        name: 'Anitha K',
        initials: 'AK',
        role: MemberRole.member,
        skills: ['weaving'],
        phone: '+91 98422 10009',
        upiId: 'anitha.k@okaxis',
        avatarColorIndex: 0,
      ),
      Member(
        id: 'mem_malar',
        name: 'Malar S',
        initials: 'MS',
        role: MemberRole.member,
        skills: ['cutting'],
        phone: '+91 98422 10010',
        upiId: 'malar.s@okaxis',
        avatarColorIndex: 1,
      ),
      Member(
        id: 'mem_sumathi',
        name: 'Sumathi P',
        initials: 'SP',
        role: MemberRole.member,
        skills: ['packing'],
        phone: '+91 98422 10011',
        upiId: 'sumathi.p@okaxis',
        avatarColorIndex: 2,
      ),
      Member(
        id: 'mem_vasanthi',
        name: 'Vasanthi R',
        initials: 'VR',
        role: MemberRole.member,
        skills: ['stitching'],
        phone: '+91 98422 10012',
        upiId: 'vasanthi.r@okaxis',
        avatarColorIndex: 3,
      ),
      Member(
        id: 'mem_devi',
        name: 'Devi N',
        initials: 'DN',
        role: MemberRole.member,
        skills: ['weaving'],
        phone: '+91 98422 10013',
        upiId: 'devi.n@okaxis',
        avatarColorIndex: 4,
      ),
      Member(
        id: 'mem_pushpa',
        name: 'Pushpa G',
        initials: 'PG',
        role: MemberRole.member,
        skills: ['packing'],
        phone: '+91 98422 10014',
        upiId: 'pushpa.g@okaxis',
        avatarColorIndex: 5,
      ),
      Member(
        id: 'mem_chitra',
        name: 'Chitra L',
        initials: 'CL',
        role: MemberRole.member,
        skills: ['cutting'],
        phone: '+91 98422 10015',
        upiId: 'chitra.l@okaxis',
        avatarColorIndex: 6,
      ),
    ];

    final orders = <Order>[
      Order(
        id: 'ORD-0108',
        product: 'Jute Bags (Handicraft)',
        productTa: 'சணல் பை',
        quantity: 500,
        unit: 'bags',
        ratePerUnit: 70,
        buyerName: 'Green Earth Exports',
        buyerPricePerUnit: 150,
        createdAt: now.subtract(const Duration(days: 10)),
        deadline: now.add(const Duration(days: 10)),
        status: KuralviOrderStatus.active,
        transcript: '500 jute bags for Green Earth, 20 days, 70 rupees a bag',
        createdVia: OrderSource.voice,
        allocations: const [
          Allocation(memberId: 'mem_meena', assigned: 120, completed: 60),
          Allocation(memberId: 'mem_lakshmi', assigned: 100, completed: 40),
          Allocation(memberId: 'mem_revathi', assigned: 100, completed: 35),
          Allocation(memberId: 'mem_kalyani', assigned: 100, completed: 50),
          Allocation(memberId: 'mem_selvi', assigned: 80, completed: 20),
        ],
      ),
      Order(
        id: 'ORD-0109',
        product: 'Palm-leaf Baskets',
        productTa: 'பனையோலை கூடை',
        quantity: 200,
        unit: 'pcs',
        ratePerUnit: 60,
        buyerName: 'Tirupur Craft Store',
        buyerPricePerUnit: 110,
        createdAt: now.subtract(const Duration(days: 3)),
        deadline: now.add(const Duration(days: 22)),
        status: KuralviOrderStatus.active,
        allocations: const [
          Allocation(memberId: 'mem_jaya', assigned: 80, completed: 10),
          Allocation(memberId: 'mem_priya', assigned: 60, completed: 8),
          Allocation(memberId: 'mem_anitha', assigned: 60, completed: 6),
        ],
      ),
      Order(
        id: 'ORD-0107',
        product: 'Cotton Masks',
        productTa: 'பருத்தி முகக்கவசம்',
        quantity: 300,
        unit: 'pcs',
        ratePerUnit: 30,
        buyerName: 'Coimbatore Medicals',
        buyerPricePerUnit: 120,
        createdAt: now.subtract(const Duration(days: 20)),
        deadline: now.subtract(const Duration(days: 6)),
        completedAt: now.subtract(const Duration(days: 6)),
        status: KuralviOrderStatus.completed,
        allocations: const [
          Allocation(memberId: 'mem_meena', assigned: 100, completed: 100),
          Allocation(memberId: 'mem_malar', assigned: 100, completed: 100),
          Allocation(memberId: 'mem_sumathi', assigned: 100, completed: 100),
        ],
      ),
      Order(
        id: 'ORD-0105',
        product: 'Cotton Tote Bags',
        productTa: 'பருத்தி பை',
        quantity: 165,
        unit: 'bags',
        ratePerUnit: 70,
        buyerName: 'Heritage Textiles',
        buyerPricePerUnit: 140,
        createdAt: now.subtract(const Duration(days: 55)),
        deadline: now.subtract(const Duration(days: 40)),
        completedAt: now.subtract(const Duration(days: 40)),
        status: KuralviOrderStatus.completed,
        allocations: const [
          Allocation(memberId: 'mem_meena', assigned: 165, completed: 165),
        ],
      ),
    ];

    final progressReports = <ProgressReport>[
      ProgressReport(
        id: 'rep_0108_kalyani_1',
        orderId: 'ORD-0108',
        memberId: 'mem_kalyani',
        units: 10,
        transcript: '10 சணல் பை முடித்துவிட்டேன்',
        reportedAt: now.subtract(const Duration(hours: 5)),
      ),
      ProgressReport(
        id: 'rep_0108_meena_1',
        orderId: 'ORD-0108',
        memberId: 'mem_meena',
        units: 60,
        transcript: '60 bags stitched for jute order',
        reportedAt: now.subtract(const Duration(days: 2)),
      ),
    ];

    final payments = <Payment>[
      Payment(
        id: 'pay_0108_meena',
        orderId: 'ORD-0108',
        memberId: 'mem_meena',
        amount: 4200,
        status: PaymentStatus.paid,
        paidAt: now.subtract(const Duration(days: 2)),
      ),
      Payment(
        id: 'pay_0108_selvi',
        orderId: 'ORD-0108',
        memberId: 'mem_selvi',
        amount: 1400,
        status: PaymentStatus.paid,
        paidAt: now.subtract(const Duration(days: 3)),
      ),
      const Payment(
        id: 'pay_0108_lakshmi',
        orderId: 'ORD-0108',
        memberId: 'mem_lakshmi',
        amount: 2800,
        status: PaymentStatus.due,
      ),
      const Payment(
        id: 'pay_0108_revathi',
        orderId: 'ORD-0108',
        memberId: 'mem_revathi',
        amount: 2450,
        status: PaymentStatus.due,
      ),
      const Payment(
        id: 'pay_0108_kalyani',
        orderId: 'ORD-0108',
        memberId: 'mem_kalyani',
        amount: 3500,
        status: PaymentStatus.due,
      ),
      const Payment(
        id: 'pay_0109_jaya',
        orderId: 'ORD-0109',
        memberId: 'mem_jaya',
        amount: 600,
        status: PaymentStatus.due,
      ),
      const Payment(
        id: 'pay_0109_priya',
        orderId: 'ORD-0109',
        memberId: 'mem_priya',
        amount: 480,
        status: PaymentStatus.due,
      ),
      const Payment(
        id: 'pay_0109_anitha',
        orderId: 'ORD-0109',
        memberId: 'mem_anitha',
        amount: 360,
        status: PaymentStatus.due,
      ),
      Payment(
        id: 'pay_0107_meena',
        orderId: 'ORD-0107',
        memberId: 'mem_meena',
        amount: 3000,
        status: PaymentStatus.paid,
        paidAt: now.subtract(const Duration(days: 6)),
      ),
      Payment(
        id: 'pay_0107_malar',
        orderId: 'ORD-0107',
        memberId: 'mem_malar',
        amount: 3000,
        status: PaymentStatus.paid,
        paidAt: now.subtract(const Duration(days: 6)),
      ),
      Payment(
        id: 'pay_0107_sumathi',
        orderId: 'ORD-0107',
        memberId: 'mem_sumathi',
        amount: 3000,
        status: PaymentStatus.paid,
        paidAt: now.subtract(const Duration(days: 6)),
      ),
      Payment(
        id: 'pay_0105_meena',
        orderId: 'ORD-0105',
        memberId: 'mem_meena',
        amount: 11550,
        status: PaymentStatus.paid,
        paidAt: now.subtract(const Duration(days: 40)),
      ),
    ];

    final messages = <Message>[
      Message(
        id: 'msg_meena_paid',
        senderName: 'Kavitha R',
        recipientMemberId: 'mem_meena',
        body: '₹4,200 sent to your UPI.',
        sentAt: now.subtract(const Duration(days: 2)),
        isRead: false,
        kind: MessageKind.direct,
      ),
      Message(
        id: 'msg_meena_order',
        senderName: 'Kavitha R',
        recipientMemberId: 'mem_meena',
        body: 'New order: Jute bags. Your share is 120 bags.',
        sentAt: now.subtract(const Duration(days: 10)),
        isRead: false,
        kind: MessageKind.direct,
      ),
      Message(
        id: 'msg_shg_meeting',
        senderName: 'Mullai SHG',
        body: 'Group meeting Friday 4 pm at the community hall.',
        sentAt: now.subtract(const Duration(days: 1)),
        isRead: true,
        kind: MessageKind.announcement,
      ),
    ];

    final activity = <ActivityItem>[
      ActivityItem(
        id: 'act_kalyani_10',
        title: 'Kalyani reported 10 bags',
        subtitle: 'ORD-0108 · Jute Bags (Handicraft)',
        occurredAt: now.subtract(const Duration(hours: 5)),
        kind: ActivityKind.progress,
        orderId: 'ORD-0108',
        memberId: 'mem_kalyani',
      ),
      ActivityItem(
        id: 'act_pay_meena',
        title: 'Payment ₹4,200 to Meena',
        subtitle: 'ORD-0108 · UPI',
        occurredAt: now.subtract(const Duration(days: 2)),
        kind: ActivityKind.payment,
        orderId: 'ORD-0108',
        memberId: 'mem_meena',
      ),
      ActivityItem(
        id: 'act_ord_0109',
        title: 'ORD-0109 created by voice',
        subtitle: 'Palm-leaf Baskets · 200 pcs',
        occurredAt: now.subtract(const Duration(days: 3)),
        kind: ActivityKind.orderCreated,
        orderId: 'ORD-0109',
        memberId: leaderId,
      ),
    ];

    return KuralviDemoSnapshot(
      shg: shg,
      members: members,
      orders: orders,
      progressReports: progressReports,
      payments: payments,
      messages: messages,
      activity: activity,
    );
  }
}
