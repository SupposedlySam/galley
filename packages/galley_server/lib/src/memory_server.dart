import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:galley_core/galley_core.dart';

import 'grants.dart';
import 'membership.dart';
import 'sign_in.dart';
import 'store.dart';

/// A Galley server held in memory, for tests of what is built on [GalleyStore]: what a client
/// makes of the rows it is answered, and of the refusals.
///
/// It keeps the rows in the neutral form [GalleyStore] documents and answers as the server
/// does in the ways a client can see: what a user is shown depends on their membership, an
/// event whose `seq` is not next is refused, a stale visit is refused, and a finish that does
/// not place every earlier mark is refused. It does not judge content (that is the judge's,
/// tested on its own), and it is not the server's rules: those are galley_zonai's, tested
/// against zonai serving them.
///
/// Rejected: a fake of the server's HTTP. It would test the client's wire form a second time,
/// which the zonai store's own tests do, and every test above the store would read in routes.
final class MemoryServer implements GalleyConnection {
  /// An empty server, whose rows are stamped `created` by [clock].
  MemoryServer({DateTime Function()? clock})
    : _clock = clock ?? (() => DateTime.utc(2026, 11, 27, 14, 34, 47, 123));

  final DateTime Function() _clock;

  /// The galleys' names, by id.
  final galleys = <String, String>{};

  /// Every membership, revoked ones too, in the order they joined.
  final members = <Member>[];

  /// Every invite: the galley, the email in the form [SignIn.emailOf] makes, and whether it
  /// was taken.
  final invites = <({String galley, String email, bool accepted})>[];

  /// Every round, finished or not, in the order they were made.
  final rounds = <RoundRow>[];

  /// Each round's file rows, by round id.
  final files = <String, List<RoundFile>>{};

  /// The stored bytes, by SHA-256. A test may replace them, as damage on the server would.
  final blobs = <String, Uint8List>{};

  /// Every mark's row, in the order they were raised. A test may change one, as damage would.
  final marks = <JsonMap>[];

  /// Every event's row, in the order they landed.
  final events = <JsonMap>[];

  /// Each member's visit, by member id.
  final visits = <String, VisitRow>{};

  /// Every place tried, as rows, in the order they were first tried. A test may change one, as
  /// damage would.
  final tries = <JsonMap>[];

  /// Every verdict, as rows, in the order they were given. A test may change one, as damage
  /// would.
  final verdicts = <JsonMap>[];

  /// The owners the operator named (`GALLEY_OWNERS`), in the form [SignIn.emailOf] makes: the
  /// admins no grant gives or takes away (DESIGN D38). Only the grants read them. Who may make
  /// a galley is the server's rule, which this does not model: anyone here makes one.
  final owners = <String>{};

  /// Every grant, revoked ones too, in the order they were given. A test may change one, as
  /// damage would.
  final grants = <Grant>[];

  /// The codes [auth] mailed, by email.
  final mailed = <String, String>{};

  /// Whom Cloudflare Access proves the person signing in to be, when the server is behind it:
  /// an email, or `''` for a service token, which names no person. Null, as it starts, when
  /// the server is not behind Access, and [GalleyAuth.throughAccess] answers null.
  String? access;

  /// How many times bytes were read, by SHA-256.
  final reads = <String, int>{};

  /// How many times bytes were stored, by SHA-256.
  final writes = <String, int>{};

  /// The store's members that are answered as a server answers a token that ran out, by name
  /// (`members`, `rounds`, `marks`, `events`, ...).
  final signedOut = <String>{};

  /// The tokens the server no longer takes: one a test said ran out, and each one a renewal
  /// replaced, as zonai revokes the token it renews. A request carrying one is refused as
  /// [signedOut] refuses, and so is renewing it.
  final ranOut = <String>{};

  /// How many sessions were renewed.
  int get renewals => _renewals;
  var _renewals = 0;

  /// Awaited as each of the store's members is entered, and as a session is renewed (as
  /// `refresh`), by its name and the session asking,
  /// before the store does anything: where a test does something in between, as another
  /// client would (raises a mark while a round is finished), or throws, as a connection
  /// dropped before the request was sent would.
  ///
  /// Rejected: a fake of the server's HTTP to put this in, for the reason above; and one hook
  /// per member, which a test of a sequence would wire several of.
  Future<void> Function(String member, Session asking)? before;

