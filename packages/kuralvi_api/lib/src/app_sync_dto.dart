/// DTOs for the snapshot the phone shares with the website (`docs/05` §4.6).
/// Money is integer paise and times are epoch milliseconds.
library;

List<T> _list<T>(
  Map<String, dynamic> json,
  String key,
  T Function(Map<String, dynamic>) parse,
) => (json[key] as List<dynamic>? ?? const <dynamic>[])
    .cast<Map<String, dynamic>>()
    .map(parse)
    .toList(growable: false);

int _int(Map<String, dynamic> json, String key) => (json[key] as num).toInt();

int? _intOrNull(Map<String, dynamic> json, String key) =>
    (json[key] as num?)?.toInt();

final class AppGroupDto {
  const AppGroupDto({
    required this.id,
    required this.name,
    required this.village,
    required this.district,
    required this.state,
    required this.leaderId,
  });

  factory AppGroupDto.fromJson(Map<String, dynamic> json) => AppGroupDto(
    id: json['id'] as String,
    name: json['name'] as String,
    village: json['village'] as String,
    district: json['district'] as String,
    state: json['state'] as String,
    leaderId: json['leader_id'] as String,
  );

  final String id;
  final String name;
  final String village;
  final String district;
  final String state;
  final String leaderId;
}

final class AppMemberDto {
  const AppMemberDto({
    required this.id,
    required this.displayName,
    required this.displayNameTa,
    required this.role,
    required this.skills,
    required this.phoneE164,
    required this.active,
    required this.cloudAiConsented,
  });

  factory AppMemberDto.fromJson(Map<String, dynamic> json) => AppMemberDto(
    id: json['id'] as String,
    displayName: json['display_name'] as String,
    displayNameTa: json['display_name_ta'] as String,
    role: json['role'] as String,
    skills: (json['skills'] as List<dynamic>).cast<String>(),
    phoneE164: json['phone_e164'] as String,
    active: json['active'] as bool,
    cloudAiConsented: json['cloud_ai_consented'] as bool,
  );

  final String id;
  final String displayName;
  final String displayNameTa;
  final String role;
  final List<String> skills;
  final String phoneE164;
  final bool active;
  final bool cloudAiConsented;
}

final class AppAllocationDto {
  const AppAllocationDto({
    required this.memberId,
    required this.assignedUnits,
    required this.completedUnits,
  });

  factory AppAllocationDto.fromJson(Map<String, dynamic> json) =>
      AppAllocationDto(
        memberId: json['member_id'] as String,
        assignedUnits: _int(json, 'assigned_units'),
        completedUnits: _int(json, 'completed_units'),
      );

  final String memberId;
  final int assignedUnits;
  final int completedUnits;
}

final class AppOrderDto {
  const AppOrderDto({
    required this.id,
    required this.productName,
    required this.productNameTa,
    required this.quantity,
    required this.unit,
    required this.ratePaisePerUnit,
    required this.orderValuePaise,
    required this.buyerName,
    required this.createdAtMs,
    required this.deadline,
    required this.completedAtMs,
    required this.status,
    required this.intakeChannel,
    required this.transcript,
    required this.notes,
    required this.allocations,
  });

  factory AppOrderDto.fromJson(Map<String, dynamic> json) => AppOrderDto(
    id: json['id'] as String,
    productName: json['product_name'] as String,
    productNameTa: json['product_name_ta'] as String,
    quantity: _int(json, 'quantity'),
    unit: json['unit'] as String,
    ratePaisePerUnit: _int(json, 'rate_paise_per_unit'),
    orderValuePaise: _int(json, 'order_value_paise'),
    buyerName: json['buyer_name'] as String,
    createdAtMs: _int(json, 'created_at'),
    deadline: json['deadline'] as String,
    completedAtMs: _intOrNull(json, 'completed_at'),
    status: json['status'] as String,
    intakeChannel: json['intake_channel'] as String,
    transcript: json['transcript'] as String?,
    notes: json['notes'] as String?,
    allocations: _list(json, 'allocations', AppAllocationDto.fromJson),
  );

  final String id;
  final String productName;
  final String productNameTa;
  final int quantity;
  final String unit;
  final int ratePaisePerUnit;
  final int orderValuePaise;
  final String buyerName;
  final int createdAtMs;

  /// Calendar date, `YYYY-MM-DD`.
  final String deadline;
  final int? completedAtMs;

  /// `draft`, `active` or `completed`.
  final String status;
  final String intakeChannel;
  final String? transcript;
  final String? notes;
  final List<AppAllocationDto> allocations;
}

final class AppPaymentDto {
  const AppPaymentDto({
    required this.id,
    required this.orderId,
    required this.memberId,
    required this.amountPaise,
    required this.isPaid,
    required this.paidAtMs,
    required this.method,
  });

  factory AppPaymentDto.fromJson(Map<String, dynamic> json) => AppPaymentDto(
    id: json['id'] as String,
    orderId: json['order_id'] as String,
    memberId: json['member_id'] as String,
    amountPaise: _int(json, 'amount_paise'),
    isPaid: json['status'] == 'paid',
    paidAtMs: _intOrNull(json, 'paid_at'),
    method: json['method'] as String,
  );

