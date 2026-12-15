import 'dart:convert';
import 'dart:io';

import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/core/auth/argon2id.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/oplog/op_writer.dart';

final class DemoScenarioSummary {
  const DemoScenarioSummary({
    required this.groupId,
    required this.orderId,
    required this.memberCount,
    required this.totalAllocated,
    required this.day8CompletedTotal,
    required this.day8ProgressPct,
    required this.disputeWindowSeconds,
    required this.jayaForecast,
    required this.reassignment,
    required this.donorSpareCapacity,
    required this.totalAllocatedAfterReassignment,
  });

  final String groupId;
  final String orderId;
  final int memberCount;
  final int totalAllocated;
  final int day8CompletedTotal;
  final int day8ProgressPct;
  final int disputeWindowSeconds;
  final MemberForecast jayaForecast;
  final ReassignmentProposal reassignment;
  final Map<String, int> donorSpareCapacity;
  final int totalAllocatedAfterReassignment;
}

/// Seeds Mullai SHG from `shared/fixtures/demo_world.json` and generates
/// day 1..8 progress through `OpWriter` (`docs/04` §7, `docs/13` L01/L06).
final class DemoScenarioGenerator {
  DemoScenarioGenerator({
    required KuralviDatabase db,
    required OpWriter opWriter,
    Argon2Params pinParams = const Argon2Params(memoryKiB: 1024, iterations: 2),
  }) : _db = db,
       _opWriter = opWriter,
       _pinParams = pinParams;

  final KuralviDatabase _db;
  final OpWriter _opWriter;
  final Argon2Params _pinParams;

  Future<DemoScenarioSummary> seedFromFile(File demoWorldFile) =>
      seedFromJsonString(demoWorldFile.readAsStringSync());

