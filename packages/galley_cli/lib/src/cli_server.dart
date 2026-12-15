part of 'cli.dart';

// The commands of a galley on a server (docs/DESIGN.md D15, "The commands follow the
// galley"): signing in, linking `.galley/` to a server's galley, pushing a round, and the
// owner's invites. Once linked, `mark`, `pull`, `answer`, `verify`, `reopen` and `withdraw`
// act on the server through `_GalleyCommand.acting`.

/// Where this user's sign-ins are kept: `sessions` in the galley cache.
SessionStore _sessions(GalleyContext c) => switch (cacheDirectory(c.environment)) {
  final root? => SessionStore('$root/sessions'),
  null => throw const Refused.environment(
    'there is nowhere to keep a sign-in: set GALLEY_CACHE, or HOME',
  ),
};

/// Where files read from a server are kept for the commands after this one: `files` in the
/// galley cache, or nowhere when there is no cache, and every command fetches them.
FileCache? _files(GalleyContext c) => switch (cacheDirectory(c.environment)) {
  final root? => FileCacheDirectory('$root/files'),
  null => null,
};

/// The session for [url], renewed when it is due ([KeptSession.dueAt]), and refused with what
/// to run when there is none or it has run out.
///
/// A command renews the session as it starts, through the connection it then uses, so a
/// user who runs a command at least once a day stays signed in. Before 0.5.26 nothing
/// renewed a session, and every user signed in again each day: the token runs out a day
/// after it was issued, unless the server says otherwise.
///
/// A renewal that fails other than by the session having run out (the server unreachable,
/// or busy) is not the command's failure: the session it has is used as it is, and is
/// renewed by the next command.
Future<Session> _signedIn(GalleyContext c, Uri url) async {
  final sessions = _sessions(c);
  final kept =
      sessions.kept(url) ??
      (throw Refused.environment(
        'you are not signed in to $url: `galley login $url --email <you>`',
      ));
  final now = c.now();
  if (!kept.dueAt(now)) return c._signedInAs[url] = kept.session;
  final Session renewed;
  try {
    renewed = await SignIn(c.connection(url).auth).refresh(kept.session);
  } on Refused catch (e) {
    if (!SignIn.isRanOut(e)) return c._signedInAs[url] = kept.session;
    // Another command renewing the same session at the same time replaced it, and this
    // renewal found it gone: the session that command kept is good.
    if (sessions.read(url) case final other? when other.token != kept.session.token) {
      return c._signedInAs[url] = other;
    }
    throw Refused.environment(
      'your sign-in to $url has run out: `galley login $url --email ${kept.session.email}`',
    );
  }
  sessions.write(url, renewed, at: now);
  return c._signedInAs[url] = renewed;
}

/// [e]'s message, and when it is a server no longer taking the session a command signed in
/// with, what to do about it.
///
/// Two reasons a session stops being taken while a command runs. It ran out: then the user
/// signs in again. Or another galley command renewed it, which replaces the token (zonai
/// revokes the one it renews): then the session kept now is good, and running the command
/// again uses it. Told apart by whether the session kept is still the one this command used.
String _refusalSaid(GalleyContext c, Refused e) {
  if (!SignIn.isRanOut(e)) return e.message;
  for (final MapEntry(key: url, value: used) in c._signedInAs.entries) {
    final Session? now;
    try {
      now = _sessions(c).read(url);
    } on Refused {
      break;
    }
    if (now != null && now.token != used.token) {
      return '${e.message}. Another galley command renewed your sign-in to $url while this one '
          'ran: run this one again';
    }
    return '${e.message}: `galley login $url --email ${used.email}`';
  }
  return e.message;
}

/// A linked galley, opened: the server's galley as the signed-in user, and their membership.
final class _Linked {
  _Linked(this.galley, this.member);

