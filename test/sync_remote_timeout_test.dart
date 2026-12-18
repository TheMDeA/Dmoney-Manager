/// A stalled Supabase request must end the sync cycle with a
/// named failure, never hang it forever (first sync on a fresh
/// device, 2026-11-23: "Syncing..." spun with no error, no log row
/// and a frozen pending count — the Dart http client has no
/// default timeout, and the launch pull's 30 s wrapper was the
/// only timeout in the sync path).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:dmoney_manager/core/services/sync_failure_mode.dart';
import 'package:dmoney_manager/core/services/sync_photos.dart';
import 'package:dmoney_manager/core/services/sync_remote.dart';

/// An http client whose requests never answer — the shape of a
/// stalled connection (captive portal, blackholed route, weak
/// signal), not a refused one.
class _HangingHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      Completer<http.StreamedResponse>().future;
}

class _RecordingHttpClient extends http.BaseClient {
  _RecordingHttpClient(this.handler);

  final Future<http.StreamedResponse> Function(http.BaseRequest request) handler;
  final requests = <({String method, Uri url, Map<String, String> headers, String body})>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request is http.Request ? request.body : '';
    requests.add((
      method: request.method,
      url: request.url,
      headers: Map<String, String>.from(request.headers),
      body: body,
    ));
    return handler(request);
  }
}

http.StreamedResponse _jsonResponse(
  http.BaseRequest request,
  int statusCode,
  Object? body,
) {
  final encoded = body == null ? '' : jsonEncode(body);
  return http.StreamedResponse(
    Stream.value(utf8.encode(encoded)),
    statusCode,
    request: request,
    headers: const {'content-type': 'application/json'},
  );
}

void main() {
  test('a stalled upsert times out instead of hanging the cycle', () async {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'fake-anon-key',
      httpClient: _HangingHttpClient(),
    );
    final remote = SupabaseSyncRemote(
      client,
      const Duration(milliseconds: 100),
    );
    Object? error;
    try {
      await remote.upsert('categories', [
        {'sync_id': 'x', 'owner_id': 'u', 'name': 'Food'},
      ]);
    } catch (e) {
      error = e;
    }
    expect(error, isA<SyncFatalException>());
    expect(error.toString(), contains('timed out'));
    expect(
      classifySyncError(error),
      SyncFailureMode.offline,
      reason: 'a timeout must read as offline, so the UI offers a retry',
    );
  });

  test('a stalled device list times out the same way', () async {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'fake-anon-key',
      httpClient: _HangingHttpClient(),
    );
    final remote = SupabaseSyncRemote(
      client,
      const Duration(milliseconds: 100),
    );
    await expectLater(
      remote.listDevices(),
      throwsA(
        isA<SyncFatalException>().having(
          (e) => e.message,
          'message',
          contains('timed out'),
        ),
      ),
    );
  });

  test('tombstone issues PATCH (UPDATE) with inFilter instead of partial UPSERT',
      () async {
    final httpClient = _RecordingHttpClient(
      (req) async => _jsonResponse(req, 204, null),
    );
    final remote = SupabaseSyncRemote(
      SupabaseClient(
        'https://example.supabase.co',
        'fake-anon-key',
        httpClient: httpClient,
      ),
    );
    await remote.tombstone(
      'transactions',
      ['tx-1', 'tx-2'],
      DateTime.utc(2026, 12, 1),
      'owner-1',
    );

    expect(httpClient.requests, hasLength(1));
    final req = httpClient.requests.single;
    expect(req.method, 'PATCH');
    expect(req.url.path, endsWith('/sync_records'));
    expect(req.url.queryParameters['table_name'], 'eq.transactions');
    expect(req.url.queryParameters['sync_id'], 'in.("tx-1","tx-2")');
    final payload = jsonDecode(req.body) as Map<String, dynamic>;
    expect(payload.keys, ['deleted_at']);
  });

  test('wipeServerData uses not.is.null and returns deleted row counts via select',
      () async {
    final httpClient = _RecordingHttpClient((req) async {
      if (req.method == 'DELETE') {
        return _jsonResponse(req, 200, [
          {'id': '1'},
        ]);
      }
      return _jsonResponse(req, 204, null);
    });
    final remote = SupabaseSyncRemote(
      SupabaseClient(
        'https://example.supabase.co',
        'fake-anon-key',
        httpClient: httpClient,
      ),
    );

    final result = await remote.wipeServerData(const []);

    final prefsDelete = httpClient.requests.firstWhere(
      (r) => r.method == 'DELETE' && r.url.path.endsWith('/sync_prefs'),
    );
    expect(prefsDelete.url.queryParameters['owner_id'], 'not.is.null');
    expect(prefsDelete.url.queryParameters['select'], 'owner_id');
    expect(result.deletedRows['sync_records'], 1);
    expect(result.deletedRows['devices'], 1);
    expect(result.deletedRows['sync_prefs'], 1);
  });

  test('PostgREST PGRST301 and Postgres 42501 are fatal authExpired errors',
      () async {
    for (final code in ['PGRST301', '42501']) {
      final httpClient = _RecordingHttpClient(
        (req) async => _jsonResponse(req, 401, {
          'code': code,
          'message': 'JWT expired or RLS denied',
        }),
      );
      final remote = SupabaseSyncRemote(
        SupabaseClient(
          'https://example.supabase.co',
          'fake-anon-key',
          httpClient: httpClient,
        ),
      );
      Object? caught;
      try {
        await remote.pull('accounts', null, 0, 100);
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<SyncFatalException>(), reason: 'code=$code');
      expect(
        classifySyncError(caught),
        SyncFailureMode.authExpired,
        reason: 'code=$code',
      );
    }
  });

  test('photoObjectKey starts with ownerId (no duplicate receipts/ prefix)', () {
    expect(
      photoObjectKey('owner-123', 'tx-456', 'photo-789'),
      'owner-123/tx-456/photo-789.jpg',
    );
  });
}
