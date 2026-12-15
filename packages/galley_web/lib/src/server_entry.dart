import 'dart:async';

import 'package:galley_core/galley_core.dart';
import 'package:galley_server/galley_server.dart';
import 'package:material_ui/material_ui.dart';

import 'canvas_model.dart';
import 'page_address.dart';
import 'session_store.dart';

// The way into a galley on a server (docs/DESIGN.md D15): sign in by a mailed code, or through
// Cloudflare Access where the server is behind it (D51), be a member of the galley, then the
// canvas. Who may read what is the server's rule; this only
// asks, and says what it answered.
//
// The galley is the one the page's address names (`?galley=<id>`). At the server's bare
// address, which names none, the user signs in first and the server says which galleys they
// stand in: one is opened as its link would open it, its id written into the address; several
// are listed to choose from; none is told to ask a galley's owner.

/// What the entry asks the server, through galley_server. An interface so the entry's steps
/// are tested without one; [ServerDoor] is the real one, and galley_server's parts of it are
/// tested against a real server (galley_zonai's served tests).
abstract interface class Door {
  /// See [SignIn.requestCode].
  Future<void> requestCode(String email);

  /// See [SignIn.withCode].
  Future<Session> withCode(String email, String code);

  /// See [SignIn.refresh].
  Future<Session> refresh(Session session);

  /// See [GalleyAuth.throughAccess].
  Future<Session?> throughAccess();

  /// See [ServerAccount.places].
  Future<List<GalleyPlace>> places(Session session);

  /// See [ServerAccount.standingIn].
  Future<Standing> standing(Session session, String galley);

  /// See [ServerAccount.join].
  Future<Member> join(Session session, String galley, {required String alias});

  /// [galley], each request made as the session [session] gives when it is made: the one
  /// renewed while the canvas is open (see [FollowingStore]).
  Galley galley(Session Function() session, String galley);
}

/// The [Door] of the server [connection] reaches.
final class ServerDoor implements Door {
  /// The server through [connection].
  ServerDoor(this.connection);

  /// The server.
  final GalleyConnection connection;

  SignIn get _signIn => SignIn(connection.auth);

  @override
  Future<void> requestCode(String email) => _signIn.requestCode(email);

  @override
  Future<Session> withCode(String email, String code) => _signIn.withCode(email, code);

  @override
  Future<Session> refresh(Session session) => _signIn.refresh(session);

  @override
  Future<Session?> throughAccess() => connection.auth.throughAccess();

  @override
  Future<List<GalleyPlace>> places(Session session) =>
      ServerAccount(connection.as(session)).places();

  @override
  Future<Standing> standing(Session session, String galley) =>
      ServerAccount(connection.as(session)).standingIn(galley);

  @override
  Future<Member> join(Session session, String galley, {required String alias}) =>
      ServerAccount(connection.as(session)).join(galley, alias: alias);

  @override
  Galley galley(Session Function() session, String galley) =>
      ServerGalley(FollowingStore(connection, session), galleyId: galley);
}

/// Where the entry is.
sealed class EntryStep {
  const EntryStep();
}

/// Reading the sign-in kept on this browser.
final class Checking extends EntryStep {
  /// Checking.
  const Checking();
}

/// Asking for the email to mail a code to, with [why] the last try did not get further.
final class AskingEmail extends EntryStep {
  /// Asking, after [why].
  const AskingEmail([this.why]);

  /// Why the member is here again, or null on a first visit.
  final String? why;
}

/// Asking for the code mailed to [email].
final class AskingCode extends EntryStep {
  /// Asking for [email]'s code, after [why].
  const AskingCode(this.email, [this.why]);

  /// Where the code went.
  final String email;

  /// Why the last code was not taken, or null.
  final String? why;
}

/// Invited, and asking for the alias to join as.
final class AskingAlias extends EntryStep {
  /// Asking [email] for their alias, after [why].
  const AskingAlias(this.email, [this.why]);

  /// Who was invited.
  final String email;

  /// Why the last alias was not taken, or null.
  final String? why;
}

/// Signed in at the bare address, in several galleys: [places] to choose one from.
final class Choosing extends EntryStep {
  /// Choosing among [places].
  const Choosing(this.places);

  /// Each galley the user stands in, as the server listed them.
  final List<GalleyPlace> places;
}

/// Signed in, and not let in: [message] says why.
final class Barred extends EntryStep {
  /// Barred because of [message].
  const Barred(this.message);

  /// Why, in a sentence the member can act on.
  final String message;
}

/// Signed out of a server that signs in through Cloudflare Access, as [email]: Access still
/// knows them, so signing in again needs nothing typed, and is not done until they ask.
final class SignedOut extends EntryStep {
  /// Signed out as [email].
  const SignedOut(this.email);

  /// Who signed out.
  final String email;
}

/// In: the [canvas] of the galley, as the member.
final class Entered extends EntryStep {
  /// In, on [canvas].
  const Entered(this.canvas);