  /// [link]'s galley as the user signed in to its server, who must be a member of it, and not
  /// revoked.
  static Future<_Linked> open(GalleyContext c, ServerLink link) async {
    final session = await _signedIn(c, link.url);
    final store = c.connection(link.url).as(session);
    final account = ServerAccount(store);
    final member = switch (await account.standingIn(link.galley)) {
      Joined(:final member) => member,
      RevokedFrom() => throw Refused.missing(
        '${session.email}\'s access to galley ${link.galley} on ${link.url} was revoked by its '
        'owner',
      ),
      InvitedTo() => throw Refused.missing(
        '${session.email} is invited to galley ${link.galley} on ${link.url}, and has not joined '
        'it: `galley link ${link.url} --galley ${link.galley} --alias <your name>`',
      ),
      Outside() => throw Refused.missing(
        '${session.email} is not a member of galley ${link.galley} on ${link.url}',
      ),
    };
    return _Linked(
      ServerGalley(store, galleyId: link.galley, now: c.now, cache: _files(c)),
      member,
    );
  }

  final ServerGalley galley;
  final Member member;

  /// Refused unless the member is the galley's owner, naming what only an owner does.
  void mustOwn(String what) {
    if (member.role != MemberRole.owner) {
      throw Refused.invalid('only the galley\'s owner $what; ${member.alias} is a reviewer');
    }
  }
}

/// A command that needs the galley to be linked.
abstract class _LinkedCommand extends _GalleyCommand {
  _LinkedCommand(super.c);

  /// The link, refused with what to run when there is none.
  ServerLink get requireLink =>
      link ??
      (throw const Refused.invalid(
        'this galley is not linked to a server: `galley link <url> --galley <id>` links it',
      ));

  /// The linked galley, opened.
  Future<_Linked> open() => _linked ??= _Linked.open(c, requireLink);
}

/// Signs in by the code the server mails, in one step where a person can type it, and in two
/// where nobody can: `--send` mails the code and stops, and `--code` signs in with it, asking
/// for no other. Where input is not a terminal ([GalleyContext.typed]), a login with neither is
/// a `--send`, and says how to finish.
///
/// Rejected: reading the code from input that is not a terminal, as a pipe would give it. The
/// code exists only once the server has mailed it, after the command started, so nothing piped
/// can hold it; and an input nobody types into may never end, so the prompt waited for good.
/// Also rejected: a code given by a variable in the environment, which a pane or an agent sets
/// no more easily than an argument. The code is good for minutes and for one sign-in, so its
/// being in a shell's history gives nothing a reader can use.
final class _Login extends _GalleyCommand {
  _Login(super.c) {
    argParser
      ..addOption(
        'email',
        help:
            'The email you were invited with. Not given, you sign in as the person Cloudflare '
            'Access says you are, where the server is behind it (GALLEY_ACCESS_TOKEN).',
        valueHelp: 'email',
      )
      ..addFlag(
        'send',
        negatable: false,
        help: 'Mail the code and stop. Finish with --code. Where nobody can type, the default.',
      )
      ..addOption(
        'code',
        help: 'Sign in with the code mailed by an earlier login, asking for no other.',
        valueHelp: 'code',
      );
  }

  @override
  String get name => 'login';

  @override
  String get invocation => 'galley login <url> [--email <email> [--send | --code <code>]]';

  @override
  String get description =>
      'Sign in to a Galley server by the code it mails you, or through Cloudflare Access where '
      'it is behind it. The sign-in is kept in your user cache, never in .galley/.';

  @override
  Future<int> run() async {
    final rest = _args.rest;
    if (rest.length != 1) throw UsageException('give the server\'s URL', usage);
    final url = serverUrl(rest.single);
    final email = _args.option('email');
    final given = _args.option('code');
    final send = _args.flag('send');
    if (given != null && send) throw UsageException('give --send or --code, not both', usage);
    final sign = SignIn(c.connection(url).auth);
    if (email == null || email.trim().isEmpty) {
      if (given != null || send) throw UsageException('--send and --code need --email', usage);
      return _throughAccess(url, sign);
    }
    final String? code;
    if (given != null) {
      code = given;
    } else {
      await sign.requestCode(email);
      // To err, so `out` stays what the command did. A code that never arrives is an email the
      // server has no user for: it answers the same, so as not to say who is invited.
      final sent = 'If $email is invited to a galley on $url, a code was sent to it.';
      if (send || !c.typed()) {
        c.err.writeln(sent);
        c.out.writeln(
          'Finish signing in with `galley login $url --email ${email.trim()} --code <code>`.',
        );
        return 0;
      }
      c.err.write('$sent Type the code: ');
      code = c.readLine();
    }
    if (code == null || code.trim().isEmpty) {
      throw const Refused.invalid('no code was given');
    }
    final session = await sign.withCode(email, code);
    _sessions(c).write(url, session, at: c.now());
    c.out.writeln('Signed in to $url as ${session.email}.');
    return 0;
  }