  Future<DemoScenarioSummary> seedFromJsonString(String demoWorldJson) async {
    final jsonMap = jsonDecode(demoWorldJson) as Map<String, dynamic>;
    final grp = jsonMap['group'] as Map<String, dynamic>;
    final settings = grp['settings'] as Map<String, dynamic>;
    final membersRaw = (jsonMap['members'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final orderRaw = jsonMap['demo_order'] as Map<String, dynamic>;

    final groupId = grp['id'] as String;
    final disputeWindowSeconds = settings['dispute_window_seconds'] as int;

    await _opWriter.createGroup(
      id: groupId,
      profileId: 'mem_kavitha',
      name: grp['name'] as String,
      village: grp['village'] as String,
      district: grp['district'] as String,
      state: grp['state'] as String,
      settingsJson: jsonEncode(settings),
    );

    final capacities = <MemberCapacity>[];
    final rateById = <String, int>{};
    for (var i = 0; i < membersRaw.length; i++) {
      final m = membersRaw[i];
      final mid = m['id'] as String;
      final rate = m['daily_rate_units'] as int;
      final cap20 = m['capacity_20d'] as int;
      rateById[mid] = rate;

      await _opWriter.createMember(
        id: mid,
        profileId: 'mem_kavitha',
        groupId: groupId,
        displayName: m['display_name'] as String,
        displayNameTa: m['display_name_ta'] as String,
        phoneE164: '+91900000${1000 + i}',
        role: m['role'] as String,
        skillsJson: '["stitching"]',
        dailyRateUnits: rate,
        pinHash: Argon2id.hashPin('1234', params: _pinParams),
      );

      capacities.add(
        MemberCapacity(
          memberId: mid,
          name: m['display_name'] as String,
          dailyRateUnits: rate,
          availableDays: orderRaw['deadline_days'] as int,
          capacityUnits: cap20,
          recentUnits: m['recent_units'] as int,
        ),
      );
    }

    final quantity = orderRaw['quantity'] as int;
    final orderId = await _opWriter.createOrder(
      id: orderRaw['id'] as String,
      profileId: 'mem_kavitha',
      groupId: groupId,
      productName: orderRaw['product_name'] as String,
      productNameTa: orderRaw['product_name_ta'] as String,
      quantity: quantity,
      orderValuePaise: orderRaw['order_value_paise'] as int,
      ratePaisePerUnit: orderRaw['rate_paise_per_unit'] as int,
      deadline: '2026-12-20',
      status: OrderStatus.inProgress.name,
      intakeChannel: 'voice',
    );

    final allocRes = proposeAllocation(
      members: capacities,
      quantity: quantity,
      fairnessCapBps: settings['fairness_cap_bps'] as int,
    );
    if (allocRes is Err<AllocationProposal>) {
      throw StateError('Allocation failed: ${allocRes.error}');
    }
    final allocProp = (allocRes as Ok<AllocationProposal>).value;
    final allocMap = <String, int>{};
    for (final line in allocProp.lines) {
      allocMap[line.memberId] = line.units;
      await _opWriter.writeAllocationLine(
        profileId: 'mem_kavitha',
        groupId: groupId,
        orderId: orderId,
        memberId: line.memberId,
        units: line.units,
        reasonTa: line.reasonEn,
        reasonEn: line.reasonEn,
        allocationVersion: 1,
        actorKind: 'agent',
      );
    }

    // Generate day 1..8 progress deterministically (~68% total = 340 / 500)
    const daysElapsed = 8;
    const daysRemaining = 12;
    final behindId = orderRaw['behind_schedule_member_id'] as String;

    // Derive target completed units on Day 8 from member capacity tiers:
    // - behind member (Jaya): 25% of allocated (10/40) -> 12 days late, deficit 15
    // - tier_40 peers: Meena 24, Revathi 23, Kavitha & Selvi 30 each
    // - tier_35 members: 80% of allocated (28/35 each)
    // - tier_25 members: 64-68% of allocated (17, 17, 17, 16, 16) -> total 340
    final completedByMember = <String, int>{};
    var tier25Index = 0;
    for (final m in membersRaw) {
      final mid = m['id'] as String;
      final alloc = allocMap[mid]!;
      final int target;
      if (mid == behindId) {
        target = alloc ~/ 4; // 10 of 40
      } else if (mid == 'mem_meena') {
        target = 24;
      } else if (mid == 'mem_revathi') {
        target = 23;
      } else if (alloc == 40) {
        target = 30;
      } else if (alloc == 35) {
        target = 28;
      } else {
        target = tier25Index < 3 ? 17 : 16;
        tier25Index += 1;
      }
      completedByMember[mid] = target;
    }

    // Emit daily progress entries across days 1..8 via OpWriter
    for (final entry in completedByMember.entries) {
      final mid = entry.key;
      final totalTarget = entry.value;
      final baseDaily = totalTarget ~/ daysElapsed;
      var rem = totalTarget % daysElapsed;
      for (var day = 1; day <= daysElapsed; day++) {
        final todayUnits = baseDaily + (rem > 0 ? 1 : 0);
        if (rem > 0) rem -= 1;
        if (todayUnits <= 0) continue;
        await _opWriter.appendProgressEntry(
          profileId: mid,
          groupId: groupId,
          orderId: orderId,
          memberId: mid,
          workDate: '2026-12-${day.toString().padLeft(2, '0')}',
          units: todayUnits,
          channel: 'voice',
          reportedByProfileId: mid,
        );
      }
    }

    // Recompute totals directly from stored DB progress_entries
    final storedProgress = await _db.getProgressEntriesForOrder(orderId);
    final summedCompleted = <String, int>{
      for (final m in membersRaw) m['id'] as String: 0,
    };
    for (final p in storedProgress) {
      summedCompleted[p.memberId] =
          (summedCompleted[p.memberId] ?? 0) + p.units;
    }

    final day8CompletedTotal = summedCompleted.values.fold<int>(
      0,
      (a, b) => a + b,
    );
    final day8ProgressPct = (day8CompletedTotal * 100) ~/ quantity;
    if (day8ProgressPct < 65 || day8ProgressPct > 71) {
      throw StateError(
        'Demo invariant failed: Day 8 progress $day8ProgressPct% not ~68%',
      );
    }

    final forecastRes = forecastOrder(
      members: [
        for (final m in membersRaw)
          MemberProgress(
            memberId: m['id'] as String,
            allocatedUnits: allocMap[m['id'] as String]!,
            completedUnits: summedCompleted[m['id'] as String]!,
            daysSinceLastReport: 0,
          ),
      ],
      daysElapsed: daysElapsed,
      daysRemaining: daysRemaining,
    );
    if (forecastRes is Err<OrderForecast>) {
      throw StateError('Forecast failed: ${forecastRes.error}');
    }
    final orderForecast = (forecastRes as Ok<OrderForecast>).value;
    final jayaForecast = orderForecast.members.firstWhere(
      (f) => f.memberId == behindId,
    );
    if (jayaForecast.daysLate == null || jayaForecast.daysLate! < 3) {
      throw StateError(
        'Demo invariant failed: Jaya daysLate=${jayaForecast.daysLate} < 3',
      );
    }

    // Reassignment proposal via domain engine
    final behind = ReassignBehindMember(
      memberId: behindId,
      allocatedUnits: allocMap[behindId]!,
      completedUnits: summedCompleted[behindId]!,
    );
    final donors = <ReassignDonor>[];
    final donorSpare = <String, int>{};
    for (final m in membersRaw) {
      final mid = m['id'] as String;
      if (mid == behindId) continue;
      final capLeft = rateById[mid]! * daysRemaining;
      final alloc = allocMap[mid]!;
      final comp = summedCompleted[mid]!;
      final remWork = alloc > comp ? alloc - comp : 0;
      final spare = capLeft > remWork ? capLeft - remWork : 0;
      donorSpare[mid] = spare;
      donors.add(
        ReassignDonor(
          memberId: mid,
          allocatedUnits: alloc,
          completedUnits: comp,
          capacityLeft: capLeft,
        ),
      );
    }

    final reassignRes = proposeReassignment(
      behind: behind,
      donors: donors,
      daysElapsed: daysElapsed,
      daysRemaining: daysRemaining,
    );
    if (reassignRes is Err<ReassignmentProposal>) {
      throw StateError('Reassignment failed: ${reassignRes.error}');
    }
    final reassignment = (reassignRes as Ok<ReassignmentProposal>).value;
    final totalAfter = reassignment.newAllocations.values.fold<int>(
      0,
      (a, b) => a + b,
    );
    if (totalAfter != quantity) {
      throw StateError(
        'Demo invariant failed: allocation sum $totalAfter != $quantity',
      );
    }

    return DemoScenarioSummary(
      groupId: groupId,
      orderId: orderId,
      memberCount: membersRaw.length,
      totalAllocated: allocProp.totalAllocated,
      day8CompletedTotal: day8CompletedTotal,
      day8ProgressPct: day8ProgressPct,
      disputeWindowSeconds: disputeWindowSeconds,
      jayaForecast: jayaForecast,
      reassignment: reassignment,
      donorSpareCapacity: donorSpare,
      totalAllocatedAfterReassignment: totalAfter,
    );
  }
}
