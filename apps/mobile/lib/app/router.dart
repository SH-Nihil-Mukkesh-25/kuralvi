import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:kuralvi_domain/kuralvi_domain.dart';
import 'package:kuralvi_mobile/app/providers.dart';
import 'package:kuralvi_mobile/app/shells.dart';
import 'package:kuralvi_mobile/features/leader/l00_leader_setup_screen.dart';
import 'package:kuralvi_mobile/features/leader/l01_leader_home_screen.dart';
import 'package:kuralvi_mobile/features/leader/l02_voice_intake_screen.dart';
import 'package:kuralvi_mobile/features/leader/l03_understood_order_screen.dart';
import 'package:kuralvi_mobile/features/leader/l04_feasibility_costing_screen.dart';
import 'package:kuralvi_mobile/features/leader/l05_allocation_screen.dart';
import 'package:kuralvi_mobile/features/leader/l06_order_detail_screen.dart';
import 'package:kuralvi_mobile/features/leader/l07_delay_reassignment_screen.dart';
import 'package:kuralvi_mobile/features/leader/l08_ledger_disputes_screen.dart';
import 'package:kuralvi_mobile/features/leader/l09_payout_approval_screen.dart';
import 'package:kuralvi_mobile/features/leader/l10_group_list_screen.dart';
import 'package:kuralvi_mobile/features/leader/l11_member_detail_screen.dart';
import 'package:kuralvi_mobile/features/leader/l12_orders_list_screen.dart';
import 'package:kuralvi_mobile/features/leader/l13_assisted_entry_screen.dart';
import 'package:kuralvi_mobile/features/leader/l14_sync_center_screen.dart';
import 'package:kuralvi_mobile/features/leader/l15_announcements_screen.dart';
import 'package:kuralvi_mobile/features/leader/l17_rules_approvers_screen.dart';
import 'package:kuralvi_mobile/features/leader/l18_activity_feed_screen.dart';
import 'package:kuralvi_mobile/features/leader/l19_payments_screen.dart';
import 'package:kuralvi_mobile/features/member/m01_profile_picker_screen.dart';
import 'package:kuralvi_mobile/features/member/m03_home_screen.dart';
import 'package:kuralvi_mobile/features/member/m04_report_progress_screen.dart';
import 'package:kuralvi_mobile/features/member/m05_my_work_screen.dart';
import 'package:kuralvi_mobile/features/member/m06_my_earnings_screen.dart';
import 'package:kuralvi_mobile/features/member/m07_why_amount_screen.dart';
import 'package:kuralvi_mobile/features/member/m08_dispute_screen.dart';
import 'package:kuralvi_mobile/features/member/m09_agree_payout_screen.dart';
import 'package:kuralvi_mobile/features/member/m10_messages_screen.dart';
import 'package:kuralvi_mobile/features/member/m11_records_screen.dart';
import 'package:kuralvi_mobile/features/member/m12_me_screen.dart';
import 'package:kuralvi_mobile/features/member/sakhi_mode_screen.dart';
import 'package:kuralvi_mobile/features/shared/m05_voice_capture_modal.dart';
import 'package:kuralvi_mobile/features/shared/offline_info_screen.dart';
import 'package:kuralvi_mobile/features/shared/s01_language_screen.dart';
import 'package:kuralvi_mobile/features/shared/s02_join_create_screen.dart';
import 'package:kuralvi_mobile/features/shared/s03_add_profile_screen.dart';
import 'package:kuralvi_mobile/features/shared/s04_voice_consent_screen.dart';
import 'package:kuralvi_mobile/features/shared/s05_model_download_screen.dart';
import 'package:kuralvi_mobile/features/shared/s06_mic_test_screen.dart';
import 'package:kuralvi_mobile/features/shared/s07_settings_screen.dart';
import 'package:kuralvi_mobile/features/shared/s08_help_screen.dart';
import 'package:kuralvi_mobile/features/shared/simulated_ivr_screen.dart';