  /// No email given: through Cloudflare Access (D51), where the server signs in through it.
  /// A server that does not is a usage error, since then an email was needed after all.
  Future<int> _throughAccess(Uri url, SignIn sign) async {
    final session = await sign.auth.throughAccess();
    if (session == null) {
      throw UsageException(
        '--email is required: $url does not sign in through Cloudflare Access',
        usage,
      );
    }
    _sessions(c).write(url, session, at: c.now());
    c.out.writeln('Signed in to $url as ${session.email}, through Cloudflare Access.');
    return 0;
  }
}

final class _Link extends _GalleyCommand {
  _Link(super.c) {
    argParser
      ..addOption('galley', help: 'The galley\'s id on the server.', valueHelp: 'id')
      ..addOption('create', help: 'Make a galley with this name, owned by you.', valueHelp: 'name')
      ..addOption(
        'alias',
        help:
            'Your name in the galley, on everything you write: for --create, or to join one '
            'you were invited to.',
        valueHelp: 'name',
      );
  }

  @override
  String get name => 'link';

  @override
  String get invocation => 'galley link <url> (--galley <id> | --create <name>) [--alias <name>]';

  @override
  String get description =>
      'Link this galley to one on a server: from then on its commands act there, as you.';

  @override
  Future<int> run() async {
    final rest = _args.rest;
    if (rest.length != 1) throw UsageException('give the server\'s URL', usage);
    final url = serverUrl(rest.single);
    final (id, create, alias) = (
      _args.option('galley'),
      _args.option('create'),
      _args.option('alias'),
    );
    if ((id == null) == (create == null)) {
      throw UsageException('give one of --galley and --create', usage);
    }
    if (link case final l? when !(l.url == url && l.galley == id)) {
      throw Refused.conflict(
        'this galley is already linked to galley ${l.galley} on ${l.url}: `galley unlink` first',
      );
    }
    final session = await _signedIn(c, url);
    final account = ServerAccount(c.connection(url).as(session));
    final String galleyId;
    final String how;
    if (create != null) {
      if (alias == null) throw UsageException('--create needs --alias <your name>', usage);
      galleyId = await account.create(create, alias: alias);
      how = 'Made galley "$create" ($galleyId), which you own as $alias.';
    } else {
      galleyId = id!;
      how = switch (await account.standingIn(galleyId)) {
        Joined(:final member) => 'You are ${member.alias} in galley $galleyId.',
        RevokedFrom() => throw Refused.missing(
          'your access to galley $galleyId was revoked by its owner',
        ),
        Outside() => throw Refused.missing(
          '${session.email} is not a member of galley $galleyId on $url, and has no open '
          'invite to it',
        ),
        InvitedTo() when alias == null => throw UsageException(
          'you are invited to $galleyId: --alias <your name> joins it',
          usage,
        ),
        InvitedTo() => await _joined(account, galleyId, alias!),
      };
    }
    ServerLink(url, galleyId).write(galley.path);
    c.out
      ..writeln(how)
      ..writeln('Linked ${galley.path} to it on $url.')
      ..writeln('Its canvas: ${canvasLink(url, galleyId)}');
    if (galley.marks().isNotEmpty) {
      // Said, not done: importing a local galley's marks is not built (D15), and they are not
      // lost. `galley unlink` brings them back.
      c.err.writeln(
        'galley: the ${galley.marks().length} marks kept in ${galley.path} are not on the '
        'server, and the commands now act there. They are kept; `galley unlink` shows them '
        'again.',
      );
    }
    return 0;
  }
}

