import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';

/// Direct messages the leader sent to [memberId] (for example the "Your share
/// is 120 bags" note from Notify members). Renders nothing when empty.
class DirectMessagesSection extends ConsumerWidget {
  const DirectMessagesSection({required this.memberId, super.key});

  final String memberId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(memberMessagesProvider(memberId)).valueOrNull;
    final direct = (messages ?? const <Message>[])
        .where((m) => m.kind == MessageKind.direct)
        .toList(growable: false);
    if (direct.isEmpty) return const SizedBox.shrink();

    return Column(
      key: const Key('m10_direct_messages'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final m in direct) ...[
          SectionCard(
            onTap: () async {
              await ref.read(kuralviRepositoryProvider).markMessageRead(m.id);
              ref.read(dataRevisionProvider.notifier).state += 1;
              if (m.body.startsWith('New order') && context.mounted) {
                context.go('/m/work');
              }
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(m.senderName, style: memberSecondary14),
                    ),
                    if (!m.isRead)
                      const StatusPill(
                        fontSize: 14,
                        variant: StatusPillVariant.payNow,
                        label: 'New',
                      ),
                  ],
                ),
                const SizedBox(height: KuralviSpacing.s8),
                Text(m.body, style: memberBody18),
              ],
            ),
          ),
          const SizedBox(height: KuralviSpacing.s12),
        ],
      ],
    );
  }
}