/// Normalizes incoming `kuralvi://` deep links to GoRouter paths.
String normalizeKuralviDeepLink(Uri uri) {
  if (uri.scheme != 'kuralvi') {
    final path = uri.path.isEmpty ? '/s01' : uri.path;
    return uri.hasQuery ? '$path?${uri.query}' : path;
  }
  final segments = <String>[
    if (uri.host.isNotEmpty) uri.host,
    ...uri.pathSegments.where((s) => s.isNotEmpty),
  ];
  if (segments.isEmpty) return '/s01';

  // `kuralvi://m/work/:orderId` -> `/m/work/:orderId/report`
  if (segments.length == 3 && segments[0] == 'm' && segments[1] == 'work') {
    final target = '/m/work/${segments[2]}/report';
    return uri.hasQuery ? '$target?${uri.query}' : target;
  }

  final target = '/${segments.join('/')}';
  return uri.hasQuery ? '$target?${uri.query}' : target;
}

/// Role guard redirect. Returns null when allowed.
String? roleGuardRedirect(String path, Role role) {
  if (path.startsWith('/m/') &&
      (role == Role.leader || role == Role.operator)) {
    return '/l/home';
  }
  if (path.startsWith('/l/')) {
    if (role == Role.member) {
      return '/m/home';
    }
    if (role == Role.approver) {
      final payoutMatch = RegExp(r'^/l/orders/[^/]+/payout$').hasMatch(path);
      return payoutMatch ? null : '/m/home';
    }
    if (role == Role.operator) {
      const allowedOperator = {
        '/l/home',
        '/l/group',
        '/l/group/assist',
        '/l/sync',
      };
      return allowedOperator.contains(path) ? null : '/l/home';
    }
  }
  return null;
}