  var _ids = 0;
  String _id(String prefix) => '$prefix${++_ids}';

  /// The server as [session]'s user.
  @override
  GalleyStore as(Session session) => _MemoryStore(this, session);

  /// Signing in to the server. A code is mailed only to a user the server has: one an invite
  /// made, or one [user] added.
  @override
  late final GalleyAuth auth = _MemoryAuth(this);

  /// How many times it was closed: each client given it closes it when done, as it would a
  /// connection of its own. It answers after, since a test asks it again as the next client;
  /// a real connection, closed, sends nothing.
  int get closes => _closes;
  var _closes = 0;

  @override
  void close() => _closes++;

  final _users = <String, String>{};

  /// Adds the user [email] (in the form [SignIn.emailOf] makes), as an invite would, and
  /// returns their session. A test names the [id] when it reads better than the server's.
  Session user(String email, {String? id}) {
    final userId = _users[email] ??= id ?? _id('u');
    return Session(userId: userId, email: email, token: 'token-$userId');
  }

  /// [session] with a token not issued before: a sign-in's, or a renewal's.
  Session _issue(Session session) => Session(
    userId: session.userId,
    email: session.email,
    token: 'token-${session.userId}-${++_tokens}',
  );
  var _tokens = 0;

  /// Makes galley [name], owned by [owner] signing as [alias], as [GalleyStore.createGalley]
  /// does, and returns its id.
  String galley(String name, {required Session owner, required String alias}) {
    final id = _id('g');
    galleys[id] = name;
    members.add(
      Member(
        id: _id('m'),
        galley: id,
        user: owner.userId,
        alias: alias,
        role: MemberRole.owner,
        revoked: false,
      ),
    );
    return id;
  }

  /// Adds [email] to [galley] as a reviewer signing as [alias], as an invite taken would, and
  /// returns their session.
  Session reviewer(String galley, String email, {required String alias}) {
    final session = user(email);
    invites.add((galley: galley, email: email, accepted: true));
    members.add(
      Member(
        id: _id('m'),
        galley: galley,
        user: session.userId,
        alias: alias,
        role: MemberRole.reviewer,
        revoked: false,
      ),
    );
    return session;
  }

  /// Adds round [number] of [galley], holding [content] and listing [frames], finished with
  /// [placements] unless [finished] is false, and returns its id. [tamper] replaces a file's
  /// stored bytes after the manifest is made from them.
  String round(
    String galley,
    int number,
    Map<String, List<int>> content, {
    bool finished = true,
    List<FrameKey> frames = const [],
    Object? placements,
    Map<String, List<int>> tamper = const {},
  }) {
    final id = _id('r');
    final manifest = [
      for (final MapEntry(:key, :value) in content.entries)
        RoundFile(path: key, sha256: '${sha256.convert(value)}', size: value.length),
    ];
    rounds.add(
      RoundRow(
        id: id,
        number: number,
        finished: finished,
        frames: [for (final f in frames) '$f'],
        manifest: manifest,
        placements: placements,
        galley: galley,
      ),
    );
    files[id] = [...manifest];
    for (final f in manifest) {
      blobs[f.sha256] = Uint8List.fromList(tamper[f.path] ?? content[f.path]!);
    }
    return id;
  }

  Member? _membership(String galley, String user) =>
      members.where((m) => m.galley == galley && m.user == user).firstOrNull;

  /// Whether [user] is a member of [galley] whose access stands: what every read of the
  /// galley's rows asks first.
  bool _reads(String galley, String user) => _membership(galley, user)?.revoked == false;

  String _galleyOf(String round) => rounds.singleWhere((r) => r.id == round).galley;

  String get _created => _clock().toUtc().toIso8601String();
}

final class _MemoryStore implements GalleyStore {
  _MemoryStore(this._server, this.session);

  final MemoryServer _server;

  @override
  final Session session;

  String get _user => session.userId;

