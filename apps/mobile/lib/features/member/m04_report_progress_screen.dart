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
import 'package:kuralvi_mobile/core/voice/nlu/grammar.dart';
import 'package:kuralvi_mobile/core/voice/nlu/nlu_router.dart';
import 'package:kuralvi_mobile/data/models/models.dart';
import 'package:kuralvi_mobile/features/member/member_assist.dart';
import 'package:kuralvi_mobile/features/member/member_comfort.dart';
import 'package:kuralvi_mobile/theme/kuralvi_theme.dart';
import 'package:kuralvi_mobile/widgets/item_sync_badge.dart';
import 'package:kuralvi_mobile/widgets/kuralvi_widgets.dart';

enum _InputMode { voice, type }

final class _AssignmentOption {
  const _AssignmentOption({
    required this.orderId,
    required this.shortProduct,
    required this.unit,
    required this.assigned,
    required this.completed,
    required this.isDbBacked,
  });

  final String orderId;
  final String shortProduct;
  final String unit;
  final int assigned;
  final int completed;
  final bool isDbBacked;

  int get remaining => math.max(0, assigned - completed);
}

final class _HistoryItem {
  const _HistoryItem({
    required this.id,
    required this.units,
    required this.transcript,
    required this.reportedAt,
    required this.syncState,
  });

  final String id;
  final int units;
  final String transcript;
  final DateTime reportedAt;
  final SyncVisualState syncState;
}

final class _ReportPageData {
  const _ReportPageData({
    required this.options,
    required this.selected,
    required this.history,
  });

  final List<_AssignmentOption> options;
  final _AssignmentOption? selected;
  final List<_HistoryItem> history;
}

/// M04 — Report Progress screen ("Tell today's work"):
/// - Order already selected
/// - Voice / Type 2-segment SegmentedButton
/// - One 96dp mic; 600ms "Listening…" cue when launched from Home's mic button
/// - Never pre-fills text when recognition fails
/// - Parsed confirmation shows "You said: …", "20 bags today, 60 → 80",
///   with "Yes, save" (filled) and "Say again" (outlined)
/// - Type mode has big 64dp −/+ stepper buttons
/// - Calm full-screen confirmation after save
class M04ReportProgressScreen extends ConsumerStatefulWidget {
  const M04ReportProgressScreen({
    this.orderId,
    this.autoListen = false,
    super.key,
  });

  final String? orderId;

  /// Start listening about 600 ms after opening (from Home's voice button).
  final bool autoListen;

  @override
  ConsumerState<M04ReportProgressScreen> createState() =>
      _M04ReportProgressScreenState();
}

String _firstNameOf(String full) {
  final parts = full.trim().split(RegExp(r'\s+'));
  return parts.isEmpty || parts.first.isEmpty ? full : parts.first;
}

