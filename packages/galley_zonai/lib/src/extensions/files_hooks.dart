import 'package:galley_zonai/src/galley/galley_facts.dart';
import 'package:galley_zonai/src/schemas/files.dart';
import 'package:zonai_schema/zonai_schema.dart';

FilesHooks main() => FilesHooks();

/// A round's file: listed by its manifest, with its hash and size, once, before the round is
/// finished. The row says the round holds the file; the bytes are stored by their hash, and
/// the front door checks the hash of what it stores.
final class FilesHooks extends Extension<RoundFileRow> {
  FilesHooks() : super(files);

  @override
  Future<void> beforeCreate(RoundFileRow object, Jwt? jwt) async {
    final facts = GalleyFacts(object.galley.value);
    final round = await GalleyFacts.row('rounds', object.round.value);
    judged({
      'write': 'file',
      'round': {
        'finished': (await facts.finished).contains(round['id']),
        'manifest': round['manifest'],
      },
      'path': object.path,
      'sha256': object.sha256,
      'size': object.size,
      'existing': [
        for (final f in await GalleyFacts.rows('files', Eq('round', object.round.value))) f['path'],
      ],
    });
  }
}