  /// Entering the store's member [name]: [MemoryServer.before] is awaited first, then it is
  /// refused as a server refuses a token that ran out, when the test said [name] is.
  Future<void> _enter(String name) async {
    await _server.before?.call(name, session);
    if (_server.signedOut.contains(name) || _server.ranOut.contains(session.token)) {
      throw Refused.environment('$name: ${SignIn.ranOut}');
    }
  }

  void _owns(String galley) {
    final m = _server._membership(galley, _user);
    if (m == null || m.revoked || m.role != MemberRole.owner) {
      throw Refused.invalid('${session.email} is not the owner of galley $galley');
    }
  }

  void _member(String galley) {
    if (!_server._reads(galley, _user)) {
      throw Refused.missing('${session.email} may not write to galley $galley');
    }
  }

  @override
  Future<List<Member>> members(String galley) async {
    await _enter('members');
    final mine = _server._membership(galley, _user);
    if (mine == null) return const [];
    // A revoked member is shown only their own membership, so they are told why.
    if (mine.revoked) return [mine];
    return [
      for (final m in _server.members)
        if (m.galley == galley) m,
    ];
  }

  @override
  Future<List<Member>> memberships() async {
    await _enter('memberships');
    return [
      for (final m in _server.members)
        if (m.user == _user) m,
    ];
  }

  @override
  Future<List<String>> invites() async {
    await _enter('invites');
    return [
      for (final i in _server.invites)
        if (i.email == session.email && !i.accepted) i.galley,
    ];
  }

  @override
  Future<Map<String, String>> galleyNames(List<String> galleys) async {
    await _enter('galleyNames');
    return {
      for (final g in galleys)
        if (_server._reads(g, _user)) g: _server.galleys[g]!,
    };
  }

  @override
  Future<void> invite(String galley, String email) async {
    await _enter('invite');
    _owns(galley);
    _server.user(email);
    _server.invites.add((galley: galley, email: email, accepted: false));
  }

  @override
  Future<Member> setRevoked(String member, {required bool revoked}) async {
    await _enter('setRevoked');
    final i = _server.members.indexWhere((m) => m.id == member);
    if (i < 0) throw Refused.missing('no member $member');
    final m = _server.members[i];
    _owns(m.galley);
    if (m.role == MemberRole.owner) throw const Refused.invalid('the owner is not revoked');
    return _server.members[i] = Member(
      id: m.id,
      galley: m.galley,
      user: m.user,
      alias: m.alias,
      role: m.role,
      revoked: revoked,
    );
  }

  @override
  Future<String> createGalley(String name, {required String alias}) async {
    await _enter('createGalley');
    return _server.galley(name, owner: session, alias: alias);
  }

  @override
  Future<Member> join(String galley, {required String alias}) async {
    await _enter('join');
    final i = _server.invites.indexWhere(
      (v) => v.galley == galley && v.email == session.email && !v.accepted,
    );
    if (i < 0) throw Refused.missing('${session.email} has no open invite to galley $galley');
    if (_server.members.any((m) => m.galley == galley && m.alias == alias)) {
      throw Refused.invalid('the galley has a member signing as $alias');
    }
    _server.invites[i] = (galley: galley, email: session.email, accepted: true);
    final m = Member(
      id: _server._id('m'),
      galley: galley,
      user: _user,
      alias: alias,
      role: MemberRole.reviewer,
      revoked: false,
    );
    _server.members.add(m);
    return m;
  }

  /// Refused unless the user is an admin: an owner the operator named, or the holder of a
  /// standing admin grant to their email, as the server's rules say.
  void _admin() {
    final role = Grants.roleOf(
      session.email,
      owners: _server.owners,
      granted: [
        for (final g in _server.grants)
          if (!g.revoked && Grants.covering(session.email).contains(g.who)) g.role,
      ],
    );
    if (role != GrantRole.admin) {
      throw Refused.missing('${session.email} is not an admin of this server');
    }
  }

  @override
  Future<List<Grant>> grants() async {
    await _enter('grants');
    _admin();
    return [..._server.grants];
  }

  @override
  Future<Grant> grant(String who, GrantRole role) async {
    await _enter('grant');
    _admin();
    if (_server.grants.any((g) => g.who == who && !g.revoked)) {
      throw Refused.conflict('$who holds a grant already');
    }
    final g = Grant(
      id: _server._id('gr'),
      who: who,
      role: role,
      by: session.email,
      revoked: false,
      created: _server._clock().toUtc(),
    );
    _server.grants.add(g);
    return g;
  }

