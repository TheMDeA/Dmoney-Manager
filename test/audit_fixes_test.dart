import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dmoney_manager/core/services/app_prefs.dart';
import 'package:dmoney_manager/core/services/backup_service.dart';
import 'package:dmoney_manager/core/services/category_suggester.dart';
import 'package:dmoney_manager/core/services/receipt_ocr.dart';
import 'package:dmoney_manager/core/services/subscription_detector.dart';
import 'package:dmoney_manager/core/services/sync_orchestrator.dart';
import 'package:dmoney_manager/core/services/sync_remote.dart';
import 'package:dmoney_manager/core/services/update_service.dart';
import 'package:dmoney_manager/core/utils/recurring_dates.dart';
import 'package:dmoney_manager/data/database/app_database.dart';
import 'package:dmoney_manager/features/home/widgets/ai_insight_card.dart';
import 'package:dmoney_manager/features/lock/lock_screen.dart';
import 'package:dmoney_manager/l10n/app_localizations.dart';
import 'package:dmoney_manager/state/providers.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRangeClient extends http.BaseClient {
  _FakeRangeClient(this.payload);

  final List<int> payload;
  String? lastRange;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    lastRange = request.headers['range'] ?? request.headers['Range'];
    if (lastRange == 'bytes=512-') {
      final remaining = payload.sublist(512);
      return http.StreamedResponse(
        Stream.value(remaining),
        206,
        contentLength: remaining.length,
        headers: {'content-range': 'bytes 512-1023/1024'},
        request: request,
      );
    }
    return http.StreamedResponse(
      Stream.value(payload),
      200,
      contentLength: payload.length,
      request: request,
    );
  }
}

class _NoopRemote implements SyncRemote {
  @override
  Future<void> upsert(String table, List<Map<String, dynamic>> rows) async {}

  @override
  Future<void> tombstone(
    String table,
    List<String> syncIds,
    DateTime deletedAt,
    String ownerId,
  ) async {}

  @override
  Future<List<Map<String, dynamic>>> pull(
    String table,
    String? updatedAfter,
    int offset,
    int limit,
  ) async => [];

  @override
  Future<void> uploadPhoto(String key, File file) async {}

  @override
  Future<Uint8List> downloadPhoto(String key) async => Uint8List(0);

  @override
  Future<void> deletePhotoObject(String key) async {}

  @override
  Future<Map<String, dynamic>?> fetchRow(String table, String syncId) async =>
      null;

  @override
  Future<int> countRows(String table) async => 0;

  @override
  Future<void> upsertDevice(Map<String, dynamic> row) async {}

  @override
  Future<List<Map<String, dynamic>>> listDevices() async => [];

  @override
  Future<Map<String, dynamic>?> fetchPrefs() async => null;

  @override
  Future<void> upsertPrefs(Map<String, dynamic> row) async {}