  /// The galley, as the member signed in.
  final CanvasModel canvas;
}

/// The steps into a galley on a server, from a kept sign-in or a new one, to its canvas.
final class ServerEntry extends ChangeNotifier {
  /// The entry through [door] to the galley [address] names, or to the user's galleys when
  /// it names none, keeping the sign-in in [store].
  ///
  /// [every] runs its callback every so often until the timer it returns is cancelled: the
  /// renewal while the canvas is open. `Timer.periodic` when null; a test gives its own.
  ServerEntry(
    this.door,
    this.store,
    this.address, {
    this.now,
    Timer Function(Duration every, void Function() renew)? every,
  }) : _every = every ?? ((d, renew) => Timer.periodic(d, (_) => renew()));

  /// What it asks.
  final Door door;

  /// Where the sign-in is kept between visits.
  final SessionStore store;

  /// The page's address: the galley it names is the one entered, and a galley chosen at the
  /// bare address is written into it, so a reload or a copied link opens that galley again.
  final PageAddress address;

  /// The clock of the canvas it opens; the system's when null.
  final DateTime Function()? now;

  final Timer Function(Duration, void Function()) _every;
  Timer? _renewing;

  /// Where it is.
  EntryStep get step => _step;
  EntryStep _step = const Checking();

  /// Whether a request is out: the form waits for it.
  bool get busy => _busy;
  bool _busy = false;

  Session? _session;

  /// From the sign-in kept on this browser, renewed, or a new one: through Cloudflare Access
  /// where the server signs in through it, else the email form.
  ///
  /// A kept sign-in that cannot be renewed is not forgotten: the next sign-in replaces it.
  /// Rejected: clearing it on any refusal, since the server unreachable for a moment would
  /// then sign the member out.
  ///
  /// Access is asked first, and the email form is for a server that answers it is not behind
  /// Access (D51). Rejected: a setting in the page saying which, which a server that changed
  /// would contradict; the server is the one that knows.
  Future<void> start() => _run(() async {
    final kept = store.read();
    if (kept == null) return _anew();
    final Session renewed;
    try {
      renewed = await door.refresh(kept);
    } on Refused catch (e) {
      return _anew(
        'The sign-in kept on this browser, as ${kept.email}, was not renewed: ${e.message}. '
        'Sign in again.',
      );
    }
    store.write(renewed);
    await _open(renewed);
  });

  /// Whether the member signed in through Access, so signing out does not offer a form the
  /// server would refuse.
  bool _byAccess = false;

  /// A new sign-in: through Access, or the email form, after [why].
  ///
  /// A refusal through Access is the end of the way in, with the server's reason: the email
  /// form would be refused too, as a server behind Access mails no code.
  Future<void> _anew([String? why]) async {
    final Session? session;
    try {
      session = await door.throughAccess();
    } on Refused catch (e) {
      return _go(Barred(e.message));
    }
    if (session == null) return _go(AskingEmail(why));
    _byAccess = true;
    store.write(session);
    await _open(session);
  }

  /// Renews the session the canvas is open as, and keeps the renewed one: run every
  /// [SignIn.renewAfter] while a member is signed in, so a canvas left open overnight is still
  /// signed in in the morning. Before 0.5.26 the session was renewed only as the page loaded,
  /// and a page open for a day was refused from then on.
  ///
  /// Renewed from the session [_current] gives, so a renewal another tab made is renewed in
  /// turn rather than refused. A renewal refused is let be: the session ran out, which the
  /// canvas's next request says, or the server could not be reached, and the next renewal
  /// tries again. Rejected: sending the member to the sign-in on a refused renewal, which a
  /// server out of reach for a moment would do to every open canvas.
  Future<void> renew() async {
    final held = _session;
    if (held == null) return;
    final Session renewed;
    try {
      renewed = await door.refresh(_current(held));
    } on Refused {
      return;
    }
    // Signed out, or in as someone else, while it was out: the renewal is not theirs.
    if (_session?.userId != held.userId) return;
    store.write(renewed);
    _session = renewed;
  }

  /// The session to make a request as: the one kept on this browser when it is the same
  /// member's, since another tab's renewal replaced the one this tab held; else the one held,
  /// or [fallback] once nobody is.
  ///
  /// Read at each request, which is what lets every tab open on this browser keep working
  /// while any one of them renews: each renewal revokes the token it replaced.
  Session _current(Session fallback) {
    final held = _session ?? fallback;
    final kept = store.read();
    return kept != null && kept.userId == held.userId ? kept : held;
  }

  @override
  void dispose() {
    _renewing?.cancel();
    super.dispose();
  }

  /// Mails a code to [email].
  Future<void> sendCode(String email) => _run(() async {
    final address = email.trim();
    if (!address.contains('@')) return _go(const AskingEmail('That is not an email address.'));
    try {
      await door.requestCode(address);
      _go(AskingCode(address));
    } on Refused catch (e) {
      _go(AskingEmail(e.message));
    }
  });

