import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_l10n/kuralvi_l10n.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/core/db/kuralvi_database.dart';
import 'package:kuralvi_mobile/core/repositories/role_scoped_repository.dart';
import 'package:kuralvi_mobile/core/voice/recorder/voice_recorder.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/direct_messages_section.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/item_sync_badge.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';

final class _MessagesViewData {
  const _MessagesViewData({
    required this.dbAnnouncements,
    required this.dbReceipts,
    required this.repoMessages,
  });

  final List<AnnouncementData> dbAnnouncements;
  final List<AnnouncementReceiptData> dbReceipts;
  final List<Message> repoMessages;
}

/// M10 — Member Messages spoke screen: sender avatar, 18sp text, unread dot
/// + bold, tapping opens `/m/messages/:id`.
class M10MessagesScreen extends ConsumerStatefulWidget {
  const M10MessagesScreen({super.key});

  @override
  ConsumerState<M10MessagesScreen> createState() => _M10MessagesScreenState();
}

class _M10MessagesScreenState extends ConsumerState<M10MessagesScreen> {
  Future<_MessagesViewData> _load(ActiveViewer viewer) async {
    final db = ref.read(appDbProvider);
    final dbAnnouncements = await ref
        .read(roleScopedRepoProvider)
        .getAnnouncements(viewer);
    final dbReceipts = await db.getAnnouncementReceiptsForMember(
      viewer.profileId,
    );
    final repoMessages = await ref
        .read(kuralviRepositoryProvider)
        .getMessages(viewer.profileId);

    return _MessagesViewData(
      dbAnnouncements: dbAnnouncements,
      dbReceipts: dbReceipts,
      repoMessages: repoMessages,
    );
  }

