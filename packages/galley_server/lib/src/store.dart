import 'dart:typed_data';

import 'package:galley_core/galley_core.dart';

import 'grants.dart';
import 'membership.dart';
import 'rows.dart';
import 'sign_in.dart';

/// What a Galley server keeps, as one signed-in user reads and writes it (docs/DESIGN.md D19).
///
/// The port between what Galley makes of its rows ([ServerGalley], [RoundPush],
/// [GalleyMembers], [ServerAccount], [ServerGrants]) and the server that keeps them. The zonai client is one
/// implementation; the tests' store in memory is the other. Who may read or write what is the
/// server's rule, not this interface's: an implementation passes each refusal on as a
/// [Refused] of the kind it is, and never answers a refusal with nothing.
///
/// Rows of marks and events are maps, in the server-neutral form [markOfRow] reads, since the
/// server's hooks read the same rows through the same reader: ids are strings, booleans are
/// `bool`, `created` is ISO-8601 in UTC, and each reference is named for what it refers to
/// (`round`, `mark`, `author`). Every other row is typed.
///
/// Rejected: an interface per consumer (members, review, push). Each consumer needs two of
/// them, Dart has no intersection type to ask for both, and both implementations would
/// implement all of them anyway. Rejected too: a generic query interface (`list(table,
/// where)`), which would put the server's tables and columns in every consumer, the very thing
/// this boundary keeps in one place.
abstract interface class GalleyStore {
  /// Who is signed in: every read and write is theirs.
  Session get session;

  // --- Members ------------------------------------------------------------------------------

  /// The members of [galley] the user may see, revoked ones too, in the order they joined:
  /// every one for a member, and none for anyone else (then [memberships] says why).
  Future<List<Member>> members(String galley);

  /// The user's own memberships, revoked ones too.
  Future<List<Member>> memberships();

  /// The galleys the user's email has an open invite to, by id.
  Future<List<String>> invites();

  /// The names of those of [galleys] the user may read, by id: the ones they hold a seat in
  /// whose access stands. Any other is left out, as the server leaves it out of what it
  /// answers; it is not named as nothing.
  Future<Map<String, String>> galleyNames(List<String> galleys);

  /// Invites [email], in the form [SignIn.emailOf] makes, to [galley].
  Future<void> invite(String galley, String email);

  /// Sets member [member]'s `revoked`, and returns the member as it is now.
  Future<Member> setRevoked(String member, {required bool revoked});

  /// Makes a galley named [name], with the user its owner signing as [alias], in one write:
  /// a galley nobody is a member of could never be read or changed (DESIGN D15). Returns its id.
  Future<String> createGalley(String name, {required String alias});

  /// Joins [galley] as a reviewer signing as [alias], by the open invite to the user's email.
  Future<Member> join(String galley, {required String alias});

  // --- Grants -------------------------------------------------------------------------------

  /// Every grant of the server, revoked ones too, in the order they were given (DESIGN D38).
  /// Refused, never answered with none, for a user who is not an admin.
  Future<List<Grant>> grants();

  /// Grants [who], in the form [Grants.whoOf] makes, [role], given by the user. Refused unless
  /// the user is an admin, and as a conflict when [who] holds a standing grant already.
  Future<Grant> grant(String who, GrantRole role);

  /// Revokes grant [id], and returns it as it is now. Only an admin does this, and a revoked
  /// grant is never given back: a grant given again is a new one.
  Future<Grant> revokeGrant(String id);

  // --- Rounds -------------------------------------------------------------------------------

  /// [galley]'s rounds in number order: the finished ones, or with [unfinished] every one,
  /// which only its owner is shown.
  Future<List<RoundRow>> rounds(String galley, {bool unfinished = false});

  /// Makes round [number] of [galley], listing [frames] and the files of [manifest], and
  /// returns its id. Nobody but its owner sees it until [finishRound].
  Future<String> createRound(
    String galley, {
    required int number,
    required List<String> frames,
    required List<RoundFile> manifest,
  });

  /// The files round [round] has rows for.
  Future<List<RoundFile>> files(String round);