  @override
  Future<Grant> revokeGrant(String id) async {
    await _enter('revokeGrant');
    _admin();
    final i = _server.grants.indexWhere((g) => g.id == id);
    if (i < 0) throw Refused.missing('no grant $id');
    final g = _server.grants[i];
    if (g.revoked) throw Refused.conflict('grant $id is revoked already');
    return _server.grants[i] = Grant(
      id: g.id,
      who: g.who,
      role: g.role,
      by: g.by,
      revoked: true,
      created: g.created,
    );
  }

  @override
  Future<List<RoundRow>> rounds(String galley, {bool unfinished = false}) async {
    await _enter('rounds');
    if (!_server._reads(galley, _user)) return const [];
    final owner = _server._membership(galley, _user)!.role == MemberRole.owner;
    return [
      for (final r in _server.rounds)
        if (r.galley == galley && (r.finished || (unfinished && owner))) r,
    ]..sort((a, b) => a.number.compareTo(b.number));
  }

  @override
  Future<String> createRound(
    String galley, {
    required int number,
    required List<String> frames,
    required List<RoundFile> manifest,
  }) async {
    await _enter('createRound');
    _owns(galley);
    final highest = _server.rounds
        .where((r) => r.galley == galley)
        .fold(0, (n, r) => r.number > n ? r.number : n);
    if (number != highest + 1) {
      throw Refused.invalid('round $number is not next: round $highest is the highest');
    }
    final id = _server._id('r');
    _server.rounds.add(
      RoundRow(
        id: id,
        number: number,
        finished: false,
        frames: frames,
        manifest: manifest,
        galley: galley,
      ),
    );
    _server.files[id] = [];
    return id;
  }

  RoundRow _roundRow(String round) => switch (_server.rounds.where((r) => r.id == round)) {
    final found when found.isNotEmpty => found.single,
    _ => throw Refused.missing('no round $round'),
  };

  @override
  Future<List<RoundFile>> files(String round) async {
    await _enter('files');
    _member(_roundRow(round).galley);
    return [...?_server.files[round]];
  }

  @override
  Future<void> addFiles(String round, List<RoundFile> files) async {
    await _enter('addFiles');
    final r = _roundRow(round);
    _owns(r.galley);
    if (r.finished) throw Refused.invalid('round ${r.number} is finished');
    final listed = _server.files[round]!;
    // Every file checked before any is added, so a refusal adds none: as one request would.
    final stored = {for (final f in listed) f.path};
    final sent = <String>{};
    for (final file in files) {
      if (!r.manifest.contains(file)) {
        throw Refused.invalid('round ${r.number}\'s manifest does not list $file');
      }
      // A conflict, as the server answers it: the writer's list of the round's rows is stale,
      // which reading it again mends (galley_server's judge, FileWrite.filed).
      if (stored.contains(file.path)) {
        throw Refused.conflict('round ${r.number} has ${file.path} already');
      }
      if (!sent.add(file.path)) {
        throw Refused.invalid('round ${r.number}\'s rows name ${file.path} twice');
      }
    }
    listed.addAll(files);
  }

  /// The rounds whose rows name the bytes [sha256], of those [user] may read: every round of
  /// a galley they own, and the finished rounds of one they review. The front door's one test
  /// of who reaches bytes (docs/DESIGN.md D19), so a hash nobody showed them reads as absent.
  Iterable<RoundRow> _naming(String sha256) => _server.rounds.where(
    (r) =>
        _server.files[r.id]!.any((f) => f.sha256 == sha256) &&
        _server._reads(r.galley, _user) &&
        (r.finished || _server._membership(r.galley, _user)!.role == MemberRole.owner),
  );

  @override
  Future<bool> hasBytes(String sha256) async {
    await _enter('hasBytes');
    return _server.blobs.containsKey(sha256) && _naming(sha256).isNotEmpty;
  }

