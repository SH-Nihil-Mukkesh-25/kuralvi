import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/core/consent/consent_service.dart';

/// Records this person's yes or no to cloud voice on the phone and the server.
Future<void> setCloudAiConsent(WidgetRef ref, {required bool granted}) async {
  final profile = ref.read(activeProfileProvider);
  final consentSvc = ref.read(consentServiceProvider);
  final db = ref.read(appDbProvider);
  final writer = ref.read(opWriterProvider);
  final settings = ref.read(appSettingsProvider.notifier);
  if (await db.getGroupById(profile.groupId) == null) {
    await writer.createGroup(
      id: profile.groupId,
      profileId: profile.id,
      name: profile.groupName,
      village: 'Thondamuthur',
      district: 'Coimbatore',
      state: 'Tamil Nadu',
      settingsJson: '{"fairness_cap_bps":1500,"dispute_window_seconds":120}',
    );
  }

  if (granted) {
    await consentSvc.grantConsent(
      actorProfileId: profile.id,
      groupId: profile.groupId,
      memberId: profile.id,
      purpose: ConsentPurpose.cloudAi,
      method: ConsentMethod.tap,
      transcript: ConsentTexts.cloudAiTa,
    );
  } else {
    final rows = await db.getConsentsForMember(
      profile.id,
      ConsentPurpose.cloudAi.wireName,
    );
    if (rows.isNotEmpty && rows.first.granted && rows.first.revokedAt == null) {
      await consentSvc.revokeConsent(
        actorProfileId: profile.id,
        groupId: profile.groupId,
        consentId: rows.first.id,
      );
    }
  }
  settings.state = settings.state.copyWith(cloudAiConsented: granted);
  if (ref.context.mounted) await uploadCloudConsent(ref, granted: granted);
}
