import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:galley_server/testing.dart';
import 'package:test/test.dart';

void main() {
  test('every request is made as the session current when it is made', () async {
    final server = MemoryServer();
    final first = server.user('rae@example.com');
    final renewed = await server.auth.refresh(first);
    var current = first;
    final store = FollowingStore(server, () => current);
    final asked = <String, String>{};
    server.before = (member, asking) async => asked[member] = asking.token;

    // Each of the store's members, called with whatever it is given: what is asked is the
    // point, not what the store answers, so a refusal after the asking is no matter.
    final requests = <String, Future<Object?> Function()>{
      'members': () => store.members('g'),
      'memberships': () => store.memberships(),
      'invites': () => store.invites(),
      'galleyNames': () => store.galleyNames(['g']),
      'invite': () => store.invite('g', 'x@example.com'),
      'setRevoked': () => store.setRevoked('m', revoked: true),
      'createGalley': () => store.createGalley('G', alias: 'R'),
      'join': () => store.join('g', alias: 'R'),
      'rounds': () => store.rounds('g', unfinished: true),
      'createRound': () => store.createRound('g', number: 1, frames: const [], manifest: const []),
      'files': () => store.files('r'),
      'addFiles': () => store.addFiles('r', const []),
      'hasBytes': () => store.hasBytes('s'),
      'putBytes': () => store.putBytes('s', Uint8List(0)),
      'bytes': () => store.bytes('s'),
      'finishRound': () => store.finishRound('r', Placements(const [])),
      'marks': () => store.marks('g'),
      'events': () => store.events('g'),
      'mark': () => store.mark('m'),
      'eventsOf': () => store.eventsOf('m'),
      'createMark': () => store.createMark(const {}),
      'createEvent': () => store.createEvent('m', seq: 1, columns: const {}),
      'visit': () => store.visit('m'),
      'saveVisit': () => store.saveVisit('m', Visit(1)),
      'tries': () => store.tries('g'),
      'createTried': () => store.createTried(const {}),
      'verdicts': () => store.verdicts('g'),
      'createVerdict': () => store.createVerdict(const {}),
    };
    Future<void> askAll() async {
      asked.clear();
      for (final request in requests.values) {
        try {
          await request();
        } on Object {
          // What it answered is not the point.
        }
      }
    }

    // The population: every member, as the first session, then every one as the renewed.
    await askAll();
    expect(asked, {for (final m in requests.keys) m: first.token});
    expect(store.session.token, first.token);
    expect(store.fileAt('s').headers, {'Authorization': first.token});

    current = renewed;
    await askAll();
    expect(asked, {for (final m in requests.keys) m: renewed.token});
    expect(store.session.token, renewed.token);
    expect(store.fileAt('s').headers, {'Authorization': renewed.token});
  });
}