  @override
  Future<void> putBytes(String sha256Hex, Uint8List bytes) async {
    await _enter('putBytes');
    if ('${sha256.convert(bytes)}' != sha256Hex) {
      throw Refused.invalid('the bytes sent are not $sha256Hex');
    }
    // Only for an unfinished round of the writer's own that lists them. A reviewer reads a
    // finished round only, so an unfinished one they read is one they own.
    if (!_naming(sha256Hex).any((r) => !r.finished)) {
      throw Refused.missing('no unfinished round of ${session.email}\'s lists $sha256Hex');
    }
    _server.writes.update(sha256Hex, (n) => n + 1, ifAbsent: () => 1);
    _server.blobs[sha256Hex] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> bytes(String sha256) async {
    await _enter('bytes');
    _server.reads.update(sha256, (n) => n + 1, ifAbsent: () => 1);
    return switch (_server.blobs[sha256]) {
      final b? when _naming(sha256).isNotEmpty => Uint8List.fromList(b),
      _ => throw Refused.missing('no file $sha256'),
    };
  }

  @override
  FileAt fileAt(String sha256) =>
      FileAt(Uri.parse('memory:///files/$sha256'), {'Authorization': session.token});

  @override
  Future<void> finishRound(String round, Placements placements) async {
    await _enter('finishRound');
    final r = _roundRow(round);
    _owns(r.galley);
    if (r.finished) throw Refused.invalid('round ${r.number} is finished');
    final listed = _server.files[round]!.toSet();
    if (!listed.containsAll(r.manifest)) {
      throw Refused.invalid('round ${r.number} does not have every file its manifest lists');
    }
    final earlier = {
      for (final e in _server.rounds)
        if (e.galley == r.galley && e.number < r.number) e.id,
    };
    for (final m in _server.marks) {
      if (earlier.contains(m['round']) && placements.of('${m['id']}') == null) {
        throw Refused.invalid('round ${r.number} does not place mark ${m['id']}');
      }
    }
    final i = _server.rounds.indexOf(r);
    _server.rounds[i] = RoundRow(
      id: r.id,
      number: r.number,
      finished: true,
      frames: r.frames,
      manifest: r.manifest,
      placements: placements.toJson(),
      galley: r.galley,
    );
  }

  @override
  Future<List<JsonMap>> marks(String galley) async {
    await _enter('marks');
    if (!_server._reads(galley, _user)) return const [];
    final ids = {
      for (final r in _server.rounds)
        if (r.galley == galley) r.id,
    };
    return [
      for (final m in _server.marks)
        if (ids.contains(m['round'])) {...m},
    ];
  }

  @override
  Future<List<JsonMap>> events(String galley) async {
    await _enter('events');
    final marks = {for (final m in await this.marks(galley)) m['id']};
    return _sorted([
      for (final e in _server.events)
        if (marks.contains(e['mark'])) {...e},
    ]);
  }

  JsonMap _markRow(String id) => switch (_server.marks.where((m) => m['id'] == id)) {
    final found when found.isNotEmpty => found.single,
    _ => throw Refused.missing('no mark $id'),
  };

  @override
  Future<JsonMap> mark(String id) async {
    await _enter('mark');
    final row = _markRow(id);
    _member(_server._galleyOf('${row['round']}'));
    return {...row};
  }

  @override
  Future<List<JsonMap>> eventsOf(String mark) async {
    await _enter('eventsOf');
    _member(_server._galleyOf('${_markRow(mark)['round']}'));
    return _sorted([
      for (final e in _server.events)
        if (e['mark'] == mark) {...e},
    ]);
  }

  static List<JsonMap> _sorted(List<JsonMap> events) => events
    ..sort((a, b) {
      final byMark = '${a['mark']}'.compareTo('${b['mark']}');
      return byMark != 0 ? byMark : (a['seq'] as int).compareTo(b['seq'] as int);
    });

  @override
  Future<JsonMap> createMark(JsonMap columns) async {
    await _enter('createMark');
    _member(_server._galleyOf('${columns['round']}'));
    final row = {...columns, 'id': _server._id('k'), 'author': _user, 'created': _server._created};
    _server.marks.add(row);
    return {...row};
  }

  @override
  Future<void> createEvent(String mark, {required int seq, required JsonMap columns}) async {
    await _enter('createEvent');
    _member(_server._galleyOf('${_markRow(mark)['round']}'));
    final next = _server.events.where((e) => e['mark'] == mark).length + 1;
    if (seq != next) {
      throw Refused.conflict('mark $mark has changed since it was read: its next event is $next');
    }
    _server.events.add({
      ...columns,
      'id': _server._id('e'),
      'mark': mark,
      'seq': seq,
      'author': _user,
      'created': _server._created,
    });
  }

  @override
  Future<VisitRow?> visit(String member) async {
    await _enter('visit');
    _ownVisit(member);
    return _server.visits[member];
  }

  @override
  Future<void> saveVisit(String member, Visit next, {VisitRow? over}) async {
    await _enter('saveVisit');
    _ownVisit(member);
    if (_server.visits[member] != over) {
      throw const Refused.conflict('the visit changed since it was read');
    }
    _server.visits[member] = (id: over?.id ?? _server._id('v'), visit: next);
  }

  @override
  Future<List<JsonMap>> tries(String galley) async {
    await _enter('tries');
    if (!_server._reads(galley, _user)) return const [];
    return [
      for (final t in _server.tries)
        if (t['galley'] == galley) {...t},
    ];
  }

  /// As the server's unique index on (round, screen, place, author) answers a second try.
  @override
  Future<void> createTried(JsonMap columns) async {
    await _enter('createTried');
    final galley = _server._galleyOf('${columns['round']}');
    _member(galley);
    bool same(JsonMap t) =>
        t['author'] == _user && [for (final c in _triedKey) t[c] == columns[c]].every((s) => s);
    if (_server.tries.any(same)) {
      throw const Refused.conflict('the place was tried already');
    }
    _server.tries.add({
      ...columns,
      'galley': galley,
      'id': _server._id('t'),
      'author': _user,
      'created': _server._created,
    });
  }

  static const _triedKey = ['round', 'screen', 'place'];

  @override
  Future<List<JsonMap>> verdicts(String galley) async {
    await _enter('verdicts');
    if (!_server._reads(galley, _user)) return const [];
    return [
      for (final v in _server.verdicts)
        if (v['galley'] == galley) {...v},
    ];
  }

  @override
  Future<JsonMap> createVerdict(JsonMap columns) async {
    await _enter('createVerdict');
    final galley = _server._galleyOf('${columns['round']}');
    _member(galley);
    final row = {
      ...columns,
      'galley': galley,
      'id': _server._id('ve'),
      'author': _user,
      'created': _server._created,
    };
    _server.verdicts.add(row);
    return {...row};
  }

  void _ownVisit(String member) {
    if (!_server.members.any((m) => m.id == member && m.user == _user && !m.revoked)) {
      throw Refused.missing('${session.email} has no visit as member $member');
    }
  }
}

final class _MemoryAuth implements GalleyAuth {
  _MemoryAuth(this._server);