final class _Unlink extends _GalleyCommand {
  _Unlink(super.c);

  @override
  String get name => 'unlink';

  @override
  String get description =>
      'Unlink this galley from its server: its commands act on the directory again. Nothing '
      'on the server changes.';

  @override
  Future<int> run() async {
    final l = link;
    if (!ServerLink.remove(galley.path) || l == null) {
      c.out.writeln('${galley.path} was not linked.');
      return 0;
    }
    c.out.writeln('Unlinked ${galley.path} from galley ${l.galley} on ${l.url}.');
    return 0;
  }
}

final class _Push extends _LinkedCommand {
  _Push(super.c) {
    argParser
      ..addOption('test', defaultsTo: 'test/galley_test.dart', help: 'The app\'s galley test.')
      ..addOption(
        'flutter',
        defaultsTo: 'flutter',
        help: 'The flutter executable (one path, not a command).',
      )
      ..addFlag(
        'resume',
        negatable: false,
        help: 'Push the render a push that stopped kept, rather than rendering again.',
      );
    addFeature();
  }

  @override
  String get name => 'push';

  @override
  String get invocation => 'galley push [options] [-- <flutter test args>]';

  @override
  String get description =>
      'Render a new round, push it to the linked server, and carry every mark into it.';

  /// Where a push renders: kept until the round is finished on the server, so a push that
  /// stops can be finished without rendering again.
  String get _pending => '${galley.path}/push';

  @override
  Future<int> run() async {
    final linked = await open();
    linked.mustOwn('pushes a round');
    final pending = Directory(_pending);
    final rendered = File('${pending.path}/index.json').existsSync();
    // The galley test's exit, when this push rendered the round; a resumed push did not.
    int? exit;
    if (_args.flag('resume')) {
      // Rejected: naming it again here. The push may have begun on the server, with the
      // manifest that lists the feature it was rendered for, and a resume finishes that push.
      if (featureGiven) {
        throw UsageException(
          'a resumed push sends the feature its render was named for: leave out --feature and '
          'its links',
          usage,
        );
      }
      if (!rendered) throw Refused.missing('there is no render kept in ${pending.path} to push');
    } else {
      final named = feature;
      if (rendered) {
        throw Refused.conflict(
          'a push stopped, and its render is kept in ${pending.path}. `galley push --resume` '
          'pushes it; remove the directory to render anew',
        );
      }
      // A mark that does not read refuses the push (RoundPush), so it is asked before the
      // render, which takes minutes, rather than after it, which would keep a render that
      // cannot be pushed until the mark is mended. RoundPush asks again: the marks may change
      // while this renders.
      (await linked.galley.marks()).whole;
      // A render with no index.json never finished, so no push began from it: it is replaced.
      if (pending.existsSync()) pending.deleteSync(recursive: true);
      exit = await c
          .renderer(
            app: app,
            test: _args.option('test')!,
            flutter: _args.option('flutter')!,
            testArgs: _args.rest,
          )
          .render(pending.path);
      if (!File('${pending.path}/index.json').existsSync()) {
        throw Refused.environment(
          'the render did not finish: the galley test exited $exit and wrote no index.json. '
          '${noRoundWhy(exit)}. What it did write is in ${pending.path}, and the next push '
          'replaces it.',
        );
      }
      if (named != null) GalleyDirectory.writeFeature(pending.path, named);
    }

    final stored = await GalleyDirectory.readRendered(pending.path, 'the render');
    final files = await pushFilesOf(pending.path);
    c.out.writeln('Pushing ${files.length} files to ${requireLink.url}');
    final Pushed pushed;
    try {
      pushed = await RoundPush(linked.galley).push(
        frames: [for (final f in stored.frames) f.record.key],
        files: files,
        round: stored.round,
      );
    } on Refused catch (e) {
      throw _kept(e, 'The render is kept in ${pending.path}; `galley push --resume` sends it.');
    }
    pending.deleteSync(recursive: true);

    final errors = stored.frames.where((f) => f.record.status == FrameStatus.error).length;
    c.out.writeln(
      'Round ${pushed.number}${pushed.resumed ? ', which an earlier push began,' : ''}: '
      '${stored.frames.length} of ${stored.manifest.planned} planned frames, $errors errors. '
      '${_Pack._provenance(stored.provenance)}',
    );
    if (_Pack._featureLine(stored) case final line?) c.out.writeln(line);
    c.out.writeln(_Pack._placementCounts(pushed.carried));
    for (final p in pushed.carried) {
      c.out.writeln('  ${p.mark.id}  ${p.placement.name}  ${p.frame}');
    }
    if (exit != null) {
      if (_Pack._exitNote(exit, errors, done: 'pushed') case final note?) c.out.writeln(note);
    }
    return 0;
  }

