@Tags(['live'])
library;

import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:test/test.dart';
import 'package:wendelin_integrations/wendelin_integrations.dart';

// Live-Test gegen die DB Timetables API mit eigenem Zugang (Free-Plan),
// höchstens fünf Anfragen. Zugang aus der lokalen env-Datei (nicht im Repo):
//   set -a; . <datei>; set +a   # DB_CLIENT_ID, DB_API_KEY
//   dart test -t live --run-skipped test/live/transit_db_live_test.dart
// Werte nie ausgeben.

final class _EnvSecrets implements DbTimetablesSecrets {
  @override
  Future<DbTimetablesAccess?> access() async {
    final id = Platform.environment['DB_CLIENT_ID'] ?? '';
    final key = Platform.environment['DB_API_KEY'] ?? '';
    if (id.isEmpty || key.isEmpty) return null;
    return DbTimetablesAccess(clientId: id, apiKey: key);
  }
}

void main() {
  final client = http.Client();
  tearDownAll(client.close);
  final service = DbTimetablesService(client, secrets: _EnvSecrets());
  final missing =
      (Platform.environment['DB_CLIENT_ID'] ?? '').isEmpty ||
      (Platform.environment['DB_API_KEY'] ?? '').isEmpty;

  test('findStation Hamburg Hbf und Tafel der nächsten Stunde', () async {
    final station = await service.findStation('Hamburg Hbf');
    expect(station, isNotNull);
    expect(sameStationName(station!.name, 'Hamburg Hbf'), isTrue);
    final now = DateTime.now().toUtc();
    final board = await service.board(
      station.eva,
      now,
      now.add(const Duration(minutes: 50)),
    );
    expect(board, isNotEmpty);
    expect(board.first.category, isNotEmpty);
    expect(board.first.number, isNotEmpty);
  }, skip: missing ? 'DB_CLIENT_ID/DB_API_KEY fehlen' : false);
}
