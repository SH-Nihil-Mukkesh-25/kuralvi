import 'package:kuralvi_l10n/kuralvi_l10n.dart';

enum VoiceIntent {
  createOrder,
  reportProgress,
  askEarnings,

  /// "Why is my money less?" style questions about a ledger line.
  askWhy,
  askStatus,
  confirm,
  deny,
  edit,
  dispute,
  readAloud,
  unknown,
}

/// Extracted intent and slot result from local grammar, SLM, or cloud NLU.
final class NluResult {
  const NluResult({
    required this.intent,
    required this.confidence,
    this.slots = const <String, Object?>{},
    this.missingSlots = const <String>[],
    this.clarificationSlot,
    this.clarificationQuestionTa,
    this.clarificationQuestionEn,
    this.hasAmbiguity = false,
  });

  final VoiceIntent intent;
  final double confidence;
  final Map<String, Object?> slots;
  final List<String> missingSlots;
  final String? clarificationSlot;
  final String? clarificationQuestionTa;
  final String? clarificationQuestionEn;
  final bool hasAmbiguity;

  bool get isComplete => missingSlots.isEmpty && !hasAmbiguity;
}

/// Tier-1 rules grammar handling core Tamil/English/code-mixed SHG utterances
/// (`docs/06` §3). Zero RAM footprint and deterministic slot extraction.
final class RulesNluGrammar {
  const RulesNluGrammar();

  static final RegExp _editNumericRe = RegExp(
    r'(\S+)\s+(?:இல்லை|illa|illai|to|->)\s+(\S+)',
    caseSensitive: false,
  );

  static final RegExp _rupeeNumberRe = RegExp(
    r'(?:₹\s*)?(\d+)\s*(?:ரூபாய்|rupees?|rs\b|₹)|(?:பைக்கு|ஒண்ணு|ஒன்றுக்கு)\s+(\S+)\s*(?:ரூபாய்)?',
    caseSensitive: false,
  );

  NluResult parse(String rawTranscript) {
    final text = rawTranscript.trim();
    if (text.isEmpty) {
      return const NluResult(
        intent: VoiceIntent.unknown,
        confidence: 0,
        clarificationSlot: 'utterance',
        clarificationQuestionTa: 'மறுபடியும் சொல்லுங்கள்.',
        clarificationQuestionEn: 'Please say that again.',
      );
    }

    final lower = text.toLowerCase();

    if (_matchesAny(lower, const ['படிச்சு', 'படித்து', 'read aloud'])) {
      return const NluResult(intent: VoiceIntent.readAloud, confidence: 0.96);
    }

    if (_matchesAny(lower, const [
      'கணக்கு தப்பு',
      'கணக்கு தவறு',
      'dispute',
      'count is wrong',
      'போட்டுருக்கு',
    ])) {
      final parsed = parseCodeMixedSlots(text);
      final claimed = parsed.units ?? parsed.quantity;
      return NluResult(
        intent: VoiceIntent.dispute,
        confidence: 0.92,
        slots: <String, Object?>{if (claimed != null) 'claimed_units': claimed},
      );
    }

    if (_matchesAny(lower, const [
      'why',
      'ஏன்',
      'yen ',
      'enna kaaranam',
      'காரணம்',
      'kammi',
    ])) {
      return const NluResult(intent: VoiceIntent.askWhy, confidence: 0.9);
    }

    final editMatch = _tryParseEdit(text, lower);
    if (editMatch != null) {
      return editMatch;
    }

    if (_matchesAny(lower, const [
      'ஆம்',
      'ஆமா',
      'சரி',
      'yes',
      'confirm',
      'சேமிச்சிடு',
    ])) {
      return const NluResult(intent: VoiceIntent.confirm, confidence: 0.95);
    }

    if (_matchesAny(lower, const [
      'இல்லை',
      'வேண்டாம்',
      'no',
      'cancel',
      'மாத்து',
    ])) {
      return const NluResult(intent: VoiceIntent.deny, confidence: 0.92);
    }

    if (_matchesAny(lower, const [
      'சம்பாதி',
      'சம்பளம்',
      'காசு',
      'பணம்',
      'earnings',
      'earn',
      'sambalam',
      'evvalavu',
    ])) {
      return const NluResult(intent: VoiceIntent.askEarnings, confidence: 0.92);
    }

    if (_matchesAny(lower, const [
      'எப்படி போகுது',
      'status',
      'முடிஞ்சிருக்கு',
      'பாக்கி',
      'லேட்டா',
      'progress sollunga',
    ])) {
      return const NluResult(intent: VoiceIntent.askStatus, confidence: 0.91);
    }

    final looksLikeOrder = _matchesAny(lower, const [
      'ஆர்டர்',
      'order',
      'நாள்',
      'நாளில்',
      'naal',
      'days',
      'பைக்கு',
      'ரூபாய்',
      'rupees',
    ]);
    final looksLikeProgress = _matchesAny(lower, const [
      'முடித்தேன்',
      'முடிச்சேன்',
      'முடிச்சது',
      'தைத்தேன்',
      'தைச்சாச்சு',
      'done',
      'gaye',
      'completed',
      'finished',
      'ஆச்சு',
    ]);

    if (looksLikeProgress && !looksLikeOrder) {
      return _parseProgress(text, lower);
    }
    if (looksLikeOrder || parseCodeMixedSlots(text).quantity != null) {
      if (looksLikeProgress &&
          !lower.contains('ஆர்டர்') &&
          !lower.contains('order')) {
        return _parseProgress(text, lower);
      }
      return _parseOrder(text, lower);
    }

    return const NluResult(
      intent: VoiceIntent.unknown,
      confidence: 0.2,
      clarificationSlot: 'utterance',
      clarificationQuestionTa:
          'மன்னிக்கவும், புரியவில்லை. மீண்டும் சொல்லுங்கள்.',
      clarificationQuestionEn: 'Sorry, I did not catch that. Please repeat.',
    );
  }

