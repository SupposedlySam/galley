import 'package:galley_core/galley_core.dart';
import 'package:test/test.dart';

void main() {
  final at = DateTime.utc(2026, 11, 27);
  final atLimit = 'é' * maxNoteLength, past = '$atLimit.';

  test('a new mark says what is wrong, within the limit', () {
    expect(
      {
        for (final n in ['make it primary', atLimit, '', '  \n', past])
          n.length: markNoteRefusal(n),
      },
      {
        15: null,
        maxNoteLength: null,
        0: 'a mark says what is wrong',
        3: 'a mark says what is wrong',
        maxNoteLength + 1: "a mark's note is 4001 characters, more than 4000",
      },
    );
  });

  test('the limit counts code points, not UTF-16 units', () {
    // One emoji is two UTF-16 units and one code point: at the limit in code points.
    expect(markNoteRefusal('😀' * maxNoteLength), isNull);
    expect(markNoteRefusal('😀' * (maxNoteLength + 1)), contains('4001 characters'));
  });

  test("an event's note is held to the same limit, whichever event carries it", () {
    expect(
      [
        for (final e in <MarkEvent>[
          Answered(
            Answer.wontFix(note: atLimit),
            by: 'o',
            at: at,
          ),
          Answered(
            Answer.wontFix(note: past),
            by: 'o',
            at: at,
          ),
          Answered(
            Answer.fixed(commit: 'abc1234', note: past),
            by: 'o',
            at: at,
          ),
          Answered(
            Answer.fixed(commit: 'abc1234'),
            by: 'o',
            at: at,
          ),
          Answered(
            Answer.question(note: past),
            by: 'o',
            at: at,
          ),
          Reopened(past, by: 'r', at: at),
          Withdrawn(past, by: 'r', at: at),
          Reopened(atLimit, by: 'r', at: at),
          Verified(by: 'r', at: at),
        ])
          eventRefusal(e),
      ],
      [
        null,
        "an answer's note is 4001 characters, more than 4000",
        "an answer's note is 4001 characters, more than 4000",
        null,
        "an answer's note is 4001 characters, more than 4000",
        "a reopen's note is 4001 characters, more than 4000",
        "a withdrawal's note is 4001 characters, more than 4000",
        null,
        null,
      ],
    );
  });

  test('a pin again is in the newest finished round, on one of its frames (DESIGN D24)', () {
    final home = FrameKey({'screen': 'home'}), menu = FrameKey({'screen': 'menu'});
    Repinned repin(int round, FrameKey frame) => Repinned(
      round: round,
      frame: frame,
      anchor: Anchor(type: 'Text', indexPath: const [0], rect: const LogicalRect(0, 0, 1, 1)),
      pin: const PinOffset(0, 0),
      by: 'r',
      at: at,
    );
    String? refusal(Repinned r, int? newest) =>
        repinRefusal(r, newest: newest, frames: [home, menu]);
    expect(
      [
        refusal(repin(3, menu), 3),
        refusal(repin(2, menu), 3),
        refusal(repin(3, FrameKey({'screen': 'gone'})), 3),
        refusal(repin(3, menu), null),
      ],
      [
        null,
        'round 2 is not the newest finished round, 3; pin it in that',
        'round 3 has no frame screen=gone',
        'the galley has no finished round to pin a mark in',
      ],
    );
    expect(eventRefusal(repin(3, menu)), isNull, reason: 'it has no note to hold to a limit');
  });
}