  /// Adds a row to round [round] for each of [files]: that it is part of the round, not its
  /// bytes. Refused when one is not in the round's manifest or has a row already, and none of
  /// them added; a server's store adds them in requests of a hundred, and refuses each request
  /// whole, so the requests before a refusal stand (galley_server's `ZonaiTables.createMany`).
  ///
  /// All of them at once, not one at a time. Observed on the first adopter's server
  /// (2026-11-29): a round of 467 files, written a row per request, met the server's limit of
  /// 120 creates a minute (galley_zonai's `GalleyRateLimits`) at about the 120th, and its push
  /// took three `--resume`s to finish. A store sends them in as few requests as it can.
  Future<void> addFiles(String round, List<RoundFile> files);

  /// Whether the bytes named [sha256] are stored, so a frame that did not change between
  /// rounds is uploaded once. False too when no row the user may read names them: to them,
  /// bytes nobody showed them are not there.
  Future<bool> hasBytes(String sha256);

  /// Stores [bytes], which hash to [sha256], for an unfinished round of the user's own whose
  /// row ([addFiles]) names them, and refuses them otherwise. Sending them again does nothing
  /// more.
  Future<void> putBytes(String sha256, Uint8List bytes);

  /// The bytes named [sha256], to a user who may read a row that names them.
  Future<Uint8List> bytes(String sha256);

  /// Where a reader such as the canvas fetches the bytes named [sha256], and with what.
  FileAt fileAt(String sha256);

  /// Finishes round [round] with [placements]: every mark carried into it. Refused when a
  /// mark was raised since they were made.
  Future<void> finishRound(String round, Placements placements);

  // --- Marks --------------------------------------------------------------------------------

  /// Every mark of [galley], as rows.
  Future<List<JsonMap>> marks(String galley);

  /// Every event of [galley]'s marks, as rows, by mark and then by `seq`.
  Future<List<JsonMap>> events(String galley);

  /// Mark [id], as a row.
  Future<JsonMap> mark(String id);

  /// Mark [mark]'s events, as rows, by `seq`.
  Future<List<JsonMap>> eventsOf(String mark);

  /// Raises a mark with [columns] (`round`, `frame`, `anchor`, `pin`, `note`), and returns its
  /// row. Its author is the user.
  Future<JsonMap> createMark(JsonMap columns);

  /// Adds event [seq] of mark [mark], with [columns] (those [eventRow] writes). Its author is
  /// the user. Refused when [seq] is not next: another event landed first.
  Future<void> createEvent(String mark, {required int seq, required JsonMap columns});

  // --- Visits -------------------------------------------------------------------------------

  /// Member [member]'s visit, or null before their first.
  Future<VisitRow?> visit(String member);

  /// Keeps [next] as member [member]'s visit, over [over], the visit read before it, or as
  /// their first when [over] is null. Refused as a [RefusalKind.conflict] when the visit kept
  /// is no longer [over]: another tab of theirs wrote it since.
  Future<void> saveVisit(String member, Visit next, {VisitRow? over});

  // --- Places tried -------------------------------------------------------------------------

  /// Every place tried in [galley], as rows, in the order they were first tried: every
  /// reviewer's for a member, and none for anyone else.
  Future<List<JsonMap>> tries(String galley);

  /// Keeps a place tried, with [columns] (those [triedRow] writes). Its author is the user.
  /// Refused as a [RefusalKind.conflict] when the user tried that place on that screen of that
  /// round already: a place is kept once per reviewer (DESIGN D22).
  Future<void> createTried(JsonMap columns);

  // --- Verdicts -----------------------------------------------------------------------------

  /// Every verdict given in [galley], as rows, in the order they were given: every reviewer's
  /// for a member, and none for anyone else.
  Future<List<JsonMap>> verdicts(String galley);

  /// Gives a verdict with [columns] (those [verdictRow] writes), and returns its row, whose
  /// `created` is the verdict's time. Its author is the user.
  Future<JsonMap> createVerdict(JsonMap columns);
}

/// A Galley server, connected to: signing in to it, and what it keeps as each signed-in user.
///
/// What a client of the server is given, so the CLI's commands and the canvas name no
/// server: the zonai client connects to a real one, and [MemoryServer] (`testing.dart`) is
/// one in memory. Rejected: the CLI taking a URL and making the zonai client itself. Every
/// test of a command would then need a real server, to learn what galley_server's tests
/// already prove of the store.
abstract interface class GalleyConnection {
  /// Signing in to the server.
  GalleyAuth get auth;