  final MemoryServer _server;
  var _codes = 0;

  @override
  Future<void> sendCode(String email) async {
    if (_server._users.containsKey(email)) {
      _server.mailed[email] = '${100000 + ++_codes}';
    }
  }

  @override
  Future<Session> signIn(String email, String code) async {
    final mailed = _server.mailed.remove(email);
    if (mailed == null || mailed != code) throw const Refused.invalid('the code is not right');
    return _server._issue(_server.user(email));
  }

  /// As the front door does (galley_front's `AccessSignIn`): only a user the server has.
  @override
  Future<Session?> throughAccess() async {
    final email = _server.access;
    if (email == null) return null;
    if (email.isEmpty) {
      throw const Refused.missing('a Cloudflare Access service token names no person');
    }
    if (!_server._users.containsKey(email)) {
      throw Refused.missing('$email is not invited to a galley on this server');
    }
    return _server._issue(_server.user(email));
  }

  /// A new token for [session], and [session]'s no longer taken: zonai's `/auth/refresh`.
  @override
  Future<Session> refresh(Session session) async {
    await _server.before?.call('refresh', session);
    if (_server.ranOut.contains(session.token)) {
      throw const Refused.environment('refresh: ${SignIn.ranOut}');
    }
    _server.ranOut.add(session.token);
    _server._renewals++;
    return _server._issue(session);
  }
}