  NluResult? _tryParseEdit(String text, String lower) {
    final m = _editNumericRe.firstMatch(text);
    if (m == null) return null;
    final left = parseTamilNumber(m.group(1)!);
    final right = parseTamilNumber(m.group(2)!);
    if (left == null || right == null) return null;

    String? field;
    if (_matchesAny(lower, const ['நாள்', 'day', 'naal'])) {
      field = 'deadline_days';
    } else if (_matchesAny(lower, const ['விலை', 'price', 'ரூபாய்', 'rupee'])) {
      field = 'price_per_unit_rupees';
    }
    return NluResult(
      intent: VoiceIntent.edit,
      confidence: 0.93,
      slots: <String, Object?>{
        if (field != null) 'field': field,
        'old_value': left,
        'value': right,
        'new_value': right,
      },
    );
  }

  NluResult _parseProgress(String text, String lower) {
    final parsed = parseCodeMixedSlots(text);
    final units = parsed.units ?? parsed.quantity;
    final workDate = _matchesAny(lower, const ['நேற்று', 'நேத்து', 'yesterday'])
        ? 'yesterday'
        : 'today';

    if (units == null) {
      return const NluResult(
        intent: VoiceIntent.reportProgress,
        confidence: 0.65,
        missingSlots: <String>['units'],
        clarificationSlot: 'units',
        clarificationQuestionTa: 'இன்று எத்தனை பைகள் முடித்தீர்கள்?',
        clarificationQuestionEn: 'How many units did you finish?',
      );
    }

    return NluResult(
      intent: VoiceIntent.reportProgress,
      confidence: 0.93,
      slots: <String, Object?>{'units': units, 'work_date': workDate},
    );
  }

