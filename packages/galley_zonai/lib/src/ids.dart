import 'package:zonai_schema/zonai_schema.dart' as z;

/// A row's id, one type per table, so a round's id is never passed where a mark's is meant.
///
/// The suffix ends every id the server makes (`abc123_rd`), which says in a log what an id is
/// of. A client may choose an id itself, as the owner's push does for a new galley so the
/// galley and its owner's membership are written in one batch: zonai keeps an id it is sent.
sealed class Id implements z.Id {
  const Id(this.value);

  @override
  final String value;

  @override
  bool operator ==(Object other) => other is z.Id && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => value;
}

/// A user's id.
final class UsersId extends Id {
  const UsersId(super.value);
  factory UsersId.generate() => UsersId(z.Id.generate('us'));
}

/// A galley's id.
final class GalleysId extends Id {
  const GalleysId(super.value);
  factory GalleysId.generate() => GalleysId(z.Id.generate('ga'));
}

/// A membership's id.
final class MembersId extends Id {
  const MembersId(super.value);
  factory MembersId.generate() => MembersId(z.Id.generate('me'));
}

/// An invite's id.
final class InvitesId extends Id {
  const InvitesId(super.value);
  factory InvitesId.generate() => InvitesId(z.Id.generate('in'));
}

/// A round's id.
final class RoundsId extends Id {
  const RoundsId(super.value);
  factory RoundsId.generate() => RoundsId(z.Id.generate('rd'));
}

/// A round's finish's id.
final class FinishesId extends Id {
  const FinishesId(super.value);
  factory FinishesId.generate() => FinishesId(z.Id.generate('fi'));
}

/// A round file's id.
final class FilesId extends Id {
  const FilesId(super.value);
  factory FilesId.generate() => FilesId(z.Id.generate('fl'));
}

/// A mark's id.
final class MarksId extends Id {
  const MarksId(super.value);
  factory MarksId.generate() => MarksId(z.Id.generate('mk'));
}

/// An event's id.
final class EventsId extends Id {
  const EventsId(super.value);
  factory EventsId.generate() => EventsId(z.Id.generate('ev'));
}

/// A visit's id.
final class VisitsId extends Id {
  const VisitsId(super.value);
  factory VisitsId.generate() => VisitsId(z.Id.generate('vi'));
}

/// A place tried's id.
final class TriesId extends Id {
  const TriesId(super.value);
  factory TriesId.generate() => TriesId(z.Id.generate('tr'));
}

/// A verdict's id.
final class VerdictsId extends Id {
  const VerdictsId(super.value);
  factory VerdictsId.generate() => VerdictsId(z.Id.generate('vd'));
}

/// A grant's id.
final class GrantsId extends Id {
  const GrantsId(super.value);
  factory GrantsId.generate() => GrantsId(z.Id.generate('gr'));
}
