import 'package:flutter/foundation.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

/// Settings of „Bahn und Nahverkehr“: address of the MOTIS service, home
/// stop and whether the device position is used (no secrets).
@immutable
final class TransitConfig {
  /// Creates a configuration.
  const TransitConfig({
    this.baseUrl = defaultBaseUrl,
    this.homeStop,
    this.useGps = false,
  });

  /// Decodes [toJson]; missing fields get their default. Throws
  /// [FormatException] for fields of the wrong type.
  factory TransitConfig.fromJson(Map<String, Object?> json) {
    final baseUrl = json['baseUrl'];
    if (baseUrl != null && baseUrl is! String) {
      throw const FormatException('transit: baseUrl must be a string');
    }
    final home = json['homeStop'];
    if (home != null && home is! Map<String, Object?>) {
      throw const FormatException('transit: homeStop must be an object');
    }
    final useGps = json['useGps'];
    if (useGps != null && useGps is! bool) {
      throw const FormatException('transit: useGps must be a bool');
    }
    final url = (baseUrl as String?)?.trim();
    return TransitConfig(
      baseUrl: url == null || !isValidBaseUrl(url) ? defaultBaseUrl : url,
      homeStop: home == null
          ? null
          : _stopFromJson(home as Map<String, Object?>),
      useGps: useGps as bool? ?? false,
    );
  }

  /// Public Transitous instance.
  static const defaultBaseUrl = 'https://api.transitous.org';

  /// Whether [url] is a usable service address: `https://` with a host.
  static bool isValidBaseUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment &&
        uri.userInfo.isEmpty;
  }

  /// Address of the MOTIS service (`https://`).
  final String baseUrl;

  /// Stop used when the question names none and no position is known.
  final TransitStop? homeStop;

  /// Whether a question without a stop uses the device position (before
  /// the home stop). Independent of the `location` integration.
  final bool useGps;

  /// [baseUrl] as URI.
  Uri get baseUri => Uri.parse(baseUrl);

  /// A copy with another [baseUrl], [homeStop] ([clearHomeStop] removes it)
  /// or [useGps].
  TransitConfig copyWith({
    String? baseUrl,
    TransitStop? homeStop,
    bool clearHomeStop = false,
    bool? useGps,
  }) => TransitConfig(
    baseUrl: baseUrl ?? this.baseUrl,
    homeStop: clearHomeStop ? null : homeStop ?? this.homeStop,
    useGps: useGps ?? this.useGps,
  );

  /// JSON for the settings.
  Map<String, Object?> toJson() => {
    'baseUrl': baseUrl,
    if (homeStop case final s?)
      'homeStop': {'id': s.id, 'name': s.name, 'lat': s.lat, 'lon': s.lon},
    'useGps': useGps,
  };

  static TransitStop _stopFromJson(Map<String, Object?> json) {
    final id = json['id'];
    final name = json['name'];
    final lat = json['lat'];
    final lon = json['lon'];
    if (id is! String || name is! String || lat is! num || lon is! num) {
      throw const FormatException('transit: homeStop incomplete');
    }
    return TransitStop(
      id: id,
      name: name,
      lat: lat.toDouble(),
      lon: lon.toDouble(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TransitConfig &&
      other.baseUrl == baseUrl &&
      other.homeStop == homeStop &&
      other.useGps == useGps;

  @override
  int get hashCode => Object.hash(baseUrl, homeStop, useGps);
}