  /// Signs in with [code], the one mailed for the step now asked.
  Future<void> signIn(String code) => _run(() async {
    final asking = _step;
    if (asking is! AskingCode) throw StateError('no code was asked for');
    final Session session;
    try {
      session = await door.withCode(asking.email, code);
    } on Refused catch (e) {
      return _go(AskingCode(asking.email, e.message));
    }
    store.write(session);
    await _open(session);
  });

  /// Opens [place], one of those [Choosing] lists, as its link would open it.
  Future<void> choose(GalleyPlace place) => _run(() async {
    final session = _session;
    final choosing = _step;
    if (session == null || choosing is! Choosing || !choosing.places.contains(place)) {
      throw StateError('no galley is being chosen');
    }
    _enter(session, place);
  });

  /// Joins the galley as [alias], by the open invite.
  Future<void> join(String alias) => _run(() async {
    final session = _session;
    final asking = _step;
    final galley = galleyOf(address.uri);
    if (session == null || asking is! AskingAlias || galley == null) {
      throw StateError('no invite is being taken');
    }
    final name = alias.trim();
    if (name.isEmpty) return _go(AskingAlias(asking.email, 'Say what to sign your marks with.'));
    try {
      await door.join(session, galley, alias: name);
    } on Refused catch (e) {
      return _go(AskingAlias(asking.email, e.message));
    }
    await _open(session);
  });

  /// Back to the email form, from asking for a code.
  void back() => _go(const AskingEmail());

  /// Forgets the sign-in on this browser.
  void signOut() {
    final email = _session?.email;
    _renewing?.cancel();
    _renewing = null;
    store.clear();
    _session = null;
    _go(_byAccess && email != null ? SignedOut(email) : const AskingEmail());
  }

  /// Tries the galley again as the member signed in, or from the start when nobody is: after
  /// signing out through Access, that is signing in again.
  Future<void> retry() => switch (_session) {
    final s? => _run(() => _open(s)),
    null => start(),
  };

  /// Into the galley the address names, as [session]'s user, or to the galleys they stand in
  /// when it names none.
  Future<void> _open(Session session) async {
    _session = session;
    _renewing ??= _every(SignIn.renewAfter, renew);
    final galley = galleyOf(address.uri);
    if (galley == null) return _find(session);
    final Standing standing;
    try {
      standing = await door.standing(session, galley);
    } on Refused catch (e) {
      return _go(
        Barred(
          'The server did not say whether ${session.email} is in this galley: '
          '${e.message}',
        ),
      );
    }
    _land(session, galley, standing);
  }

  /// At the bare address: the galleys [session]'s user stands in, entered when there is one.
  ///
  /// One is entered whatever the standing, so a revoked member, or one only invited, is told
  /// or asked there what its link would tell or ask them. Rejected: listing a single galley,
  /// a choice of one; and leaving out the revoked, who would then be told they are in no
  /// galley, which is not so.
  Future<void> _find(Session session) async {
    final List<GalleyPlace> places;
    try {
      places = await door.places(session);
    } on Refused catch (e) {
      return _go(
        Barred('The server did not say which galleys ${session.email} is in: ${e.message}'),
      );
    }
    switch (places) {
      case []:
        _go(
          Barred(
            '${session.email} is not in a galley on this server, and has no invite to one. '
            'Ask the galley\'s owner to invite you, or for its link, which ends in '
            '?$galleyParameter=<id>.',
          ),
        );
      case [final only]:
        _enter(session, only);
      case _:
        _go(Choosing(places));
    }
  }

  /// Into [place], its id written into the address as its link would have it, where the
  /// server said the user stands when it listed it.
  void _enter(Session session, GalleyPlace place) {
    final page = address.uri;
    address.replace(
      page.replace(queryParameters: {...page.queryParametersAll, galleyParameter: place.galley}),
    );
    _land(session, place.galley, place.standing);
  }

  /// Where [standing] in [galley] leads.
  void _land(Session session, String galley, Standing standing) {
    _go(switch (standing) {
      Joined(:final member) => Entered(
        CanvasModel.signedIn(
          door.galley(() => _current(session), galley),
          SignedIn(
            email: session.email,
            alias: member.alias,
            signOut: signOut,
            owns: member.role == MemberRole.owner,
          ),
          now: now,
        ),
      ),
      RevokedFrom() => Barred(
        '${session.email}\'s access to this galley was revoked by its owner. What they wrote '
        'is kept.',
      ),
      InvitedTo() => AskingAlias(session.email),
      Outside() => Barred(
        '${session.email} is not a member of this galley, and has no invite to it. Ask its '
        'owner to invite you: `galley invite ${session.email}`.',
      ),
    });
  }

  Future<void> _run(Future<void> Function() step) async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      await step();
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  // A canvas left behind is not disposed: a load it began may still finish and notify, which a
  // disposed ChangeNotifier refuses. It holds no resource but its listeners, which go with
  // its page.
  void _go(EntryStep next) {
    _step = next;
    notifyListeners();
  }
}
