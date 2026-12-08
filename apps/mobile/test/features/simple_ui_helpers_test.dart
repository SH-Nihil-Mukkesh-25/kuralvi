import 'package:flutter_test/flutter_test.dart';
import 'package:kuralvi_mobile/core/voice/nlu/grammar.dart';
import 'package:kuralvi_mobile/features/member/simple_ui.dart';

void main() {
  group('breakIntoNotes', () {
    test('splits 2,350 into the fewest notes, largest first', () {
      final notes = breakIntoNotes(2350);
      expect(notes, [
        (value: 500, count: 4),
        (value: 200, count: 1),
        (value: 100, count: 1),
        (value: 50, count: 1),
      ]);
    });

    test('uses coins for small change and sums back to the amount', () {
      final notes = breakIntoNotes(1288);
      final total = notes.fold<int>(0, (s, n) => s + n.value * n.count);
      expect(total, 1288);
      expect(notes.last, (value: 1, count: 1));
    });

    test('returns empty for zero or negative amounts', () {
      expect(breakIntoNotes(0), isEmpty);
      expect(breakIntoNotes(-50), isEmpty);
    });
  });

  group('spokenRupeesIndianEn', () {
    test('says small amounts in words', () {
      expect(spokenRupeesIndianEn(0), 'zero rupees');
      expect(spokenRupeesIndianEn(1), 'one rupee');
      expect(spokenRupeesIndianEn(45), 'forty five rupees');
    });

    test('uses thousand and hundred', () {
      expect(
        spokenRupeesIndianEn(2350),
        'two thousand three hundred fifty rupees',
      );
    });

    test('uses lakh, never million', () {
      expect(
        spokenRupeesIndianEn(120000),
        'one lakh twenty thousand rupees',
      );
      expect(spokenRupeesIndianEn(2500000), 'twenty five lakh rupees');
    });

    test('uses crore for very large amounts', () {
      expect(spokenRupeesIndianEn(10000000), 'one crore rupees');
    });

    test('handles negative amounts', () {
      expect(spokenRupeesIndianEn(-200), 'minus two hundred rupees');
    });
  });

  group('workLightFor', () {
    test('green when all work is done', () {
      expect(
        workLightFor(assigned: 40, completed: 40, daysLeft: 1),
        WorkLight.green,
      );
    });

    test('red when the member is flagged behind', () {
      expect(
        workLightFor(
          assigned: 40,
          completed: 10,
          daysLeft: 10,
          isBehind: true,
        ),
        WorkLight.red,
      );
    });

    test('red when remaining work cannot fit at the usual pace', () {
      expect(
        workLightFor(
          assigned: 40,
          completed: 10,
          daysLeft: 1,
          usualPerDay: 10,
        ),
        WorkLight.red,
      );
    });

    test('yellow when the deadline is close and work remains', () {
      expect(
        workLightFor(assigned: 40, completed: 30, daysLeft: 2),
        WorkLight.yellow,
      );
    });

    test('green when there is time left', () {
      expect(
        workLightFor(assigned: 40, completed: 10, daysLeft: 10),
        WorkLight.green,
      );
    });
  });

  group('bagIconScale', () {
    test('one icon per unit up to the cap', () {
      expect(bagIconScale(total: 12), 1);
    });

    test('groups units so icons never exceed the cap', () {
      final per = bagIconScale(total: 500);
      expect(per, 25);
      expect((500 / per).ceil(), lessThanOrEqualTo(20));
    });
  });

  group('splitNormalAndFlaggedPayouts', () {
    test('flags a payout over 3x the member usual paid amount', () {
      final result = splitNormalAndFlaggedPayouts(
        due: const [
          (id: 'p1', memberId: 'a', amount: 900),
          (id: 'p2', memberId: 'b', amount: 4000),
        ],
        paidHistory: const [
          (memberId: 'a', amount: 1000),
          (memberId: 'b', amount: 1000),
          (memberId: 'b', amount: 1200),
        ],
      );
      expect(result.normal.map((p) => p.id), ['p1']);
      expect(result.flagged.map((p) => p.id), ['p2']);
    });

    test('never flags a member with no history', () {
      final result = splitNormalAndFlaggedPayouts(
        due: const [(id: 'p1', memberId: 'a', amount: 90000)],
        paidHistory: const [],
      );
      expect(result.flagged, isEmpty);
      expect(result.normal.length, 1);
    });
  });

  group('RulesNluGrammar askWhy', () {
    const grammar = RulesNluGrammar();

    test('English why question about money is askWhy, not askEarnings', () {
      expect(grammar.parse('why is my money less').intent, VoiceIntent.askWhy);
    });

    test('Tamil why question is askWhy', () {
      expect(grammar.parse('ஏன் பணம் குறைவு').intent, VoiceIntent.askWhy);
    });

    test('how much have I earned stays askEarnings', () {
      expect(
        grammar.parse('how much have I earned').intent,
        VoiceIntent.askEarnings,
      );
    });
  });

  group('memberVoiceRouteFor', () {
    test('earnings question opens earnings and speaks', () {
      expect(
        memberVoiceRouteFor(VoiceIntent.askEarnings),
        '/m/earnings?speak=1',
      );
    });

    test('why question opens the why explanation', () {
      expect(memberVoiceRouteFor(VoiceIntent.askWhy), '/m/earnings?why=1');
    });

    test('status question opens my work', () {
      expect(memberVoiceRouteFor(VoiceIntent.askStatus), '/m/work');
    });

    test('report progress opens the report screen', () {
      expect(
        memberVoiceRouteFor(VoiceIntent.reportProgress),
        '/m/work/report',
      );
    });

    test('unknown stays put', () {
      expect(memberVoiceRouteFor(VoiceIntent.unknown), isNull);
    });
  });
}