  /// [e] with [more] said after it, as the same kind of refusal.
  static Refused _kept(Refused e, String more) {
    final message = '${e.message}. $more';
    return switch (e.kind) {
      RefusalKind.invalid => Refused.invalid(message),
      RefusalKind.missing => Refused.missing(message),
      RefusalKind.conflict => Refused.conflict(message),
      RefusalKind.environment => Refused.environment(message),
      RefusalKind.damaged => Refused.damaged(message),
    };
  }
}

final class _Invite extends _LinkedCommand {
  _Invite(super.c);

  @override
  String get name => 'invite';

  @override
  String get invocation => 'galley invite <email>';

  @override
  String get description =>
      'Invite a reviewer to the linked galley. They sign in by a code mailed to them, and '
      'join under a name they choose.';

  @override
  Future<int> run() async {
    final rest = _args.rest;
    if (rest.length != 1) throw UsageException('give the email to invite', usage);
    final linked = await open();
    linked.mustOwn('invites');
    final l = requireLink;
    await GalleyMembers(linked.galley.store, galleyId: l.galley).invite(rest.single);
    c.out
      ..writeln('Invited ${rest.single.trim().toLowerCase()} to galley ${l.galley}.')
      ..writeln(
        'They open ${canvasLink(l.url, l.galley)} and sign in with that email; or, with the '
        'CLI, run `galley login ${l.url} --email <theirs>`, then '
        '`galley link ${l.url} --galley ${l.galley} --alias <their name>`.',
      );
    return 0;
  }
}

final class _Members extends _LinkedCommand {
  _Members(super.c);

  @override
  String get name => 'members';

  @override
  String get description => 'The linked galley\'s members: their aliases, roles, and access.';

  @override
  Future<int> run() async {
    final linked = await open();
    final members = await GalleyMembers(
      linked.galley.store,
      galleyId: requireLink.galley,
    ).members();
    for (final m in members) {
      c.out.writeln('${m.alias}  ${m.role.name}${m.revoked ? '  revoked' : ''}');
    }
    return 0;
  }
}

final class _Revoke extends _LinkedCommand {
  _Revoke(super.c) {
    argParser.addFlag('restore', negatable: false, help: 'Give their access back.');
  }

  @override
  String get name => 'revoke';

  @override
  String get invocation => 'galley revoke <alias> [--restore]';

  @override
  String get description =>
      'Take a reviewer\'s access to the linked galley away. What they wrote is kept, signed.';

  @override
  Future<int> run() async {
    final rest = _args.rest;
    if (rest.length != 1) throw UsageException('give the reviewer\'s alias', usage);
    final linked = await open();
    linked.mustOwn('revokes a reviewer');
    final restore = _args.flag('restore');
    final m = await GalleyMembers(
      linked.galley.store,
      galleyId: requireLink.galley,
    ).setRevoked(rest.single, revoked: !restore);
    c.out.writeln(
      restore ? '${m.alias} has their access back.' : '${m.alias}\'s access is revoked.',
    );
    return 0;
  }
}

