import 'package:flutter/foundation.dart';
import 'package:kuralvi_mobile/data/models/allocation.dart';

enum KuralviOrderStatus { draft, active, completed }

/// How an order was created.
enum OrderSource { voice, manual }

@immutable
final class Order {
  const Order({
    required this.id,
    required this.product,
    required this.productTa,
    required this.quantity,
    required this.unit,
    required this.ratePerUnit,
    required this.buyerName,
    required this.buyerPricePerUnit,
    required this.createdAt,
    required this.deadline,
    required this.status,
    required this.allocations,
    this.completedAt,
    this.transcript,
    this.notes,
    this.createdVia,
    this.buyerTotal,
  });

  factory Order.fromJson(Map<String, Object?> json) => Order(
    id: json['id']! as String,
    product: json['product']! as String,
    productTa: json['productTa']! as String,
    quantity: (json['quantity']! as num).toInt(),
    unit: json['unit']! as String,
    ratePerUnit: (json['ratePerUnit']! as num).toInt(),
    buyerName: json['buyerName']! as String,
    buyerPricePerUnit: (json['buyerPricePerUnit']! as num).toInt(),
    buyerTotal: (json['buyerTotal'] as num?)?.toInt(),
    createdAt: DateTime.parse(json['createdAt']! as String),
    deadline: DateTime.parse(json['deadline']! as String),
    completedAt: json['completedAt'] == null
        ? null
        : DateTime.parse(json['completedAt']! as String),
    transcript: json['transcript'] as String?,
    notes: json['notes'] as String?,
    createdVia: json['createdVia'] == null
        ? null
        : OrderSource.values.byName(json['createdVia']! as String),
    status: KuralviOrderStatus.values.byName(json['status']! as String),
    allocations: ((json['allocations'] as List<Object?>?) ?? const <Object?>[])
        .whereType<Map<String, Object?>>()
        .map(Allocation.fromJson)
        .toList(growable: false),
  );

  final String id;
  final String product;
  final String productTa;
  final int quantity;
  final String unit;
  final int ratePerUnit;
  final String buyerName;
  final int buyerPricePerUnit;

  /// Agreed order value in rupees, when it is known and does not divide
  /// evenly into [buyerPricePerUnit].
  final int? buyerTotal;
  final DateTime createdAt;
  final DateTime deadline;
  final DateTime? completedAt;
  final KuralviOrderStatus status;
  final List<Allocation> allocations;

  /// Original voice or typed request, when the order came from one.
  final String? transcript;
  final String? notes;
  final OrderSource? createdVia;

  int get totalAssigned =>
      allocations.fold<int>(0, (sum, line) => sum + line.assigned);

  int get totalCompleted =>
      allocations.fold<int>(0, (sum, line) => sum + line.completed);

  int get completionPercent => quantity > 0
      ? ((totalCompleted * 100) / quantity).round().clamp(0, 100)
      : 0;

  int get totalMemberPayout => quantity * ratePerUnit;

  int get buyerRevenue => buyerTotal ?? quantity * buyerPricePerUnit;

  Order copyWith({
    String? id,
    String? product,
    String? productTa,
    int? quantity,
    String? unit,
    int? ratePerUnit,
    String? buyerName,
    int? buyerPricePerUnit,
    DateTime? createdAt,
    DateTime? deadline,
    DateTime? completedAt,
    bool clearCompletedAt = false,
    KuralviOrderStatus? status,
    List<Allocation>? allocations,
    String? transcript,
    String? notes,
    OrderSource? createdVia,
    int? buyerTotal,
  }) {
    // A new price or quantity makes the old agreed total stale.
    final repriced =
        (buyerPricePerUnit != null &&
            buyerPricePerUnit != this.buyerPricePerUnit) ||
        (quantity != null && quantity != this.quantity);
    return Order(
      id: id ?? this.id,
      product: product ?? this.product,
      productTa: productTa ?? this.productTa,
      quantity: quantity ?? this.quantity,
      unit: unit ?? this.unit,
      ratePerUnit: ratePerUnit ?? this.ratePerUnit,
      buyerName: buyerName ?? this.buyerName,
      buyerPricePerUnit: buyerPricePerUnit ?? this.buyerPricePerUnit,
      createdAt: createdAt ?? this.createdAt,
      deadline: deadline ?? this.deadline,
      completedAt: clearCompletedAt ? null : (completedAt ?? this.completedAt),
      status: status ?? this.status,
      allocations: allocations ?? this.allocations,
      transcript: transcript ?? this.transcript,
      notes: notes ?? this.notes,
      createdVia: createdVia ?? this.createdVia,
      buyerTotal: buyerTotal ?? (repriced ? null : this.buyerTotal),
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'product': product,
    'productTa': productTa,
    'quantity': quantity,
    'unit': unit,
    'ratePerUnit': ratePerUnit,
    'buyerName': buyerName,
    'buyerPricePerUnit': buyerPricePerUnit,
    'buyerTotal': buyerTotal,
    'createdAt': createdAt.toIso8601String(),
    'deadline': deadline.toIso8601String(),
    'completedAt': completedAt?.toIso8601String(),
    'status': status.name,
    'allocations': [for (final a in allocations) a.toJson()],
    'transcript': transcript,
    'notes': notes,
    'createdVia': createdVia?.name,
  };
}
