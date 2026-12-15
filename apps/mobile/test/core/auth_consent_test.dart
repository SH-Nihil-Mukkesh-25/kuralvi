import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/core/auth/argon2id.dart';
import 'package:kuralvi_mobile/core/auth/pin_auth_service.dart';
import 'package:kuralvi_mobile/core/consent/consent_service.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/oplog/op_writer.dart';

void main() {
  group('Argon2id PIN hashing, lockout, reset, and re-prompt', () {
    late KuralviDatabase db;
    late OpWriter writer;
    late DateTime now;
    late PinAuthService authService;
    late String groupId;
    late String leaderId;
    late String memberId;

    // Fast parameters for deterministic unit test runs; production defaults
    // are documented in docs/PIN_TUNING.md.
    const testParams = Argon2Params(memoryKiB: 1024, iterations: 2);

    setUp(() async {
      now = DateTime.utc(2026, 12, 3, 10);
      db = KuralviDatabase.forTesting(NativeDatabase.memory());
      writer = OpWriter(
        db: db,
        deviceId: 'dev_auth_01',
        nowProvider: () => now,
      );
      authService = PinAuthService(
        db: db,
        opWriter: writer,
        params: testParams,
        nowProvider: () => now,
      );

      groupId = await writer.createGroup(
        profileId: 'bootstrap',
        name: 'Mullai SHG',
        village: 'Thondamuthur',
        district: 'Coimbatore',
        state: 'Tamil Nadu',
        settingsJson: '{}',
      );

      leaderId = await writer.createMember(
        profileId: 'bootstrap',
        groupId: groupId,
        displayName: 'Kavitha',
        displayNameTa: 'கவிதா',
        phoneE164: '+919000000001',
        role: Role.leader.name,
        skillsJson: '["stitching"]',
        dailyRateUnits: 2,
        pinHash: Argon2id.hashPin('1234', params: testParams),
      );

      memberId = await writer.createMember(
        profileId: leaderId,
        groupId: groupId,
        displayName: 'Meena',
        displayNameTa: 'மீனா',
        phoneE164: '+919000000002',
        role: Role.member.name,
        skillsJson: '["stitching"]',
        dailyRateUnits: 2,
        pinHash: Argon2id.hashPin('4729', params: testParams),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('hashes PIN in PHC Argon2id format and verifies match', () {
      final hash = Argon2id.hashPin('4729', params: testParams);
      expect(hash, startsWith(r'$argon2id$v=19$'));
      expect(Argon2id.verifyPin('4729', hash), isTrue);
      expect(Argon2id.verifyPin('9999', hash), isFalse);
    });

    test(
      'T-SEC-3: 3 wrong PINs trigger 30 s lockout and unlock after 30 s',
      () async {
        // Attempt 1 & 2 wrong
        final r1 = await authService.verifyMemberPin(
          memberId: memberId,
          pin: '0000',
        );
        expect(r1.ok, isFalse);
        expect(r1.locked, isFalse);

        final r2 = await authService.verifyMemberPin(
          memberId: memberId,
          pin: '0000',
        );
        expect(r2.ok, isFalse);
        expect(r2.locked, isFalse);

        // Attempt 3 wrong -> locked for 30 s
        final r3 = await authService.verifyMemberPin(
          memberId: memberId,
          pin: '0000',
        );
        expect(r3.ok, isFalse);
        expect(r3.locked, isTrue);
        expect(r3.remainingSeconds, equals(30));

        // Even the correct PIN fails while locked
        now = now.add(const Duration(seconds: 10));
        final rDuring = await authService.verifyMemberPin(
          memberId: memberId,
          pin: '4729',
        );
        expect(rDuring.ok, isFalse);
        expect(rDuring.locked, isTrue);
        expect(rDuring.remainingSeconds, equals(20));

        // After 30 seconds total, correct PIN succeeds
        now = now.add(const Duration(seconds: 21));
        final rAfter = await authService.verifyMemberPin(
          memberId: memberId,
          pin: '4729',
        );
        expect(rAfter.ok, isTrue);
        expect(rAfter.locked, isFalse);
      },
    );

    test(
      'leader can reset locked member PIN; non-leader is rejected',
      () async {
        for (var i = 0; i < 3; i++) {
          await authService.verifyMemberPin(memberId: memberId, pin: '0000');
        }

        final unauth = await authService.resetMemberPin(
          leaderId: memberId,
          targetMemberId: memberId,
          newPin: '5678',
        );
        expect(unauth, isA<Err<void>>());
        expect(
          (unauth as Err<void>).error.code,
          equals(DomainErrorCode.notAuthorised),
        );

        final reset = await authService.resetMemberPin(
          leaderId: leaderId,
          targetMemberId: memberId,
          newPin: '5678',
        );
        expect(reset, isA<Ok<void>>());

        final login = await authService.verifyMemberPin(
          memberId: memberId,
          pin: '5678',
        );
        expect(login.ok, isTrue);
      },
    );

    test('PinRepromptService gates sensitive actions and audits', () async {
      final reprompt = PinRepromptService(authService: authService);
      final denied = await reprompt.requirePin(
        profileId: memberId,
        pin: '1111',
        actionLabel: 'approve_payout',
      );
      expect(denied.ok, isFalse);

      final allowed = await reprompt.requirePin(
        profileId: memberId,
        pin: '4729',
        actionLabel: 'approve_payout',
      );
      expect(allowed.ok, isTrue);
    });
  });

  group('Consents (DPDP + ADR-24 Groq/Lyzr disclosure)', () {
    late KuralviDatabase db;
    late OpWriter writer;
    late ConsentService consents;
    late String groupId;
    late String memberId;
    late String operatorId;

    setUp(() async {
      db = KuralviDatabase.forTesting(NativeDatabase.memory());
      writer = OpWriter(db: db, deviceId: 'dev_consent_01');
      consents = ConsentService(db: db, opWriter: writer);
      groupId = await writer.createGroup(
        profileId: 'bootstrap',
        name: 'Mullai SHG',
        village: 'Thondamuthur',
        district: 'Coimbatore',
        state: 'Tamil Nadu',
        settingsJson: '{}',
      );
      memberId = await writer.createMember(
        profileId: 'bootstrap',
        groupId: groupId,
        displayName: 'Meena',
        displayNameTa: 'மீனா',
        phoneE164: '+919000000002',
        role: Role.member.name,
        skillsJson: '[]',
        dailyRateUnits: 2,
        pinHash: 'h',
      );
      operatorId = await writer.createMember(
        profileId: 'bootstrap',
        groupId: groupId,
        displayName: 'Cafe Op',
        displayNameTa: 'உதவியாளர்',
        phoneE164: '+919000000003',
        role: Role.operator.name,
        skillsJson: '[]',
        dailyRateUnits: 0,
        pinHash: 'h',
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('cloud_ai consent text names each provider and what is sent', () {
      expect(ConsentTexts.cloudAiEn, contains('Groq'));
      expect(ConsentTexts.cloudAiEn, contains('Lyzr'));
      expect(ConsentTexts.cloudAiTa, contains('Groq'));
      expect(ConsentTexts.cloudAiTa, contains('Lyzr'));
      expect(ConsentTexts.cloudAiEn, contains('Sarvam'));
      expect(ConsentTexts.cloudAiTa, contains('Sarvam'));
      expect(ConsentTexts.cloudAiEn, contains('voice recordings'));
      expect(ConsentTexts.cloudAiTa, contains('குரல் பதிவு'));
    });

    test('grant, revoke, and assisted-consent witness validation', () async {
      // Assisted consent without witness fails
      final noWitness = await consents.grantConsent(
        actorProfileId: operatorId,
        groupId: groupId,
        memberId: memberId,
        purpose: ConsentPurpose.coreRecords,
        method: ConsentMethod.assisted,
        transcript: 'ஆம்',
      );
      expect(noWitness, isA<Err<String>>());

      // Grant cloud_ai by voice
      final granted = await consents.grantConsent(
        actorProfileId: memberId,
        groupId: groupId,
        memberId: memberId,
        purpose: ConsentPurpose.cloudAi,
        method: ConsentMethod.voice,
        transcript: 'ஆம், இணைய AI பயன்படுத்தலாம்',
      );
      expect(granted, isA<Ok<String>>());
      final consentId = (granted as Ok<String>).value;

      expect(
        await consents.hasActiveConsent(
          memberId: memberId,
          purpose: ConsentPurpose.cloudAi,
        ),
        isTrue,
      );

      final row = await db.getConsentById(consentId);
      expect(row!.transcriptHash, hasLength(64));

      // Revoke consent
      await consents.revokeConsent(
        actorProfileId: memberId,
        groupId: groupId,
        consentId: consentId,
      );
      expect(
        await consents.hasActiveConsent(
          memberId: memberId,
          purpose: ConsentPurpose.cloudAi,
        ),
        isFalse,
      );
    });
  });
}