/// A command on a server's grants (docs/DESIGN.md D38), which are the server's, not a
/// galley's: it acts on `--server`, or else on the server this galley is linked to.
///
/// Rejected: `--server` alone, which an operator in a linked galley types for nothing; and the
/// server of the last sign-in, which acts on whichever server was signed in to last, not the one
/// the operator has in mind.
abstract class _GrantsCommand extends _GalleyCommand {
  _GrantsCommand(super.c) {
    argParser.addOption(
      'server',
      help: 'The server\'s URL. By default, the server this galley is linked to.',
      valueHelp: 'url',
    );
  }

  /// The server named, refused with usage when there is none.
  Uri get server => switch ((_args.option('server'), link)) {
    (final named?, _) => serverUrl(named),
    (null, final l?) => l.url,
    (null, null) => throw UsageException(
      'give --server <url>: this galley is not linked to a server',
      usage,
    ),
  };

  /// The server's grants, as the user signed in to it.
  Future<ServerGrants> grants() async {
    final url = server;
    final session = await _signedIn(c, url);
    return ServerGrants(c.connection(url).as(session));
  }

  /// [g] on one line: who, their role, who gave it and when, and whether it was revoked.
  static String line(Grant g) =>
      '${g.who}  ${g.role.name}  by ${g.by}  ${g.created.toUtc().toIso8601String()}'
      '${g.revoked ? '  revoked' : ''}';
}

final class _Grant extends _GrantsCommand {
  _Grant(super.c) {
    argParser.addFlag(
      'admin',
      negatable: false,
      help: 'Let them grant and revoke too. Only for one person, by their email.',
    );
  }

  @override
  String get name => 'grant';

  @override
  String get invocation => 'galley grant <email|@domain> [--admin] [--server <url>]';

  @override
  String get description =>
      'Let an email, or everyone at a domain, sign up uninvited and make galleys on the '
      'server, with no restart. Only an admin grants.';

  @override
  Future<int> run() async {
    final rest = _args.rest;
    if (rest.length != 1) throw UsageException('give an email, or @ and a domain', usage);
    final role = _args.flag('admin') ? GrantRole.admin : GrantRole.maker;
    // Refused before anything is asked of the server, in the words the server would use.
    Grants.whoOf(rest.single);
    final g = await (await grants()).grant(rest.single, role: role);
    c.out.writeln('Granted ${g.who} ${g.role.name} on $server.');
    return 0;
  }
}

final class _Ungrant extends _GrantsCommand {
  _Ungrant(super.c);

  @override
  String get name => 'ungrant';

  @override
  String get invocation => 'galley ungrant <email|@domain> [--server <url>]';

  @override
  String get description =>
      'Revoke a grant: from the next request, its holder makes no galley and an uninvited one '
      'no longer signs up. The galleys they made stay theirs, and the grant stays listed.';

  @override
  Future<int> run() async {
    final rest = _args.rest;
    if (rest.length != 1) throw UsageException('give an email, or @ and a domain', usage);
    Grants.whoOf(rest.single);
    final revoked = await (await grants()).ungrant(rest.single);
    c.out.writeln('Revoked ${revoked.first.who}\'s grant on $server.');
    return 0;
  }
}

final class _GrantsList extends _GrantsCommand {
  _GrantsList(super.c);

  @override
  String get name => 'grants';

  @override
  String get invocation => 'galley grants [--server <url>]';

  @override
  String get description =>
      'Every grant on the server, revoked ones too: who, their role, who gave it, and when. '
      'Only an admin reads them.';

  @override
  Future<int> run() async {
    if (_args.rest.isNotEmpty) throw UsageException('grants takes no arguments', usage);
    final all = await (await grants()).list();
    if (all.isEmpty) c.out.writeln('No grants on $server.');
    for (final g in all) {
      c.out.writeln(_GrantsCommand.line(g));
    }
    return 0;
  }
}

Future<String> _joined(ServerAccount account, String galleyId, String alias) async {
  await account.join(galleyId, alias: alias);
  return 'Joined galley $galleyId as $alias.';
}
