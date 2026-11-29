/// Galley's front door as revali serves it: the adapter between revali's requests and answers
/// and the door's ([RevaliExchange]), and what the app tells revali ([OriginOnly],
/// [ProblemCheck]). Apart from `galley_front.dart`, whose door knows no framework.
library;

export 'src/revali_adapter.dart';