GoRouter createKuralviRouter(WidgetRef ref, {String initialLocation = '/s01'}) {
  return GoRouter(
    initialLocation: initialLocation,
    redirect: (BuildContext context, GoRouterState state) {
      final uri = state.uri;
      if (uri.scheme == 'kuralvi') {
        return normalizeKuralviDeepLink(uri);
      }
      final role = ref.read(activeProfileProvider).role;
      return roleGuardRedirect(uri.path, role);
    },
    routes: [
      // Shared / onboarding routes
      GoRoute(
        path: '/s01',
        builder: (_, state) => S01LanguageScreen(
          startAtRole: state.uri.queryParameters['step'] == 'role',
        ),
      ),
      GoRoute(path: '/s02', builder: (_, __) => const S02JoinCreateScreen()),
      GoRoute(path: '/s03', builder: (_, __) => const S03AddProfileScreen()),
      GoRoute(path: '/s04', builder: (_, __) => const S04VoiceConsentScreen()),
      GoRoute(path: '/s05', builder: (_, __) => const S05ModelDownloadScreen()),
      GoRoute(path: '/s06', builder: (_, __) => const S06MicTestScreen()),
      GoRoute(path: '/settings', builder: (_, __) => const S07SettingsScreen()),
      GoRoute(path: '/help', builder: (_, __) => const S08HelpScreen()),
      GoRoute(path: '/ivr', builder: (_, __) => const SimulatedIvrScreen()),
      GoRoute(path: '/offline', builder: (_, __) => const OfflineInfoScreen()),
      GoRoute(path: '/m01', builder: (_, __) => const M01ProfilePickerScreen()),
      GoRoute(path: '/sakhi', builder: (_, __) => const SakhiModeScreen()),
      GoRoute(path: '/l00', builder: (_, __) => const L00LeaderSetupScreen()),
      // Member fullscreen voice capture & standalone routes
      GoRoute(
        path: '/m/speak',
        builder: (_, state) => M05VoiceCaptureScreen(
          intentHint: state.uri.queryParameters['intent'] ?? 'general',
        ),
      ),
      GoRoute(path: '/m/records', builder: (_, __) => const M11RecordsScreen()),

      // Member hub-and-spoke: Home, and every other screen is a plain push
      // that goes straight back to Home (max depth 2). No shell, no bottom
      // bar, no drawer.
      GoRoute(path: '/m/home', builder: (_, __) => const M03HomeScreen()),
      GoRoute(path: '/m/me', builder: (_, __) => const M12MeScreen()),
      GoRoute(path: '/m/work', builder: (_, __) => const M05MyWorkScreen()),
      GoRoute(
        path: '/m/work/report',
        builder: (_, state) => M04ReportProgressScreen(
          autoListen: state.uri.queryParameters['listen'] == '1',
        ),
      ),
      GoRoute(
        path: '/m/work/:orderId/report',
        builder: (_, state) => M04ReportProgressScreen(
          orderId: state.pathParameters['orderId'],
          autoListen: state.uri.queryParameters['listen'] == '1',
        ),
      ),
      GoRoute(
        path: '/m/earnings',
        builder: (_, state) => M06MyEarningsScreen(
          speakOnOpen: state.uri.queryParameters['speak'] == '1',
          explainOnOpen: state.uri.queryParameters['why'] == '1',
        ),
      ),
      GoRoute(
        path: '/m/earnings/:lineId',
        builder: (_, state) =>
            M07WhyAmountScreen(lineId: state.pathParameters['lineId']),
      ),
      GoRoute(
        path: '/m/earnings/:lineId/dispute',
        builder: (_, state) =>
            M08DisputeScreen(lineId: state.pathParameters['lineId']),
      ),
      GoRoute(
        path: '/m/earnings/:ledgerId/agree',
        builder: (_, state) =>
            M09AgreePayoutScreen(ledgerId: state.pathParameters['ledgerId']),
      ),
      GoRoute(
        path: '/m/messages',
        builder: (_, __) => const M10MessagesScreen(),
      ),
      GoRoute(
        path: '/m/messages/:id',
        builder: (_, state) =>
            M10MessageDetailScreen(messageId: state.pathParameters['id']!),
      ),

      // Leader fullscreen intake & standalone routes
      GoRoute(
        path: '/l/intake',
        builder: (_, __) => const L02VoiceIntakeScreen(),
        routes: [
          GoRoute(
            path: 'confirm',
            builder: (_, __) => const L03UnderstoodOrderScreen(),
          ),
        ],
      ),
      GoRoute(path: '/l/sync', builder: (_, __) => const L14SyncCenterScreen()),
      GoRoute(
        path: '/l/announce',
        builder: (_, __) => const L15AnnouncementsScreen(),
      ),
      GoRoute(
        path: '/l/rules',
        builder: (_, __) => const L17RulesApproversScreen(),
      ),
      GoRoute(
        path: '/l/activity',
        builder: (_, __) => const L18ActivityFeedScreen(),
      ),

      // Leader shell: Home, Orders, [mic], Members, Payments
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            LeaderShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/l/home',
                builder: (_, __) => const L01LeaderHomeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/l/orders',
                builder: (_, state) => L12OrdersListScreen(
                  initialTab: state.uri.queryParameters['tab'],
                ),
                routes: [
                  GoRoute(
                    path: ':id',
                    builder: (_, state) => L06OrderDetailScreen(
                      orderId: state.pathParameters['id']!,
                      initialTab: state.uri.queryParameters['tab'],
                    ),
                    routes: [
                      GoRoute(
                        path: 'costing',
                        builder: (_, state) => L04FeasibilityCostingScreen(
                          orderId: state.pathParameters['id']!,
                        ),
                      ),
                      GoRoute(
                        path: 'allocation',
                        builder: (_, state) => L05AllocationScreen(
                          orderId: state.pathParameters['id']!,
                        ),
                      ),
                      GoRoute(
                        path: 'delay',
                        builder: (_, state) => L07DelayReassignmentScreen(
                          orderId: state.pathParameters['id']!,
                        ),
                      ),
                      GoRoute(
                        path: 'ledger',
                        builder: (_, state) => L08LedgerDisputesScreen(
                          orderId: state.pathParameters['id']!,
                        ),
                      ),
                      GoRoute(
                        path: 'payout',
                        builder: (_, state) => L09PayoutApprovalScreen(
                          orderId: state.pathParameters['id']!,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/l/group',
                builder: (_, __) => const L10GroupListScreen(),
                routes: [
                  GoRoute(
                    path: 'assist',
                    builder: (_, __) => const L13AssistedEntryScreen(),
                  ),
                  GoRoute(
                    path: ':memberId',
                    builder: (_, state) => L11MemberDetailScreen(
                      memberId: state.pathParameters['memberId']!,
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/l/payments',
                builder: (_, state) => L19PaymentsScreen(
                  initialTab: state.uri.queryParameters['tab'],
                  initialFilter: state.uri.queryParameters['filter'],
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