  /// What the server keeps, as [session]'s user.
  GalleyStore as(Session session);

  /// Closes the connection: nothing is sent through it after.
  void close();
}

/// Signing in to a Galley server by a mailed code, before there is a [Session].
abstract interface class GalleyAuth {
  /// Asks the server to mail a code to [email]. The server answers the same whether or not
  /// [email] is invited, so nobody learns from it who is.
  Future<void> sendCode(String email);

  /// Signs [email] in with the [code] mailed to it.
  Future<Session> signIn(String email, String code);

  /// [session], renewed.
  Future<Session> refresh(Session session);

  /// Signs in as the person Cloudflare Access proved the request is from, with no code
  /// (docs/DESIGN.md D51): the request carries Access's proof, which a browser behind Access
  /// sends unasked and the CLI sends as `GALLEY_ACCESS_TOKEN` says.
  ///
  /// Null when the server does not sign in through Access, so the caller asks for an email
  /// and mails a code instead. Refused when it does and this person may not sign in: an
  /// email nobody invited, or a service token, which names no person.
  Future<Session?> throughAccess();
}

/// One file of a round: its path in the round, its SHA-256 as lower-case hex, and its size.
/// A manifest entry, and a `files` row.
final class RoundFile {
  /// The file at [path], of [size] bytes with [sha256].
  const RoundFile({required this.path, required this.sha256, required this.size});

  /// A manifest entry or a `files` row.
  factory RoundFile.fromJson(Object? json, String context) {
    final r = JsonReader(json, context);
    return RoundFile(path: r.string('path'), sha256: r.string('sha256'), size: r.integer('size'));
  }

  /// Its path inside the round.
  final String path;

  /// Its SHA-256.
  final String sha256;

  /// Its size in bytes.
  final int size;

  /// The form [RoundFile.fromJson] reads, and the judge reads in a manifest.
  JsonMap toJson() => {'path': path, 'sha256': sha256, 'size': size};

  @override
  bool operator ==(Object other) =>
      other is RoundFile && other.path == path && other.sha256 == sha256 && other.size == size;

  @override
  int get hashCode => Object.hash(path, sha256, size);

  @override
  String toString() => '$path ($size bytes, $sha256)';
}

/// A round as the server keeps it.
final class RoundRow {
  /// Round [number] of [galley], record [id].
  RoundRow({
    required this.id,
    required this.galley,
    required this.number,
    required this.finished,
    required List<String> frames,
    required List<RoundFile> manifest,
    this.placements,
  }) : frames = List.unmodifiable(frames),
       manifest = List.unmodifiable(manifest);

  /// A `rounds` row in the neutral form. Refused as damage when it does not read: a round is
  /// written whole by its owner's push, and judged as it lands.
  factory RoundRow.fromRow(JsonMap row) {
    try {
      final r = JsonReader(row, 'a round');
      final number = r.integer('number');
      return RoundRow(
        id: r.string('id'),
        galley: r.string('galley'),
        number: number,
        finished: r.boolean('finished'),
        frames: [
          for (final (i, f) in r.list('frames').indexed)
            f is String ? f : throw FormatException('round $number.frames[$i] is not a string'),
        ],
        manifest: r.readList('manifest', RoundFile.fromJson),
        placements: row['placements'],
      );
    } on FormatException catch (e) {
      throw Refused.damaged('the server\'s round ${row['number']} does not read: ${e.message}');
    }
  }

  /// Its record id.
  final String id;

  /// Its galley's record id.
  final String galley;

  /// Its number in the galley.
  final int number;

  /// Whether it was finished, and so is seen by the galley's reviewers.
  final bool finished;

  /// Its frames' keys, in the order the round lists them.
  final List<String> frames;

  /// Its files.
  final List<RoundFile> manifest;

  /// Where it placed every mark (the form [Placements.toJson] writes), or null before it is
  /// finished. Read with the galley's marks, which it names.
  final Object? placements;
}

/// A member's visit as the server keeps it: the row [id], and the [visit].
typedef VisitRow = ({String id, Visit visit});