class _M04ReportProgressScreenState
    extends ConsumerState<M04ReportProgressScreen> {
  final _typeNoteController = TextEditingController();

  _InputMode _mode = _InputMode.voice;
  VoiceOrbState _orbState = VoiceOrbState.idle;
  double _audioLevel = 0;
  String _liveTranscript = '';

  int _stepperUnits = 20;
  String? _selectedOrderId;
  String? _parsedTranscript;
  int? _parsedUnits;
  String? _validationError;
  bool _saving = false;
  bool _autoStarted = false;
  bool _autoCuePending = false;
  Timer? _autoTimer;
  String? _doneSentence;

  @override
  void initState() {
    super.initState();
    _selectedOrderId = widget.orderId;
    if (widget.autoListen) {
      _autoCuePending = true;
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _typeNoteController.dispose();
    super.dispose();
  }

  Future<_ReportPageData> _loadPageData() async {
    final profile = ref.read(activeProfileProvider);
    final db = ref.read(appDbProvider);
    final repo = ref.read(kuralviRepositoryProvider);
    final isTa = ref.read(localeProvider).languageCode == 'ta';

    final dbOrders = await db.getOrdersForGroup(profile.groupId);
    final options = <_AssignmentOption>[];

    if (dbOrders.isNotEmpty) {
      final scopedRepo = ref.read(roleScopedRepoProvider);
      final viewer = ActiveViewer(
        profileId: profile.id,
        groupId: profile.groupId,
        role: profile.role == Role.leader ? Role.member : profile.role,
      );
      for (final o in dbOrders) {
        if (o.status != OrderStatus.allocated.name &&
            o.status != OrderStatus.inProgress.name) {
          continue;
        }
        final allocRes = await scopedRepo.getAllocationLines(
          viewer,
          o.id,
          targetMemberId: profile.id,
        );
        final progRes = await scopedRepo.getProgressEntries(
          viewer,
          o.id,
          targetMemberId: profile.id,
        );
        if (allocRes is! Ok<List<AllocationLineData>> ||
            progRes is! Ok<List<ProgressEntryData>>) {
          continue;
        }
        final lines = allocRes.value;
        if (lines.isEmpty) continue;
        final maxVer = lines.map((l) => l.allocationVersion).reduce(math.max);
        final assigned = lines
            .where((l) => l.allocationVersion == maxVer)
            .fold<int>(0, (s, l) => s + l.units);
        if (assigned <= 0) continue;
        final completed = progRes.value.fold<int>(0, (s, e) => s + e.units);
        final rawProduct = isTa ? o.productNameTa : o.productName;
        options.add(
          _AssignmentOption(
            orderId: o.id,
            shortProduct: rawProduct.split(' (').first.trim(),
            unit: isTa ? 'பைகள்' : 'bags',
            assigned: assigned,
            completed: completed,
            isDbBacked: true,
          ),
        );
      }

      final selected = _pickOption(options);
      final history = <_HistoryItem>[];
      if (selected != null) {
        final progRes = await scopedRepo.getProgressEntries(
          viewer,
          selected.orderId,
          targetMemberId: profile.id,
        );
        final ops = await db.getAllOps();
        final stateMap = <String, SyncVisualState>{};
        for (final op in ops) {
          if (op.entity == 'progress_entry') {
            stateMap[op.entityId] = switch (op.state) {
              'queued' => SyncVisualState.queued,
              'synced' => SyncVisualState.synced,
              'delivered' => SyncVisualState.delivered,
              _ => SyncVisualState.savedLocally,
            };
          }
        }
        if (progRes is Ok<List<ProgressEntryData>>) {
          for (final e in progRes.value.reversed) {
            history.add(
              _HistoryItem(
                id: e.id,
                units: e.units,
                transcript: e.transcript ?? '',
                reportedAt: DateTime.fromMillisecondsSinceEpoch(
                  e.createdAt,
                  isUtc: true,
                ),
                syncState: stateMap[e.id] ?? SyncVisualState.savedLocally,
              ),
            );
          }
        }
      }
      return _ReportPageData(
        options: options,
        selected: selected,
        history: history,
      );
    }

    final activeOrders = await repo.getOrders(
      status: KuralviOrderStatus.active,
    );
    for (final order in activeOrders) {
      final alloc = order.allocations
          .where((a) => a.memberId == profile.id && a.assigned > 0)
          .firstOrNull;
      if (alloc == null) continue;
      final rawProduct = isTa ? order.productTa : order.product;
      options.add(
        _AssignmentOption(
          orderId: order.id,
          shortProduct: rawProduct.split(' (').first.trim(),
          unit: isTa && order.unit == 'bags' ? 'பைகள்' : order.unit,
          assigned: alloc.assigned,
          completed: alloc.completed,
          isDbBacked: false,
        ),
      );
    }

    final selected = _pickOption(options);
    final history = <_HistoryItem>[];
    final online = ref.read(onlineConnectivityProvider);
    if (selected != null) {
      final reports = await repo.getProgressReports(
        orderId: selected.orderId,
        memberId: profile.id,
      );
      for (final r in reports) {
        history.add(
          _HistoryItem(
            id: r.id,
            units: r.units,
            transcript: r.transcript,
            reportedAt: r.reportedAt,
            syncState: online ? SyncVisualState.synced : SyncVisualState.queued,
          ),
        );
      }
    }

    return _ReportPageData(
      options: options,
      selected: selected,
      history: history,
    );
  }

  _AssignmentOption? _pickOption(List<_AssignmentOption> options) {
    if (options.isEmpty) return null;
    final targetId = _selectedOrderId ?? widget.orderId;
    if (targetId != null) {
      for (final o in options) {
        if (o.orderId == targetId) return o;
      }
    }
    return options.first;
  }

  String _recognitionFailedMessage(bool isTa) => isTa
      ? 'சரியாகக் கேட்கவில்லை. மீண்டும் சொல்லுங்கள் '
            'அல்லது எண்ணை டைப் செய்யுங்கள்.'
      : "I couldn't hear that. Please try again or type the number.";

  Future<void> _onMicPressed(_AssignmentOption selected) async {
    final isTa = ref.read(localeProvider).languageCode == 'ta';
    if (_orbState == VoiceOrbState.listening ||
        _orbState == VoiceOrbState.processing) {
      return;
    }

    setState(() {
      _autoCuePending = false;
      _orbState = VoiceOrbState.listening;
      _liveTranscript = '';
      _audioLevel = 0.35;
      _validationError = null;
      _parsedTranscript = null;
      _parsedUnits = null;
    });

    final recorder = ref.read(voiceRecorderFactoryProvider)();
    final levelSub = recorder.levelStream.listen((level) {
      if (!mounted) return;
      setState(() => _audioLevel = level);
    });
    try {
      await recorder.startFromUserTap();
      final capture = await recorder.waitForStop();
      await levelSub.cancel();
      await recorder.dispose();
      if (!mounted) return;
      final outcome = await transcribeForUi(ref, capture.pcm16Mono16k);
      if (!mounted) return;
      final transcript = outcome.result.transcript.trim();
      if (transcript.isEmpty) {
        final msg = _recognitionFailedMessage(isTa);
        setState(() {
          _orbState = VoiceOrbState.idle;
          _audioLevel = 0;
          _parsedTranscript = null;
          _parsedUnits = null;
          _validationError = msg;
        });
        unawaited(speakUiSummary(ref, msg));
        return;
      }
      await _parseTranscript(
        transcript,
        selected,
        commandText: outcome.result.textForCommands,
      );
    } on Object catch (_) {
      await levelSub.cancel();
      await recorder.dispose();
      if (!mounted) return;
      final msg = _recognitionFailedMessage(isTa);
      setState(() {
        _orbState = VoiceOrbState.idle;
        _audioLevel = 0;
        _parsedTranscript = null;
        _parsedUnits = null;
        _validationError = msg;
      });
      unawaited(speakUiSummary(ref, msg));
    }
  }

  /// [commandText] is the Tamil or English wording when another language was
  /// spoken. The report keeps the member's own words.
  Future<void> _parseTranscript(
    String raw,
    _AssignmentOption selected, {
    String? commandText,
  }) async {
    final text = raw.trim();
    final command = (commandText ?? text).trim();
    final isTa = ref.read(localeProvider).languageCode == 'ta';
    if (command.isEmpty) {
      final msg = _recognitionFailedMessage(isTa);
      setState(() {
        _orbState = VoiceOrbState.idle;
        _audioLevel = 0;
        _parsedTranscript = null;
        _parsedUnits = null;
        _validationError = msg;
      });
      unawaited(speakUiSummary(ref, msg));
      return;
    }

    if (_parsedUnits != null &&
        (command == 'ஆமா' ||
            command == 'ஆம்' ||
            command.toLowerCase() == 'yes' ||
            command.toLowerCase() == 'save')) {
      await _saveProgress(
        selected: selected,
        units: _parsedUnits!,
        transcript: _parsedTranscript ?? text,
      );
      return;
    }

    setState(() {
      _orbState = VoiceOrbState.processing;
      _audioLevel = 0;
      _validationError = null;
    });

    final online =
        ref.read(onlineConnectivityProvider) &&
        !ref.read(cloudAiBudgetExhaustedProvider);
    final nlu = NluRouter(
      grammar: const RulesNluGrammar(),
      cloudHook: ref.read(cloudNluHookProvider),
    );
    final routed = await nlu.route(
      transcript: command,
      sttConfidence: 0.94,
      sttEngine: 'rules',
      cloudAiConsented: ref.read(appSettingsProvider).cloudAiConsented,
      isOnline: online,
      elapsedMs: 90,
      expectedIntentHint: 'report_progress',
    );
    if (!mounted) return;

    final extractedUnits = (routed.result.slots['units'] as num?)?.toInt();
    if (extractedUnits == null || extractedUnits <= 0) {
      final msg = _recognitionFailedMessage(isTa);
      setState(() {
        _orbState = VoiceOrbState.idle;
        _liveTranscript = '';
        _parsedTranscript = null;
        _parsedUnits = null;
        _validationError = msg;
      });
      unawaited(speakUiSummary(ref, msg));
      return;
    }

    final validationMsg = _validateUnits(extractedUnits, selected, isTa: isTa);

    setState(() {
      _orbState = VoiceOrbState.idle;
      _liveTranscript = '';
      _parsedTranscript = text;
      _parsedUnits = extractedUnits;
      _validationError = validationMsg;
      _stepperUnits = extractedUnits;
    });

    if (validationMsg == null) {
      final newTotal = selected.completed + extractedUnits;
      final readBack = isTa
          ? 'நீங்கள் ${verbaliseTamilNumber(extractedUnits)} ${selected.unit} '
                'என்றீர்கள். மொத்தம் ${verbaliseTamilNumber(newTotal)}. சரியா?'
          : 'You said $extractedUnits ${selected.unit}. Total $newTotal. '
                'Correct?';
      unawaited(speakUiSummary(ref, readBack));
    } else {
      unawaited(speakUiSummary(ref, validationMsg));
    }
  }

  String? _validateUnits(
    int? units,
    _AssignmentOption selected, {
    required bool isTa,
  }) {
    if (units == null || units <= 0) {
      return isTa
          ? 'எத்தனை செய்தீர்கள் என்று சொல்லுங்கள் (எ.கா. 20).'
          : 'Please enter at least 1 ${selected.unit}.';
    }
    if (units > selected.remaining) {
      return isTa
          ? 'மீதம் ${selected.remaining} மட்டுமே உள்ளது. '
                '${selected.remaining} அல்லது அதற்குள் உள்ளிடவும்.'
          : 'You only have ${selected.remaining} ${selected.unit} left. '
                'Please enter ${selected.remaining} or less.';
    }
    return null;
  }

  Future<void> _saveProgress({
    required _AssignmentOption selected,
    required int units,
    required String transcript,
  }) async {
    if (_saving) return;
    final isTa = ref.read(localeProvider).languageCode == 'ta';
    final error = _validateUnits(units, selected, isTa: isTa);
    if (error != null) {
      setState(() => _validationError = error);
      unawaited(speakUiSummary(ref, error));
      return;
    }

    setState(() {
      _saving = true;
      _validationError = null;
    });

    try {
      final profile = ref.read(activeProfileProvider);
      final online = ref.read(onlineConnectivityProvider);
      // A Digital Sakhi recording for this member: log as assisted, with the
      // helper as reporter, so the audit trail shows who entered it.
      final assisted = ref.read(assistedSessionProvider);
      final savedTranscript = assisted == null
          ? transcript
          : '${assistedTranscriptTag(assisted)}$transcript';

      if (selected.isDbBacked) {
        final now = ref.read(nowProvider)().toLocal();
        final workDate =
            '${now.year.toString().padLeft(4, '0')}-'
            '${now.month.toString().padLeft(2, '0')}-'
            '${now.day.toString().padLeft(2, '0')}';
        await ref
            .read(opWriterProvider)
            .appendProgressEntry(
              profileId: profile.id,
              groupId: profile.groupId,
              orderId: selected.orderId,
              memberId: profile.id,
              workDate: workDate,
              units: units,
              channel: assisted != null
                  ? 'assisted'
                  : (_mode == _InputMode.voice ? 'voice' : 'manual'),
              reportedByProfileId: assisted?.helperId ?? profile.id,
              transcript: savedTranscript,
            );
      } else {
        final report = await ref
            .read(kuralviRepositoryProvider)
            .addProgress(selected.orderId, profile.id, units, savedTranscript);
        if (!online) {
          ref.read(pendingSyncItemIdsProvider.notifier).state = {
            ...ref.read(pendingSyncItemIdsProvider),
            report.id,
          };
          ref.read(syncStateProvider.notifier).state = SyncVisualState.queued;
        }
        ref.read(dataRevisionProvider.notifier).state++;
      }

      final newTotal = selected.completed + units;
      final offlineNote = isTa
          ? 'போனில் சேமிக்கப்பட்டது, இணையம் வந்ததும் அனுப்பப்படும்.'
          : 'Saved on this phone, will send when online.';

      if (!mounted) return;
      final name = _firstNameOf(profile.name);
      final sentence = isTa
          ? 'சேமிக்கப்பட்டது. ${selected.assigned} இல் $newTotal முடிந்தது. '
                'நன்று, $name.'
          : 'Saved. $newTotal of ${selected.assigned} ${selected.unit} done. '
                'Well done, $name.';
      setState(() {
        _parsedTranscript = null;
        _parsedUnits = null;
        _typeNoteController.clear();
        _doneSentence = online ? sentence : '$sentence $offlineNote';
      });
      unawaited(HapticFeedback.heavyImpact());
      unawaited(speakUiSummary(ref, sentence));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _showOrderPicker(
    List<_AssignmentOption> options,
    _AssignmentOption selected,
    bool isTa,
  ) async {
    final chosenId = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(KuralviSpacing.s16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isTa ? 'வேலையைத் தேர்ந்தெடுக்கவும்' : 'Choose assignment',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: KuralviSpacing.s12),
              for (final opt in options)
                ListTile(
                  minTileHeight: 56,
                  leading: Icon(
                    opt.orderId == selected.orderId
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: opt.orderId == selected.orderId
                        ? KuralviColors.primary
                        : KuralviColors.textSecondary,
                  ),
                  title: Text(opt.shortProduct, style: memberBody18),
                  subtitle: Text(
                    '${opt.completed} / ${opt.assigned} ${opt.unit}',
                    style: memberSecondary14,
                  ),
                  onTap: () => Navigator.of(ctx).pop(opt.orderId),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosenId != null && mounted) {
      setState(() {
        _selectedOrderId = chosenId;
        _parsedTranscript = null;
        _parsedUnits = null;
        _validationError = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTa = ref.watch(localeProvider).languageCode == 'ta';
    final now = ref.watch(nowProvider)();
    ref.watch(dataRevisionProvider);

    final screenTitle = isTa ? 'வேலை சொல்' : 'Report Progress';

    return FutureBuilder<_ReportPageData>(
      future: _loadPageData(),
      builder: (context, snapshot) {
        final data =
            snapshot.data ??
            const _ReportPageData(
              options: <_AssignmentOption>[],
              selected: null,
              history: <_HistoryItem>[],
            );
        final selected = data.selected;

        if (widget.autoListen && !_autoStarted && selected != null) {
          _autoStarted = true;
          _autoTimer = Timer(const Duration(milliseconds: 600), () {
            if (mounted && _orbState == VoiceOrbState.idle) {
              unawaited(_onMicPressed(selected));
            } else if (mounted) {
              setState(() => _autoCuePending = false);
            }
          });
        }

        if (_doneSentence != null) {
          return KuralviPageScaffold(
            title: screenTitle,
            spokenSummary: _doneSentence,
            body: MemberDoneView(
              doneKey: const Key('m04_done'),
              buttonKey: const Key('m04_done_btn'),
              sentence: _doneSentence!,
              doneLabel: isTa ? 'முடிந்தது' : 'Done',
              onDone: () => context.go('/m/home'),
            ),
          );
        }

        final showListeningCue =
            _orbState == VoiceOrbState.listening || _autoCuePending;

        return KuralviPageScaffold(
          title: screenTitle,
          spokenSummary: selected == null
              ? (isTa ? 'வேலை இல்லை' : 'No active work')
              : '${selected.shortProduct}. ${selected.completed} of '
                    '${selected.assigned} ${selected.unit}.',
          body: ListView(
            padding: memberScreenPadding(context),
            children: [
              if (selected == null) ...[
                EmptyState(
                  icon: Icons.work_outline_rounded,
                  title: isTa ? 'வேலை இல்லை' : 'No active work',
                  hint: isTa
                      ? 'இன்னும் வேலை இல்லை. தலைவி இங்கே அனுப்புவார்.'
                      : 'No work yet. Your leader will send it here.',
                ),
              ] else ...[
                _OrderSelectorCard(
                  selected: selected,
                  canSwitch: data.options.length > 1,
                  isTa: isTa,
                  onTap: () => _showOrderPicker(data.options, selected, isTa),
                ),
                const SizedBox(height: KuralviSpacing.s16),
                ClampedTextScale(
                  max: 1.4,
                  child: SegmentedButton<_InputMode>(
                    key: const Key('m04_mode_switch'),
                    segments: [
                      ButtonSegment<_InputMode>(
                        value: _InputMode.voice,
                        icon: const Icon(Icons.mic_rounded),
                        label: Text(
                          isTa ? 'குரல்' : 'Voice',
                          style: KuralviTypography.label.copyWith(fontSize: 15),
                        ),
                      ),
                      ButtonSegment<_InputMode>(
                        value: _InputMode.type,
                        icon: const Icon(Icons.dialpad_rounded),
                        label: Text(
                          isTa ? 'டைப்' : 'Type',
                          style: KuralviTypography.label.copyWith(fontSize: 15),
                        ),
                      ),
                    ],
                    selected: <_InputMode>{_mode},
                    onSelectionChanged: (next) {
                      setState(() {
                        _mode = next.first;
                        _validationError = null;
                      });
                    },
                  ),
                ),
                const SizedBox(height: KuralviSpacing.s16),
                if (_mode == _InputMode.voice) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(KuralviSpacing.s16),
                    decoration: BoxDecoration(
                      color: memberBlushBg,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: KuralviColors.border),
                    ),
                    child: Column(
                      children: [
                        Text(
                          isTa
                              ? 'இன்று எத்தனை ${selected.unit} முடித்தீர்கள்?'
                              : 'How many ${selected.unit} did you finish '
                                    'today?',
                          key: const Key('m04_question'),
                          textAlign: TextAlign.center,
                          style: memberBody18.copyWith(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: KuralviColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: KuralviSpacing.s12),
                        VoiceOrb(
                          key: const Key('m04_voice_mic_btn'),
                          size: 96,
                          state: _orbState,
                          audioLevel: _audioLevel,
                          showLabel: false,
                          hapticsOnStop: false,
                          onPressed: () => _onMicPressed(selected),
                        ),
                        const SizedBox(height: KuralviSpacing.s12),
                        Text(
                          showListeningCue
                              ? (isTa ? 'கேட்கிறேன்…' : 'Listening…')
                              : _orbState == VoiceOrbState.processing
                              ? (isTa
                                    ? 'புரிந்துகொள்கிறேன்…'
                                    : 'Understanding…')
                              : (isTa
                                    ? 'தட்டிக் கேட்டுக் கொள்ளுங்கள்'
                                    : 'Tap the mic and speak'),
                          style: memberBody18.copyWith(
                            fontWeight: FontWeight.w700,
                            color: memberBlushAccent,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        if (_orbState == VoiceOrbState.listening) ...[
                          const SizedBox(height: KuralviSpacing.s12),
                          WaveformBar(
                            isListening: true,
                            audioLevel: _audioLevel,
                          ),
                          if (_liveTranscript.isNotEmpty) ...[
                            const SizedBox(height: KuralviSpacing.s8),
                            Text(
                              '"$_liveTranscript"',
                              style: memberBody18,
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ],
                        const SizedBox(height: KuralviSpacing.s8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: Text(
                                isTa
                                    ? 'எ.கா: இன்னைக்கு 20 பை முடிச்சேன்'
                                    : 'Example: "20 bags today"',
                                style: memberSecondary14,
                                textAlign: TextAlign.center,
                              ),
                            ),
                            IconButton(
                              tooltip: isTa ? 'உதாரணம் கேட்க' : 'Hear example',
                              onPressed: () => unawaited(
                                speakUiSummary(
                                  ref,
                                  isTa
                                      ? 'இன்னைக்கு 20 பை முடிச்சேன்'
                                      : '20 bags today',
                                ),
                              ),
                              icon: const Icon(
                                Icons.volume_up_rounded,
                                size: 22,
                                color: KuralviColors.primary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (_parsedTranscript != null) ...[
                    const SizedBox(height: KuralviSpacing.s16),
                    _ConfirmationCard(
                      transcript: _parsedTranscript!,
                      parsedUnits: _parsedUnits,
                      selected: selected,
                      validationError: _validationError,
                      saving: _saving,
                      isTa: isTa,
                      onSayAgain: () => unawaited(_onMicPressed(selected)),
                      onSave: _parsedUnits == null
                          ? null
                          : () => _saveProgress(
                              selected: selected,
                              units: _parsedUnits!,
                              transcript: _parsedTranscript!,
                            ),
                    ),
                  ] else if (_validationError != null) ...[
                    const SizedBox(height: KuralviSpacing.s16),
                    _GentleValidationBanner(message: _validationError!),
                  ],
                ] else ...[
                  SectionCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          isTa ? 'எத்தனை முடித்தீர்கள்?' : 'How many today?',
                          style: memberBody18.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: KuralviSpacing.s16),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _StepperButton(
                              key: const Key('m04_stepper_minus'),
                              semanticLabel: isTa
                                  ? 'ஒன்று குறை'
                                  : 'Decrease by 1',
                              icon: Icons.remove_rounded,
                              onTap: () {
                                setState(() {
                                  _stepperUnits = math.max(
                                    1,
                                    _stepperUnits - 1,
                                  );
                                  _validationError = null;
                                });
                              },
                              onLongPress: () {
                                setState(() {
                                  _stepperUnits = math.max(
                                    1,
                                    _stepperUnits - 5,
                                  );
                                  _validationError = null;
                                });
                              },
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: KuralviSpacing.s24,
                              ),
                              child: Text(
                                '$_stepperUnits',
                                key: const Key('m04_stepper_value'),
                                style: KuralviTypography.display.copyWith(
                                  fontSize: 32,
                                  color: KuralviColors.primary,
                                ),
                              ),
                            ),
                            _StepperButton(
                              key: const Key('m04_stepper_plus'),
                              semanticLabel: isTa
                                  ? 'ஒன்று கூட்டு'
                                  : 'Increase by 1',
                              icon: Icons.add_rounded,
                              onTap: () {
                                setState(() {
                                  _stepperUnits += 1;
                                  _validationError = null;
                                });
                              },
                              onLongPress: () {
                                setState(() {
                                  _stepperUnits += 5;
                                  _validationError = null;
                                });
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: KuralviSpacing.s16),
                        TextField(
                          key: const Key('m04_type_note_field'),
                          controller: _typeNoteController,
                          style: memberBody16,
                          decoration: InputDecoration(
                            labelText: isTa
                                ? 'குறிப்பு (விருப்பம்)'
                                : 'Optional note',
                            border: const OutlineInputBorder(),
                          ),
                        ),
                        if (_validationError != null) ...[
                          const SizedBox(height: KuralviSpacing.s12),
                          _GentleValidationBanner(message: _validationError!),
                        ],
                        const SizedBox(height: KuralviSpacing.s16),
                        FilledButton(
                          key: const Key('m04_type_save_btn'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 56),
                            textStyle: KuralviTypography.subtitle.copyWith(
                              fontSize: 18,
                            ),
                          ),
                          onPressed: _saving
                              ? null
                              : () {
                                  final note = _typeNoteController.text.trim();
                                  final transcript = note.isEmpty
                                      ? '$_stepperUnits ${selected.unit} '
                                            'completed'
                                      : note;
                                  unawaited(
                                    _saveProgress(
                                      selected: selected,
                                      units: _stepperUnits,
                                      transcript: transcript,
                                    ),
                                  );
                                },
                          child: memberButtonChild(
                            icon: Icons.check_rounded,
                            label: isTa ? 'ஆம், சேமி' : 'Yes, save',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: KuralviSpacing.s24),
                Text(
                  isTa ? 'முன்னேற்ற வரலாறு' : 'Progress history',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: KuralviSpacing.s12),
                if (data.history.isEmpty)
                  EmptyState(
                    icon: Icons.history_rounded,
                    title: isTa ? 'முன்னேற்ற வரலாறு' : 'Progress history',
                    hint: isTa
                        ? 'உங்கள் பதிவுகள் இங்கே தோன்றும்.'
                        : 'Your reports will appear here.',
                  )
                else
                  SectionCard(
                    padding: EdgeInsets.zero,
                    child: Column(
                      children: [
                        for (var i = 0; i < data.history.length; i++) ...[
                          if (i > 0)
                            const Divider(
                              height: 1,
                              color: KuralviColors.border,
                            ),
                          _HistoryRow(
                            item: data.history[i],
                            unit: selected.unit,
                            now: now,
                            isTa: isTa,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _OrderSelectorCard extends StatelessWidget {
  const _OrderSelectorCard({
    required this.selected,
    required this.canSwitch,
    required this.isTa,
    required this.onTap,
  });

  final _AssignmentOption selected;
  final bool canSwitch;
  final bool isTa;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: EdgeInsets.zero,
      child: InkWell(
        key: const Key('m04_order_selector'),
        borderRadius: BorderRadius.circular(KuralviSpacing.radiusCard),
        onTap: canSwitch ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.all(KuralviSpacing.s16),
            child: Row(
              children: [
                const Icon(
                  Icons.shopping_bag_outlined,
                  color: KuralviColors.primary,
                  size: 24,
                ),
                const SizedBox(width: KuralviSpacing.s12),
                Expanded(
                  child: Text(
                    isTa
                        ? '${selected.shortProduct} · '
                              '${selected.completed} / ${selected.assigned}'
                        : 'For: ${selected.shortProduct} · '
                              '${selected.completed} / ${selected.assigned} done',
                    style: memberBody18.copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
                if (canSwitch)
                  const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: KuralviColors.textSecondary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConfirmationCard extends StatelessWidget {
  const _ConfirmationCard({
    required this.transcript,
    required this.parsedUnits,
    required this.selected,
    required this.validationError,
    required this.saving,
    required this.isTa,
    required this.onSayAgain,
    required this.onSave,
  });

  final String transcript;
  final int? parsedUnits;
  final _AssignmentOption selected;
  final String? validationError;
  final bool saving;
  final bool isTa;
  final VoidCallback onSayAgain;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final added = parsedUnits ?? 0;
    final newTotal = selected.completed + added;
    final previewProgress = selected.assigned <= 0
        ? 0.0
        : (newTotal / selected.assigned).clamp(0.0, 1.0);

    return SectionCard(
      key: const Key('m04_confirm_card'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            isTa ? 'நீங்கள் சொன்னது — சரியா?' : 'You said — correct?',
            style: memberSecondary14.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: KuralviSpacing.s8),
          TranscriptBubble(text: transcript),
          if (parsedUnits != null) ...[
            const SizedBox(height: KuralviSpacing.s12),
            Text(
              isTa
                  ? 'இன்று $parsedUnits ${selected.unit}, '
                        '${selected.completed} → $newTotal'
                  : '$parsedUnits ${selected.unit} today, '
                        '${selected.completed} → $newTotal',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(color: KuralviColors.primary),
            ),
            const SizedBox(height: KuralviSpacing.s8),
            KProgressBar(value: previewProgress, height: 12),
          ],
          if (validationError != null) ...[
            const SizedBox(height: KuralviSpacing.s12),
            _GentleValidationBanner(message: validationError!),
          ],
          const SizedBox(height: KuralviSpacing.s16),
          FilledButton(
            key: const Key('m04_save_btn'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 56),
              textStyle: KuralviTypography.subtitle.copyWith(fontSize: 18),
            ),
            onPressed: validationError == null && !saving ? onSave : null,
            child: memberButtonChild(
              icon: Icons.check_rounded,
              label: isTa ? 'ஆம், சேமி' : 'Yes, save',
            ),
          ),
          const SizedBox(height: KuralviSpacing.s16),
          OutlinedButton(
            key: const Key('m04_say_again_btn'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 56),
              textStyle: KuralviTypography.subtitle.copyWith(fontSize: 18),
            ),
            onPressed: saving ? null : onSayAgain,
            child: memberButtonChild(
              icon: Icons.mic_rounded,
              label: isTa ? 'மீண்டும் சொல்' : 'Say again',
            ),
          ),
        ],
      ),
    );
  }
}

class _GentleValidationBanner extends StatelessWidget {
  const _GentleValidationBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final status = KuralviStatus.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(KuralviSpacing.s12),
      decoration: BoxDecoration(
        color: status.warnContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: memberBody16.copyWith(
          color: status.warnText,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _StepperButton extends StatelessWidget {
  const _StepperButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    required this.onLongPress,
    super.key,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: Material(
        color: KuralviColors.primaryLight,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          onLongPress: onLongPress,
          child: SizedBox(
            width: 64,
            height: 64,
            child: Icon(icon, color: KuralviColors.primary, size: 32),
          ),
        ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.item,
    required this.unit,
    required this.now,
    required this.isTa,
  });

  final _HistoryItem item;
  final String unit;
  final DateTime now;
  final bool isTa;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KuralviSpacing.s16,
        vertical: KuralviSpacing.s12,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: KuralviSpacing.s8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '+${item.units} $unit',
                      style: memberBody18.copyWith(
                        fontWeight: FontWeight.w600,
                        color: KuralviColors.primary,
                      ),
                    ),
                    Text(
                      _relativeDate(item.reportedAt, now, isTa: isTa),
                      style: memberSecondary14,
                    ),
                  ],
                ),
                if (item.transcript.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    item.transcript,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: memberSecondary14,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: KuralviSpacing.s8),
          ItemSyncBadge(
            itemId: item.id,
            isPendingOverride:
                item.syncState == SyncVisualState.queued ||
                item.syncState == SyncVisualState.savedLocally,
          ),
        ],
      ),
    );
  }

  static String _relativeDate(DateTime dt, DateTime now, {required bool isTa}) {
    final diff = math.max(0, now.difference(dt).inDays);
    if (diff == 0) return isTa ? 'இன்று' : 'Today';
    if (diff == 1) return isTa ? 'நேற்று' : 'Yesterday';
    return isTa ? '$diff நாட்களுக்கு முன்' : '$diff days ago';
  }
}
