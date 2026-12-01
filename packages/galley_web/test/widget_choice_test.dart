import 'package:galley_core/galley_core.dart';
import 'package:galley_web/src/widget_choice.dart';
import 'package:flutter_test/flutter_test.dart';

WidgetNode _n(String type, LogicalRect rect, {String? key, String? label, int i = 0}) =>
    WidgetNode(indexPath: [i], type: type, rect: rect, key: key, semanticsLabel: label);

void main() {
  const field = LogicalRect(20, 100, 320, 89);
  const page = LogicalRect(0, 0, 360, 800);

  group('of', () {
    // The first adopter's search field, as allAt gave it: four widgets in one box, then the page.
    final candidates = [
      _n('TextField', field, label: 'Search brews', i: 4),
      _n('Column', field, i: 3),
      _n('Semantics', field, label: 'Search brews', i: 2),
      _n('MergeSemantics', field, i: 1),
      _n('Scaffold', page, i: 0),
    ];

    test('widgets with the same box are one choice, in the order their deepest comes', () {
      final choices = WidgetChoice.of(candidates);
      expect(choices.map((c) => c.nodes.map((n) => n.type).toList()), [
        ['TextField', 'Column', 'Semantics', 'MergeSemantics'],
        ['Scaffold'],
      ]);
      expect(choices.map((c) => c.node.type), ['TextField', 'Scaffold'], reason: 'deepest');
    });

    test('widgets with different boxes stay apart', () {
      final choices = WidgetChoice.of([
        _n('Text', const LogicalRect(20, 100, 80, 20)),
        _n('Text', const LogicalRect(20, 100, 80, 21)),
      ]);
      expect(choices, hasLength(2));
    });

    test('leads with what is on screen, and keeps the types as detail', () {
      final choice = WidgetChoice.of(candidates).first;
      expect(choice.title, '"Search brews" · text field');
      expect(choice.detail, 'TextField · Column · Semantics · MergeSemantics · 320 × 89');
    });
  });

  group('title', () {
    String titleOf(List<WidgetNode> nodes) => WidgetChoice.of(nodes).single.title;

    test('a key stands in for a missing label, in words', () {
      expect(titleOf([_n('FilledButton', field, key: 'add')]), 'add · button');
      expect(titleOf([_n('FilledButton', field, key: "[<'add_brew'>]")]), 'add brew · button');
    });

    test('a label is preferred to a key', () {
      expect(titleOf([_n('FilledButton', field, key: 'add', label: 'Add')]), '"Add" · button');
    });

    test('a widget with neither, and no kind, is the area it covers, never its type', () {
      // A designer does not know what a Padding is; they can see a box 320 by 89.
      expect(titleOf([_n('Padding', field)]), 'area 320 × 89');
      expect(titleOf([_n('Padding', field, key: '[<3>]')]), 'area 320 × 89', reason: 'a position');
    });

    // Observed on the first adopting app: a section merges its children's semantics, so its
    // label is every line in it, and a thread named its widget in fifteen lines.
    test('a label of many lines is its first line, cut to a line a designer reads at once', () {
      const merged =
          'Pick your brewer and your coffee. We do the math, then pour along with you, step by '
          'step.\nYour usual pour over\nVariation 3\nGrinder\nGrams';
      expect(
        titleOf([_n('Column', field, label: merged)]),
        '"Pick your brewer and your coffee. We do the math, then pour…"',
      );
      expect(titleOf([_n('FilledButton', field, label: 'Start\nbrewing')]), '"Start" · button');
      expect(
        titleOf([_n('FilledButton', field, label: '\n  Start brewing ')]),
        '"Start brewing" · button',
        reason: 'the first line with words on it',
      );
      expect(
        titleOf([_n('FilledButton', field, label: '${'x' * 60}\nmore')]),
        '"${'x' * 60}" · button',
        reason: 'a line of exactly the limit is not cut',
      );
    });

    test('a kind is taken from the first widget in the box that has one', () {
      expect(titleOf([_n('Padding', field, i: 1), _n('MyPrimaryButton', field)]), 'button');
    });
  });

  group('humanKey', () {
    test("reads an app's name for a widget as words", () {
      expect(
        [
          for (final k in ["[<'add_brew'>]", "[<'addBrew'>]", "[<'brew-list.item'>]", 'save'])
            WidgetChoice.humanKey(k),
        ],
        ['add brew', 'add brew', 'brew list item', 'save'],
      );
    });

    test('is null for a key that names nothing: a number, an empty one, or none', () {
      expect([
        for (final k in ['[<3>]', "[<'12'>]", "[<''>]", '[<Object>]', null])
          WidgetChoice.humanKey(k),
      ], everyElement(isNull));
    });
  });

  group('describeAnchor', () {
    Anchor anchor(String type, {String? key, String? label}) =>
        Anchor(type: type, indexPath: [0], rect: field, key: key, semanticsLabel: label);

    test('says what a comment is on in the composer\'s words', () {
      expect(
        [
          WidgetChoice.describeAnchor(anchor('TextField', label: 'Search brews')),
          WidgetChoice.describeAnchor(anchor('FilledButton', key: "[<'add_brew'>]")),
          WidgetChoice.describeAnchor(anchor('Padding')),
        ],
        ['"Search brews" · text field', 'add brew · button', 'area 320 × 89'],
      );
    });
  });

  group('kindOf', () {
    test('names the kinds a designer would, from the end of the type', () {
      expect(
        {
          for (final t in [
            'TextField',
            'TextFormField',
            'SearchBar',
            'IconButton',
            'ElevatedButton',
            'Checkbox',
            'Switch',
            'ListTile',
            'AppBar',
            'Icon',
            'Image',
            'RichText',
            'Text',
          ])
            t: WidgetChoice.kindOf(t),
        },
        {
          'TextField': 'text field',
          'TextFormField': 'text field',
          'SearchBar': 'search field',
          'IconButton': 'button',
          'ElevatedButton': 'button',
          'Checkbox': 'checkbox',
          'Switch': 'switch',
          'ListTile': 'list row',
          'AppBar': 'top bar',
          'Icon': 'icon',
          'Image': 'image',
          'RichText': 'text',
          'Text': 'text',
        },
      );
    });

    test('is null for a widget that is no kind', () {
      expect(
        [
          for (final t in ['Column', 'Padding', 'Semantics']) WidgetChoice.kindOf(t),
        ],
        [null, null, null],
      );
    });
  });
}