  NluResult _parseOrder(String text, String lower) {
    final parsed = parseCodeMixedSlots(text);
    final product = _extractProduct(lower);
    final quantity = parsed.quantity;
    final deadlineDays = parsed.deadlineDays;

    final hasUnitRateCue = _matchesAny(lower, const [
      'பைக்கு',
      'ஒண்ணு',
      'ஒன்றுக்கு',
      'ஒரு பை',
      'per bag',
      'per unit',
      'each',
      'rate',
      'கூலி',
    ]);
    final hasBuyerTotalCue = _matchesAny(lower, const [
      'மொத்தம்',
      'மொத்தமா',
      'total',
      'buyer',
      'வாங்குபவர்',
    ]);

    var pricePerUnit = parsed.pricePerUnitRupees;
    int? totalRupees;
    int? ambiguousRupees;
    var hasAmbiguity = false;

    if (pricePerUnit != null) {
      if (hasBuyerTotalCue && !hasUnitRateCue) {
        totalRupees = pricePerUnit;
        pricePerUnit = null;
      } else if (!hasUnitRateCue && !hasBuyerTotalCue) {
        // Check if an explicit price keyword appeared ambiguously (T-NLU-5)
        if (_rupeeNumberRe.hasMatch(lower) ||
            _matchesAny(lower, const ['ரூபாய்', 'rupee'])) {
          hasAmbiguity = true;
          ambiguousRupees = pricePerUnit;
          pricePerUnit = null;
        }
      }
    }

    final missing = <String>[];
    if (quantity == null) missing.add('quantity');
    if (deadlineDays == null) missing.add('deadline_days');
    if (pricePerUnit == null && totalRupees == null && !hasAmbiguity) {
      missing.add('price');
    }

    String? clarificationSlot;
    String? questionTa;
    String? questionEn;

    if (hasAmbiguity && ambiguousRupees != null) {
      clarificationSlot = 'price_scope';
      questionTa =
          '$ambiguousRupees ரூபாய் என்பது வாங்குபவர் விலையா அல்லது ஒரு '
          'பைக்கு உறுப்பினர் கூலியா?';
      questionEn =
          'Is Rs $ambiguousRupees the buyer total price or member rate per '
          'unit?';
    } else if (missing.isNotEmpty) {
      clarificationSlot = missing.first;
      switch (clarificationSlot) {
        case 'quantity':
          questionTa = 'எத்தனை பைகள் ஆர்டர்?';
          questionEn = 'How many units is the order for?';
        case 'deadline_days':
          questionTa = 'எத்தனை நாளில் முடிக்க வேண்டும்?';
          questionEn = 'In how many days does it need to be finished?';
        case 'price':
          questionTa = 'ஒரு பைக்கு எவ்வளவு ரூபாய்?';
          questionEn = 'What is the price or rate in rupees?';
      }
    }

    final filledWeight = [
      quantity != null,
      deadlineDays != null,
      pricePerUnit != null || totalRupees != null,
    ].where((b) => b).length;
    final confidence = (missing.isEmpty && !hasAmbiguity)
        ? 0.94
        : (0.45 + filledWeight * 0.15).clamp(0.0, 0.79);

    return NluResult(
      intent: VoiceIntent.createOrder,
      confidence: confidence,
      slots: <String, Object?>{
        if (product != null) 'product': product,
        if (quantity != null) 'quantity': quantity,
        if (deadlineDays != null) 'deadline_days': deadlineDays,
        if (pricePerUnit != null) 'price_per_unit_rupees': pricePerUnit,
        if (totalRupees != null) 'total_price_rupees': totalRupees,
        if (ambiguousRupees != null) 'ambiguous_price_rupees': ambiguousRupees,
      },
      missingSlots: List<String>.unmodifiable(missing),
      clarificationSlot: clarificationSlot,
      clarificationQuestionTa: questionTa,
      clarificationQuestionEn: questionEn,
      hasAmbiguity: hasAmbiguity,
    );
  }

  static bool _matchesAny(String haystack, List<String> needles) {
    for (final needle in needles) {
      if (haystack.contains(needle)) return true;
    }
    return false;
  }

  static String? _extractProduct(String lower) {
    if (lower.contains('கூடை') || lower.contains('basket')) return 'கூடை';
    if (lower.contains('சட்டை') || lower.contains('shirt')) return 'சட்டை';
    if (lower.contains('mat')) return 'mat';
    if (lower.contains('பை') || lower.contains('bag')) return 'பை';
    return null;
  }
}