  final String id;
  final String orderId;
  final String memberId;
  final int amountPaise;
  final bool isPaid;
  final int? paidAtMs;
  final String method;
}

final class AppProgressDto {
  const AppProgressDto({
    required this.id,
    required this.orderId,
    required this.memberId,
    required this.units,
    required this.transcript,
    required this.reportedAtMs,
  });

  factory AppProgressDto.fromJson(Map<String, dynamic> json) => AppProgressDto(
    id: json['id'] as String,
    orderId: json['order_id'] as String,
    memberId: json['member_id'] as String,
    units: _int(json, 'units'),
    transcript: json['transcript'] as String,
    reportedAtMs: _int(json, 'reported_at'),
  );

  final String id;
  final String orderId;
  final String memberId;
  final int units;
  final String transcript;
  final int reportedAtMs;
}

final class AppAnnouncementDto {
  const AppAnnouncementDto({
    required this.id,
    required this.textTa,
    required this.textEn,
    required this.createdAtMs,
  });

  factory AppAnnouncementDto.fromJson(Map<String, dynamic> json) =>
      AppAnnouncementDto(
        id: json['id'] as String,
        textTa: json['text_ta'] as String,
        textEn: json['text_en'] as String,
        createdAtMs: _int(json, 'created_at'),
      );

  final String id;
  final String textTa;
  final String textEn;
  final int createdAtMs;
}

final class AppActivityDto {
  const AppActivityDto({
    required this.id,
    required this.atMs,
    required this.action,
    required this.orderId,
    required this.memberId,
    required this.units,
    required this.amountPaise,
  });

  factory AppActivityDto.fromJson(Map<String, dynamic> json) => AppActivityDto(
    id: json['id'] as String,
    atMs: _int(json, 'at'),
    action: json['action'] as String,
    orderId: json['order_id'] as String?,
    memberId: json['member_id'] as String?,
    units: _intOrNull(json, 'units'),
    amountPaise: _intOrNull(json, 'amount_paise'),
  );

  final String id;
  final int atMs;
  final String action;
  final String? orderId;
  final String? memberId;
  final int? units;
  final int? amountPaise;
}

final class AppSnapshotDto {
  const AppSnapshotDto({
    required this.serverTimeMs,
    required this.group,
    required this.members,
    required this.orders,
    required this.payments,
    required this.progress,
    required this.announcements,
    required this.activity,
  });

  factory AppSnapshotDto.fromJson(Map<String, dynamic> json) => AppSnapshotDto(
    serverTimeMs: _int(json, 'server_time_ms'),
    group: AppGroupDto.fromJson(json['group'] as Map<String, dynamic>),
    members: _list(json, 'members', AppMemberDto.fromJson),
    orders: _list(json, 'orders', AppOrderDto.fromJson),
    payments: _list(json, 'payments', AppPaymentDto.fromJson),
    progress: _list(json, 'progress', AppProgressDto.fromJson),
    announcements: _list(json, 'announcements', AppAnnouncementDto.fromJson),
    activity: _list(json, 'activity', AppActivityDto.fromJson),
  );

  final int serverTimeMs;
  final AppGroupDto group;
  final List<AppMemberDto> members;
  final List<AppOrderDto> orders;
  final List<AppPaymentDto> payments;
  final List<AppProgressDto> progress;
  final List<AppAnnouncementDto> announcements;
  final List<AppActivityDto> activity;
}

/// One change made on the phone. [opId] makes a retry safe.
final class AppOpDto {
  const AppOpDto({
    required this.opId,
    required this.type,
    required this.fields,
  });

  final String opId;
  final String type;
  final Map<String, Object?> fields;

  String? get orderId => fields['order_id'] as String?;

  AppOpDto withOrderId(String orderId) => AppOpDto(
    opId: opId,
    type: type,
    fields: <String, Object?>{...fields, 'order_id': orderId},
  );

  Map<String, Object?> toJson() => <String, Object?>{
    ...fields,
    'type': type,
    'op_id': opId,
  };
}

final class AppOpResultDto {
  const AppOpResultDto({
    required this.opId,
    required this.status,
    required this.errorCode,
    required this.orderId,
  });

  factory AppOpResultDto.fromJson(Map<String, dynamic> json) => AppOpResultDto(
    opId: json['op_id'] as String,
    status: json['status'] as String,
    errorCode: json['error_code'] as String?,
    orderId: json['order_id'] as String?,
  );

  final String opId;
  final String status;
  final String? errorCode;

  /// Final id of a created order; differs when the server renumbered it.
  final String? orderId;

  bool get isRejected => status == 'rejected';
}

final class AppOpsResultDto {
  const AppOpsResultDto({required this.results, required this.snapshot});

  factory AppOpsResultDto.fromJson(Map<String, dynamic> json) =>
      AppOpsResultDto(
        results: _list(json, 'results', AppOpResultDto.fromJson),
        snapshot: AppSnapshotDto.fromJson(
          json['snapshot'] as Map<String, dynamic>,
        ),
      );

  final List<AppOpResultDto> results;
  final AppSnapshotDto snapshot;
}
