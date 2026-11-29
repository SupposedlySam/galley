import 'dart:io';

import 'package:galley_front/galley_front.dart';
import 'package:galley_front/revali.dart';
import 'package:http/http.dart' as http;
import 'package:revali_router/revali_router.dart';

/// The front door as revali serves it: where it listens, whom it trusts to name a client, what
/// another origin is granted, and when it is ready, all as [FrontSettings] read them from the
/// environment. A setting that does not read stops the server before it listens, naming the
/// setting, rather than serving on a guess.
@App()
final class FrontApp extends AppConfig {
  /// The app the environment states.
  FrontApp() : this._(FrontSettings.from(Platform.environment));

  FrontApp._(this.settings) : super(host: settings.host, port: settings.port, prefix: '');

  /// The settings it serves.
  final FrontSettings settings;

  /// Who zonai is asked through, for every request the door passes or asks about.
  final _client = http.Client();

  late final FrontDoor _door = FrontDoor.serving(settings, _client);

  /// With no proxy to trust, the connection's address; behind one, its header's last address,
  /// the one the proxy itself wrote (revali's `TrustedProxy`, rightmost by default).
  @override
  TrustedProxy get trustedProxy => switch (settings.operator.proxyHeader) {
    final header? => TrustedProxy(headers: [header]),
    null => const TrustedProxy(),
  };

  @override
  CorsPolicy get cors => OriginOnly(settings.origin);

  /// Ready when zonai is: a door that cannot reach zonai serves no reviewer, while one whose
  /// relay is down still serves those signed in (`FrontStatus`).
  @override
  HealthSettings get health => HealthSettings(checks: [ProblemCheck('zonai', _door.zonai.problem)]);

  @override
  Future<void> configureDependencies(DI di) async => di.registerSingleton<FrontDoor>(_door);

  @override
  Future<void> onServerStopped() async => _client.close();
}