  @override
  Future<ServerWipeResult> wipeServerData(List<String> photoKeys) async =>
      const ServerWipeResult(
        deletedRows: {},
        photosRemoved: 0,
        photosAttempted: 0,
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppPrefs PIN & prefs hardening', () {
    test('uses salted PBKDF2-HMAC-SHA256 for PIN hashing', () async {
      SharedPreferences.setMockInitialValues({});
      await AppPrefs.init();
      await AppPrefs.setPin('1234');
      final prefs = await SharedPreferences.getInstance();
      final hash1 = prefs.getString('pinHash');

      expect(hash1, isNotNull);
      expect(hash1, startsWith('pbkdf2:60000:'));
      expect(AppPrefs.verifyPin('1234'), isTrue);
      expect(AppPrefs.verifyPin('9999'), isFalse);

      await AppPrefs.setPin('1234');
      final hash2 = prefs.getString('pinHash');
      expect(hash2, isNotNull);
      expect(hash2, isNot(equals(hash1)));
      expect(AppPrefs.verifyPin('1234'), isTrue);
    });

    test('accepts legacy SHA-256 hash and transparently upgrades to PBKDF2', () async {
      final legacyHash = sha256.convert(utf8.encode('dmoney::4321')).toString();
      SharedPreferences.setMockInitialValues({'pinHash': legacyHash});
      await AppPrefs.init();

      expect(AppPrefs.verifyPin('4321'), isTrue);
      expect(AppPrefs.verifyPin('0000'), isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      final prefs = await SharedPreferences.getInstance();
      final upgraded = prefs.getString('pinHash');
      expect(upgraded, isNotNull);
      expect(upgraded, startsWith('pbkdf2:'));
      expect(AppPrefs.verifyPin('4321'), isTrue);
    });

    test('pruneOldBudgetNotifiedKeys drops older months and keeps current/other keys', () async {
      SharedPreferences.setMockInitialValues({
        'budgetNotified_1_2026-10_80': true,
        'budgetNotified_2_2026-11_100': true,
        'budgetNotified_1_2026-12_80': true,
        'currencyCode': 'USD',
      });
      await AppPrefs.init();
      await AppPrefs.pruneOldBudgetNotifiedKeys('2026-12');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('budgetNotified_1_2026-10_80'), isFalse);
      expect(prefs.containsKey('budgetNotified_2_2026-11_100'), isFalse);
      expect(prefs.getBool('budgetNotified_1_2026-12_80'), isTrue);
      expect(prefs.getString('currencyCode'), 'USD');
    });
  });

  group('BackupService security & cleanup', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('audit_backup_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => root.path,
          );
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('scrubs device-local prefs from prefs.json and removes snapshot sqlite', () async {
      SharedPreferences.setMockInitialValues({
        'pinHash': 'secret-pin-hash',
        'lockEnabled': true,
        'lockTimeoutSeconds': 300,
        'drive_account_email': 'user@example.com',
        'syncDeviceId': 'dev-xyz',
        'currencyCode': 'USD',
      });
      await AppPrefs.init();

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final accId = await db.addAccount(
        AccountsCompanion.insert(name: 'Personal', kind: 'personal'),
      );
      await db.createWallet(
        accountId: accId,
        name: 'Cash',
        kind: 'cash',
        initialAmount: 50000,
      );

      final zip = await BackupService.createBackup(db);
      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      final prefsEntry = archive.findFile('prefs.json');
      expect(prefsEntry, isNotNull);

      final exportedPrefs =
          jsonDecode(utf8.decode(prefsEntry!.content as List<int>))
              as Map<String, dynamic>;
      expect(exportedPrefs['currencyCode'], 'USD');
      expect(exportedPrefs.containsKey('pinHash'), isFalse);
      expect(exportedPrefs.containsKey('lockEnabled'), isFalse);
      expect(exportedPrefs.containsKey('lockTimeoutSeconds'), isFalse);
      expect(exportedPrefs.containsKey('drive_account_email'), isFalse);
      expect(exportedPrefs.containsKey('syncDeviceId'), isFalse);

      final leftovers = root
          .listSync()
          .where((e) => e.path.split('/').last.startsWith('dmoney_snapshot_'))
          .toList();
      expect(leftovers, isEmpty);
    });
  });

  group('UpdateService active .part preservation', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('audit_update_part_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tempDir.path,
          );
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('preserves active .apk.part for resume while deleting stale APK caches', () async {
      final payload = List<int>.generate(1024, (i) => i % 256);
      final client = _FakeRangeClient(payload);

      final activePart = File('${tempDir.path}/dmoney-manager-9.9.5.apk.part');
      await activePart.writeAsBytes(payload.sublist(0, 512));
      final staleApk = File('${tempDir.path}/dmoney-manager-9.9.0.apk');
      await staleApk.writeAsBytes([1, 2, 3]);
      final stalePart = File('${tempDir.path}/dmoney-manager-9.9.0.apk.part');
      await stalePart.writeAsBytes([4, 5, 6]);

      await downloadApk(
        'https://example.com/app.apk',
        '9.9.5',
        onProgress: (_) {},
        client: client,
      );
      final apkFile = File('${tempDir.path}/dmoney-manager-9.9.5.apk');

      expect(client.lastRange, 'bytes=512-');
      expect(await apkFile.readAsBytes(), payload);
      expect(await staleApk.exists(), isFalse);
      expect(await stalePart.exists(), isFalse);
    });
  });

  group('SyncOrchestrator.runExclusive', () {
    test('serializes concurrent exclusive blocks strictly without overlap', () async {
      SharedPreferences.setMockInitialValues({});
      await AppPrefs.init();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final orchestrator = SyncOrchestrator(db: db, remote: _NoopRemote());

      var active = 0;
      var maxActive = 0;
      final events = <String>[];

      Future<void> task(String name, int delayMs) => orchestrator.runExclusive(() async {
        active++;
        if (active > maxActive) maxActive = active;
        events.add('start:$name');
        await Future<void>.delayed(Duration(milliseconds: delayMs));
        events.add('end:$name');
        active--;
      });

      await Future.wait([task('a', 40), task('b', 10), task('c', 10)]);
      expect(maxActive, 1);
      expect(events, ['start:a', 'end:a', 'start:b', 'end:b', 'start:c', 'end:c']);
    });
  });

  group('CategorySuggester subcategory rollup', () {
    test('rolls subcategory keyword hits up to top-level parent when parentOf supplied', () {
      const hits = {
        'espresso': {11: 5}, // Coffee subcategory (parent: Food id 10)
      };
      const kinds = {10: 'expense', 11: 'expense'};
      const topLevel = {10: true, 11: false};
      const parentOf = {10: null, 11: 10};

      // Omitted parentOf preserves legacy ignore-subcategories contract.
      expect(
        scoreKeywords(
          hits: hits,
          kinds: kinds,
          topLevel: topLevel,
          kind: 'expense',
        ),
        isNull,
      );

      final res = scoreKeywords(
        hits: hits,
        kinds: kinds,
        topLevel: topLevel,
        kind: 'expense',
        parentOf: parentOf,
      );
      expect(res, isNotNull);
      expect(res!.categoryId, 10);
    });
  });

  group('ReceiptOcr hardening', () {
    test('excludes dotted calendar dates from amountsInLine', () {
      expect(amountsInLine('12.05.26 2026.05.12 45.000'), [45000]);
    });

    test('matches canonical merchant names accurately', () {
      expect(parseReceiptMerchant(['SOLARIA MALL']), 'Solaria');
      expect(parseReceiptMerchant(["MCDONALD'S JAKARTA"]), "McDonald's");
      expect(parseReceiptMerchant(['MIE GACOAN BANDUNG']), 'Mie Gacoan');
    });
  });

  group('SubscriptionDetector staleness cutoff', () {
    test('drops stale series when now is past cutoff and keeps active series', () {
      final now = DateTime(2026, 6, 15);
      final stale = [
        Transaction(
          id: 1,
          walletId: 1,
          categoryId: 1,
          kind: 'expense',
          amount: 50000,
          note: 'OldGym',
          memo: '',
          date: DateTime(2025, 1, 10),
          createdAt: DateTime(2025, 1, 10),
          syncId: 's1',
          updatedAt: DateTime(2025, 1, 10),
        ),
        Transaction(
          id: 2,
          walletId: 1,
          categoryId: 1,
          kind: 'expense',
          amount: 50000,
          note: 'OldGym',
          memo: '',
          date: DateTime(2025, 2, 10),
          createdAt: DateTime(2025, 2, 10),
          syncId: 's2',
          updatedAt: DateTime(2025, 2, 10),
        ),
        Transaction(
          id: 3,
          walletId: 1,
          categoryId: 1,
          kind: 'expense',
          amount: 50000,
          note: 'OldGym',
          memo: '',
          date: DateTime(2025, 3, 10),
          createdAt: DateTime(2025, 3, 10),
          syncId: 's3',
          updatedAt: DateTime(2025, 3, 10),
        ),
      ];
      final active = [
        Transaction(
          id: 4,
          walletId: 1,
          categoryId: 1,
          kind: 'expense',
          amount: 65000,
          note: 'Spotify',
          memo: '',
          date: DateTime(2026, 4, 1),
          createdAt: DateTime(2026, 4, 1),
          syncId: 'a1',
          updatedAt: DateTime(2026, 4, 1),
        ),
        Transaction(
          id: 5,
          walletId: 1,
          categoryId: 1,
          kind: 'expense',
          amount: 65000,
          note: 'Spotify',
          memo: '',
          date: DateTime(2026, 5, 1),
          createdAt: DateTime(2026, 5, 1),
          syncId: 'a2',
          updatedAt: DateTime(2026, 5, 1),
        ),
        Transaction(
          id: 6,
          walletId: 1,
          categoryId: 1,
          kind: 'expense',
          amount: 65000,
          note: 'Spotify',
          memo: '',
          date: DateTime(2026, 6, 1),
          createdAt: DateTime(2026, 6, 1),
          syncId: 'a3',
          updatedAt: DateTime(2026, 6, 1),
        ),
      ];

      final res = detectSubscriptions([...stale, ...active], now: now);
      expect(res.map((d) => d.note), ['Spotify']);
    });
  });

  group('Recurring dates anchorDay preservation', () {
    test('monthly Jan 31 with anchorDay 31 returns Feb 28 then Mar 31', () {
      final feb = advanceRecurringDate(
        DateTime(2026, 1, 31, 9, 0),
        'monthly',
        anchorDay: 31,
      );
      expect(feb, DateTime(2026, 2, 28, 9, 0));

      final mar = advanceRecurringDate(feb, 'monthly', anchorDay: 31);
      expect(mar, DateTime(2026, 3, 31, 9, 0));
    });
  });

  group('AppDatabase hardening', () {
    test('deleteCategory merges duplicate (fallbackId, month) budgets', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final fallbackId = await db.uncategorizedCategoryId;
      final parentId = await db.addCategory(
        CategoriesCompanion.insert(name: 'Hobbies', kind: 'expense'),
      );
      final subId = await db.addCategory(
        CategoriesCompanion.insert(
          name: 'BoardGames',
          kind: 'expense',
          parentId: Value(parentId),
        ),
      );
      await db.addBudget(
        BudgetsCompanion.insert(
          categoryId: fallbackId,
          month: '2026-10',
          limit: 100000,
        ),
      );
      await db.addBudget(
        BudgetsCompanion.insert(
          categoryId: parentId,
          month: '2026-10',
          limit: 50000,
        ),
      );
      await db.addBudget(
        BudgetsCompanion.insert(
          categoryId: subId,
          month: '2026-10',
          limit: 25000,
        ),
      );

      await db.deleteCategory(parentId);

      final remaining = await db.select(db.budgets).get();
      expect(remaining, hasLength(1));
      expect(remaining.single.categoryId, fallbackId);
      expect(remaining.single.month, '2026-10');
      expect(remaining.single.limit, 175000);
    });

    test('deleteWallet atomically rejects linked wallet and deletes empty wallet', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final accId = await db.addAccount(
        AccountsCompanion.insert(name: 'Main', kind: 'personal'),
      );
      final linkedId = await db.createWallet(
        accountId: accId,
        name: 'Linked',
        kind: 'bank',
        initialAmount: 0,
      );
      final emptyId = await db.createWallet(
        accountId: accId,
        name: 'Empty',
        kind: 'cash',
        initialAmount: 0,
      );
      final catId = await db.addCategory(
        CategoriesCompanion.insert(name: 'Coffee', kind: 'expense'),
      );
      await db.addTransaction(
        TransactionsCompanion.insert(
          walletId: linkedId,
          categoryId: catId,
          kind: 'expense',
          amount: 10000,
          date: DateTime(2026, 6, 1),
        ),
      );

      expect(await db.deleteWallet(linkedId), isFalse);
      expect(await db.deleteWallet(emptyId), isTrue);
      expect(await db.getWalletById(linkedId), isNotNull);
      expect(await db.getWalletById(emptyId), isNull);
    });

    test('pruneOrphanReceiptFiles deletes stale orphans while keeping referenced, fresh, and .tmp files', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final receiptsDir =
          await Directory.systemTemp.createTemp('audit_orphan_receipts');
      addTearDown(() async {
        if (await receiptsDir.exists()) await receiptsDir.delete(recursive: true);
      });

      final accId = await db.addAccount(
        AccountsCompanion.insert(name: 'Main', kind: 'personal'),
      );
      final wId = await db.createWallet(
        accountId: accId,
        name: 'Cash',
        kind: 'cash',
        initialAmount: 0,
      );
      final catId = await db.addCategory(
        CategoriesCompanion.insert(name: 'Food', kind: 'expense'),
      );
      final txId = await db.addTransaction(
        TransactionsCompanion.insert(
          walletId: wId,
          categoryId: catId,
          kind: 'expense',
          amount: 20000,
          date: DateTime(2026, 6, 1),
        ),
      );

      final kept = File('${receiptsDir.path}/kept.jpg');
      await kept.writeAsBytes([1, 2, 3]);
      await kept.setLastModified(DateTime.now().subtract(const Duration(days: 2)));
      await db.into(db.transactionPhotos).insert(
        TransactionPhotosCompanion.insert(
          transactionId: txId,
          path: kept.path,
        ),
      );

      final staleOrphan = File('${receiptsDir.path}/stale_orphan.jpg');
      await staleOrphan.writeAsBytes([4, 5, 6]);
      await staleOrphan.setLastModified(
        DateTime.now().subtract(const Duration(hours: 1)),
      );

      final freshOrphan = File('${receiptsDir.path}/fresh_orphan.jpg');
      await freshOrphan.writeAsBytes([7, 8, 9]);

      final tmpFile = File('${receiptsDir.path}/downloading.tmp');
      await tmpFile.writeAsBytes([10, 11]);
      await tmpFile.setLastModified(DateTime.now().subtract(const Duration(days: 1)));

      final deleted = await db.pruneOrphanReceiptFiles(
        minAge: const Duration(minutes: 10),
        receiptsDir: receiptsDir,
      );

      expect(deleted, 1);
      expect(await kept.exists(), isTrue);
      expect(await staleOrphan.exists(), isFalse);
      expect(await freshOrphan.exists(), isTrue);
      expect(await tmpFile.exists(), isTrue);
    });
  });

  group('Widget layout & stream stability', () {
    testWidgets('LockScreen renders cleanly in compact 360x480 viewport without overflow', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await AppPrefs.init();
      await tester.binding.setSurfaceSize(const Size(360, 480));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: LockScreen(),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('AiInsightCard rebuilds cleanly across state updates without throwing', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await AppPrefs.init();
      await initializeDateFormatting('en');
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await db.allCategories();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: AiInsightCard()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: AiInsightCard()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 100));
      await db.close();
    });
  });
}