  Future<void> _openMessageDetail(Message message) async {
    if (!message.isRead) {
      await ref.read(kuralviRepositoryProvider).markMessageRead(message.id);
      ref.read(dataRevisionProvider.notifier).state++;
    }
    if (!mounted) return;
    await context.push('/m/messages/${message.id}');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = KuralviLocalizations.of(context);
    final profile = ref.watch(activeProfileProvider);
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final now = ref.watch(nowProvider)();
    ref.watch(dataRevisionProvider);

    final viewer = ActiveViewer(
      profileId: profile.id,
      groupId: profile.groupId,
      role: profile.role == Role.leader ? Role.member : profile.role,
    );

    return FutureBuilder<_MessagesViewData>(
      future: _load(viewer),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final dbAnnouncements =
            data?.dbAnnouncements ?? const <AnnouncementData>[];
        final dbReceipts =
            data?.dbReceipts ?? const <AnnouncementReceiptData>[];
        final repoMessages = data?.repoMessages ?? const <Message>[];

        if (dbAnnouncements.isNotEmpty) {
          final heardByAnnouncementId = {
            for (final r in dbReceipts)
              if (r.heardAt != null) r.announcementId,
          };
          return KuralviPageScaffold(
            title: isTa ? 'செய்திகள்' : 'Messages',
            spokenSummary: '${l10n.m10Title}. ${dbAnnouncements.length}',
            body: ListView(
              padding: memberScreenPadding(context),
              children: [
                DirectMessagesSection(memberId: profile.id),
                for (final item in dbAnnouncements) ...[
                  SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        StatusPill(
                          fontSize: 14,
                          variant: heardByAnnouncementId.contains(item.id)
                              ? StatusPillVariant.done
                              : StatusPillVariant.payNow,
                          label: heardByAnnouncementId.contains(item.id)
                              ? l10n.m10Heard
                              : l10n.m10Unheard,
                        ),
                        const SizedBox(height: KuralviSpacing.s12),
                        Text(
                          isTa ? item.textTa : item.textEn,
                          style: memberBody18,
                        ),
                        const SizedBox(height: KuralviSpacing.s16),
                        FilledButton.icon(
                          key: ValueKey<String>('m10_play_${item.id}'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 56),
                            textStyle: KuralviTypography.subtitle.copyWith(
                              fontSize: 18,
                            ),
                          ),
                          onPressed: () async {
                            final text = isTa ? item.textTa : item.textEn;
                            unawaited(
                              speakUiSummary(
                                ref,
                                sanitizeRupeesForTts(text, isTa: isTa),
                              ),
                            );
                            await ref
                                .read(opWriterProvider)
                                .markAnnouncementHeard(
                                  profileId: profile.id,
                                  groupId: profile.groupId,
                                  announcementId: item.id,
                                  memberId: profile.id,
                                );
                          },
                          icon: const Icon(Icons.play_arrow_rounded, size: 28),
                          label: Text(l10n.m10Play),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: KuralviSpacing.s16),
                ],
              ],
            ),
          );
        }

        final visibleMessages = repoMessages
            .where((m) => m.senderName != profile.name)
            .toList(growable: false);
        final unreadCount = visibleMessages.where((m) => !m.isRead).length;

        return KuralviPageScaffold(
          title: isTa ? 'செய்திகள்' : 'Messages',
          spokenSummary: isTa
              ? 'செய்திகள். $unreadCount புதிய செய்திகள்.'
              : 'Messages. $unreadCount unread.',
          body: ListView(
            padding: memberScreenPadding(context),
            children: [
              if (visibleMessages.isEmpty)
                EmptyState(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: isTa ? 'செய்திகள்' : 'Messages',
                  hint: isTa ? 'புதிய செய்திகள் இல்லை.' : 'No messages yet.',
                )
              else
                for (final msg in visibleMessages) ...[
                  _MessageInboxCard(
                    message: msg,
                    now: now,
                    isTa: isTa,
                    onTap: () => unawaited(_openMessageDetail(msg)),
                  ),
                  const SizedBox(height: KuralviSpacing.s16),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _MessageInboxCard extends StatelessWidget {
  const _MessageInboxCard({
    required this.message,
    required this.now,
    required this.isTa,
    required this.onTap,
  });

  final Message message;
  final DateTime now;
  final bool isTa;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isAnnouncement = message.kind == MessageKind.announcement;

    return Material(
      color: isAnnouncement
          ? KuralviColors.tintSand
          : (!message.isRead ? memberLavenderBg : KuralviColors.surface),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: KuralviColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('m10_msg_${message.id}'),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.all(KuralviSpacing.s16),
            child: Row(
              children: [
                if (isAnnouncement)
                  Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(
                      color: KuralviColors.accentLight,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.campaign_outlined,
                      color: KuralviColors.warning500,
                      size: 26,
                    ),
                  )
                else
                  MemberAvatar(name: message.senderName, size: 48),
                const SizedBox(width: KuralviSpacing.s16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              message.senderName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    fontWeight: message.isRead
                                        ? FontWeight.w500
                                        : FontWeight.w700,
                                  ),
                            ),
                          ),
                          const SizedBox(width: KuralviSpacing.s8),
                          Flexible(
                            child: Text(
                              _relativeDate(message.sentAt, now, isTa: isTa),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: memberSecondary14,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        message.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: memberBody18.copyWith(
                          fontWeight: message.isRead
                              ? FontWeight.w400
                              : FontWeight.w700,
                          color: message.isRead
                              ? KuralviColors.textSecondary
                              : KuralviColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!message.isRead) ...[
                  const SizedBox(width: KuralviSpacing.s12),
                  Container(
                    key: Key('m10_unread_dot_${message.id}'),
                    width: 12,
                    height: 12,
                    decoration: const BoxDecoration(
                      color: memberUnreadDot,
                      shape: BoxShape.circle,
                    ),
                  ),
                ] else ...[
                  const SizedBox(width: KuralviSpacing.s8),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 28,
                    color: KuralviColors.textSecondary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Depth-2 Message Detail spoke screen (`/m/messages/:id`):
/// shows message text at 20sp, big "Listen" button, and "Reply by voice".
class M10MessageDetailScreen extends ConsumerStatefulWidget {
  const M10MessageDetailScreen({required this.messageId, super.key});

  final String messageId;

  @override
  ConsumerState<M10MessageDetailScreen> createState() =>
      _M10MessageDetailScreenState();
}

final class _MessageDetailData {
  const _MessageDetailData({required this.message, required this.replies});

  final Message? message;
  final List<Message> replies;
}

class _M10MessageDetailScreenState
    extends ConsumerState<M10MessageDetailScreen> {
  VoiceRecorder? _activeRecorder;
  bool _recording = false;
  String? _errorMessage;
  String? _doneSentence;
  bool _markedRead = false;

  @override
  void dispose() {
    unawaited(_activeRecorder?.dispose());
    super.dispose();
  }

  Future<_MessageDetailData> _loadDetail(ActiveProfile profile) async {
    final repo = ref.read(kuralviRepositoryProvider);
    final all = await repo.getMessages(profile.id);
    final message = all.where((m) => m.id == widget.messageId).firstOrNull;
    if (message != null && !message.isRead && !_markedRead) {
      _markedRead = true;
      await repo.markMessageRead(message.id);
      ref.read(dataRevisionProvider.notifier).state++;
    }
    final replies = all
        .where(
          (m) =>
              m.id != widget.messageId &&
              m.senderName == profile.name &&
              m.recipientMemberId == profile.id,
        )
        .toList(growable: false);
    return _MessageDetailData(
      message: message?.copyWith(isRead: true),
      replies: replies,
    );
  }

  Future<void> _replyByVoice({
    required ActiveProfile profile,
    required bool isTa,
  }) async {
    if (_recording) {
      await _activeRecorder?.stopByUser();
      return;
    }
    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      _recording = true;
      _errorMessage = null;
    });

    final online = ref.read(onlineConnectivityProvider);
    final recorder = ref.read(voiceRecorderFactoryProvider)();
    _activeRecorder = recorder;
    String? transcript;
    try {
      await recorder.startFromUserTap();
      final capture = await recorder.waitForStop();
      await recorder.dispose();
      _activeRecorder = null;
      final outcome = await transcribeForUi(ref, capture.pcm16Mono16k);
      final raw = outcome.result.transcript.trim();
      if (raw.isNotEmpty) {
        transcript = raw;
      }
    } on Object catch (_) {
      await recorder.dispose();
      _activeRecorder = null;
    }

    if (!mounted) return;
    if (transcript == null) {
      final retryMsg = isTa
          ? 'சரியாகக் கேட்கவில்லை. மீண்டும் முயற்சிக்கவும்.'
          : "I couldn't hear that. Please try again.";
      setState(() {
        _recording = false;
        _errorMessage = retryMsg;
      });
      unawaited(speakUiSummary(ref, retryMsg));
      return;
    }

    final saved = await ref
        .read(kuralviRepositoryProvider)
        .sendMemberReply(
          memberId: profile.id,
          senderName: profile.name,
          body: transcript,
        );
    if (!online) {
      ref.read(pendingSyncItemIdsProvider.notifier).state = {
        ...ref.read(pendingSyncItemIdsProvider),
        saved.id,
      };
      ref.read(syncStateProvider.notifier).state = SyncVisualState.queued;
    }
    ref.read(dataRevisionProvider.notifier).state++;

    if (!mounted) return;
    final doneText = online
        ? (isTa ? 'பதில் அனுப்பப்பட்டது.' : 'Reply sent.')
        : (isTa
              ? 'பதில் சேமிக்கப்பட்டது. இணையம் வந்ததும் அனுப்பப்படும்.'
              : 'Reply saved. Will send when online.');
    setState(() {
      _recording = false;
      _doneSentence = doneText;
    });
    unawaited(HapticFeedback.heavyImpact());
    unawaited(speakUiSummary(ref, doneText));
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(activeProfileProvider);
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final now = ref.watch(nowProvider)();
    final status = KuralviStatus.of(context);
    ref.watch(dataRevisionProvider);

    final screenTitle = isTa ? 'செய்திகள்' : 'Messages';

    if (_doneSentence != null) {
      return KuralviPageScaffold(
        title: screenTitle,
        spokenSummary: _doneSentence,
        body: MemberDoneView(
          doneKey: const Key('m10_reply_done'),
          buttonKey: const Key('m10_reply_done_btn'),
          sentence: _doneSentence!,
          doneLabel: isTa ? 'முடிந்தது' : 'Done',
          onDone: () => context.go('/m/home'),
        ),
      );
    }

    return FutureBuilder<_MessageDetailData>(
      future: _loadDetail(profile),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final msg = data?.message;
        final replies = data?.replies ?? const <Message>[];

        if (snapshot.connectionState == ConnectionState.waiting &&
            data == null) {
          return KuralviPageScaffold(
            title: screenTitle,
            body: const Center(child: CircularProgressIndicator()),
          );
        }

        if (msg == null) {
          return KuralviPageScaffold(
            title: screenTitle,
            body: Padding(
              padding: memberScreenPadding(context),
              child: EmptyState(
                icon: Icons.chat_bubble_outline_rounded,
                title: screenTitle,
                hint: isTa ? 'செய்தி கிடைக்கவில்லை.' : 'Message not found.',
              ),
            ),
          );
        }

        final isAnnouncement = msg.kind == MessageKind.announcement;
        final spokenMsg = sanitizeRupeesForTts(msg.body, isTa: isTa);

        return KuralviPageScaffold(
          title: screenTitle,
          spokenSummary: '${msg.senderName}. $spokenMsg',
          body: ListView(
            padding: memberScreenPadding(context),
            children: [
              Row(
                children: [
                  if (isAnnouncement)
                    Container(
                      width: 48,
                      height: 48,
                      decoration: const BoxDecoration(
                        color: KuralviColors.accentLight,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.campaign_outlined,
                        color: KuralviColors.warning500,
                        size: 26,
                      ),
                    )
                  else
                    MemberAvatar(name: msg.senderName, size: 48),
                  const SizedBox(width: KuralviSpacing.s12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          msg.senderName,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text(
                          _relativeDate(msg.sentAt, now, isTa: isTa),
                          style: memberSecondary14,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: KuralviSpacing.s16),
              Container(
                padding: const EdgeInsets.all(KuralviSpacing.s20),
                decoration: BoxDecoration(
                  color: isAnnouncement
                      ? KuralviColors.tintSand
                      : memberLavenderBg,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: KuralviColors.border),
                ),
                child: Text(
                  msg.body,
                  key: Key('m10_detail_body_${msg.id}'),
                  style: KuralviTypography.body.copyWith(
                    fontSize: 20,
                    height: 1.4,
                    color: KuralviColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: KuralviSpacing.s16),
              OutlinedButton(
                key: const Key('m10_detail_listen_btn'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                  textStyle: KuralviTypography.subtitle.copyWith(fontSize: 18),
                ),
                onPressed: () => unawaited(speakUiSummary(ref, spokenMsg)),
                child: memberButtonChild(
                  icon: Icons.volume_up_rounded,
                  iconSize: 28,
                  label: isTa ? 'கேளுங்கள்' : 'Listen',
                ),
              ),
              if (replies.isNotEmpty) ...[
                const SizedBox(height: KuralviSpacing.s24),
                for (final reply in replies) ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.all(KuralviSpacing.s16),
                      decoration: BoxDecoration(
                        color: KuralviColors.primaryLight,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              reply.body,
                              style: memberBody18.copyWith(
                                color: KuralviColors.primaryDark,
                              ),
                            ),
                          ),
                          const SizedBox(width: KuralviSpacing.s8),
                          ItemSyncBadge(itemId: reply.id),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: KuralviSpacing.s12),
                ],
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: KuralviSpacing.s16),
                Container(
                  padding: const EdgeInsets.all(KuralviSpacing.s12),
                  decoration: BoxDecoration(
                    color: status.warnContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _errorMessage!,
                    style: memberBody16.copyWith(
                      color: status.warnText,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (msg.body.startsWith('New order')) ...[
                const SizedBox(height: KuralviSpacing.s16),
                OutlinedButton.icon(
                  key: const Key('m10_open_work_btn'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 56),
                  ),
                  icon: const Icon(Icons.work_outline_rounded),
                  label: Text(isTa ? 'என் வேலையைப் பார்' : 'Open My work'),
                  onPressed: () => context.push('/m/work'),
                ),
              ],
              const SizedBox(height: KuralviSpacing.s24),
              FilledButton(
                key: const Key('m10_reply_voice_btn'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                  textStyle: KuralviTypography.subtitle.copyWith(fontSize: 18),
                ),
                onPressed: () =>
                    unawaited(_replyByVoice(profile: profile, isTa: isTa)),
                child: memberButtonChild(
                  icon: _recording ? Icons.stop_rounded : Icons.mic_rounded,
                  iconSize: 28,
                  label: _recording
                      ? (isTa ? 'நிறுத்தி அனுப்பு' : 'Tap to send')
                      : (isTa ? 'குரலில் பதில் சொல்' : 'Reply by voice'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

String _relativeDate(DateTime dt, DateTime now, {required bool isTa}) {
  final days = math.max(0, now.difference(dt).inDays);
  if (days == 0) return isTa ? 'இன்று' : 'Today';
  if (days == 1) return isTa ? 'நேற்று' : '1 day ago';
  return isTa ? '$days நாட்களுக்கு முன்' : '$days days ago';
}
