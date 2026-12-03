import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/power_profile.dart';
import '../models/ride.dart';
import 'api_client.dart';
import 'power_api.dart';
import 'ride_api.dart';

// 동기화 결과
class RideSyncResult {
  const RideSyncResult({required this.changed, required this.full, required this.count});

  final bool changed; // 새로 생기거나 바뀌거나 지워진 라이딩이 있었는지
  final bool full; // 전체를 다시 받았는지
  final int count; // 동기화 뒤 저장된 라이딩 수
}

// 라이딩 기록 폰 캐시 (SQLite). 서버(운영 · 개발)마다 따로 저장해서 dev 앱과 운영 앱 기록이 섞이지 않음.
// - 처음엔 서버 목록 전체를 받아 저장하고, 그 뒤엔 마지막 라이딩 날짜 이후만 받아 덧붙임(증분)
// - 증분 뒤 서버 라이딩 수와 다르면(서버에서 지운 기록) 전체를 다시 받음. 이름 · 종류를 고친 건
//   증분으로 못 잡을 수 있어 [fullEvery] 마다, 또는 사용자가 요청하면 전체를 다시 받음
// - 파워 프로필은 서버가 계산한 결과를 그대로 저장. 새 라이딩이 들어왔거나 [profileMaxAge] 가 지나면 다시 받음
class RideStore {
  RideStore({
    DatabaseFactory? dbFactory, // 테스트에서 sqflite_common_ffi
    String? dbPath,
    RideApi? rideApi,
    PowerApi? powerApi,
    String? server,
    DateTime Function()? now,
  }) : _factory = dbFactory,
       _path = dbPath,
       _rideApi = rideApi ?? RideApi(),
       _powerApi = powerApi ?? PowerApi(),
       server = server ?? apiBaseUrl,
       _now = now ?? DateTime.now;

  // 앱 전체에서 하나
  static final RideStore shared = RideStore();

  static const fullEvery = Duration(days: 7);
  static const profileMaxAge = Duration(hours: 12);
  static const _pageSize = 200;

  final DatabaseFactory? _factory;
  final String? _path;
  final RideApi _rideApi;
  final PowerApi _powerApi;
  final String server; // 캐시를 나누는 키 (서버 주소)
  final DateTime Function() _now;

  Future<Database>? _db;
  Future<RideSyncResult>? _syncing; // 동시에 여러 화면이 불러도 동기화는 한 번

  Future<Database> get _database => _db ??= _open();

  Future<Database> _open() async {
    final f = _factory ?? databaseFactory;
    final path = _path ?? p.join(await f.getDatabasesPath(), 'ride_cache.db');
    return f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE rides (server TEXT NOT NULL, id INTEGER NOT NULL, '
            'start_time TEXT NOT NULL, json TEXT NOT NULL, PRIMARY KEY (server, id))',
          );
          await db.execute('CREATE INDEX rides_start ON rides (server, start_time)');
          await db.execute(
            'CREATE TABLE kv (server TEXT NOT NULL, key TEXT NOT NULL, json TEXT NOT NULL, '
            'saved_at INTEGER NOT NULL, PRIMARY KEY (server, key))',
          );
        },
      ),
    );
  }

  // ── 읽기 ─────────────────────────────────────────

  // 저장된 라이딩, 최신순. [since] 를 주면 그날 이후만
  Future<List<Ride>> rides({DateTime? since}) async {
    final db = await _database;
    final rows = await db.query(
      'rides',
      columns: ['json'],
      where: since == null ? 'server = ?' : 'server = ? AND start_time >= ?',
      whereArgs: [server, if (since != null) _key(since)],
      orderBy: 'start_time DESC',
    );
    return [
      for (final r in rows) Ride.fromJson(jsonDecode(r['json'] as String) as Map<String, dynamic>),
    ];
  }

  Future<int> count() async {
    final db = await _database;
    return Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM rides WHERE server = ?', [server]),
        ) ??
        0;
  }

  // 저장된 게 없으면 먼저 동기화하고 읽음 (처음 한 번은 오래 걸림)
  Future<List<Ride>> ridesOrSync({DateTime? since}) async {
    if (await count() == 0) await sync();
    return rides(since: since);
  }

  // 서버와 먼저 맞춘 뒤(새 기록만 받으니 보통 금방) 저장된 기록을 읽음.
  // 서버에 못 붙으면 저장된 것으로 — 저장된 게 하나도 없을 때만 ApiException
  Future<List<Ride>> freshRides({DateTime? since}) async {
    try {
      await sync();
    } on ApiException {
      if (await count() == 0) rethrow;
    }
    return rides(since: since);
  }

  // 마지막으로 서버와 맞춘 시각 (없으면 null)
  Future<DateTime?> lastSyncedAt() async {
    final meta = await _getKv('rides_sync');
    final ms = (meta?.$1['at'] as num?)?.toInt();
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  // ── 동기화 ───────────────────────────────────────

  // 서버와 맞춤. 실패하면 ApiException (저장된 기록은 그대로)
  Future<RideSyncResult> sync({bool full = false}) =>
      _syncing ??= _sync(full: full).whenComplete(() => _syncing = null);

  Future<RideSyncResult> _sync({required bool full}) async {
    final meta = (await _getKv('rides_sync'))?.$1 ?? const {};
    final fullAt = (meta['fullAt'] as num?)?.toInt();
    final now = _now();
    final dueFull =
        full ||
        fullAt == null ||
        now.difference(DateTime.fromMillisecondsSinceEpoch(fullAt)) > fullEvery ||
        await count() == 0;
    if (dueFull) return _syncFull(now);

    // 증분: 마지막 라이딩 날 하루 전부터 (그날 늦게 올라온 기록 · 고친 기록까지)
    final latest = (await rides()).firstOrNull?.startTime;
    final from = latest == null
        ? null
        : DateTime(latest.year, latest.month, latest.day - 1);
    final list = <Map<String, dynamic>>[];
    for (var page = 0; ; page++) {
      final chunk = await _rideApi.fetchRawRides(from: from, page: page, size: _pageSize);
      list.addAll(chunk);
      if (chunk.length < _pageSize) break;
    }
    var changed = await _upsert(list);

    // 서버 수와 다르면 지운 기록이 있다는 뜻 → 전체
    try {
      if (await _rideApi.fetchCount() != await count()) {
        final r = await _syncFull(now);
        return RideSyncResult(changed: changed || r.changed, full: true, count: r.count);
      }
    } on ApiException {
      // 수를 못 받으면 증분 결과만
    }
    await _putKv('rides_sync', {'at': now.millisecondsSinceEpoch, 'fullAt': fullAt});
    return RideSyncResult(changed: changed, full: false, count: await count());
  }

  Future<RideSyncResult> _syncFull(DateTime now) async {
    final list = <Map<String, dynamic>>[];
    for (var page = 0; ; page++) {
      final chunk = await _rideApi.fetchRawRides(page: page, size: _pageSize);
      list.addAll(chunk);
      if (chunk.length < _pageSize) break;
    }
    final db = await _database;
    final before = {
      for (final r in await db.query('rides', columns: ['id', 'json'], where: 'server = ?', whereArgs: [server]))
        r['id'] as int: r['json'] as String,
    };
    final after = {
      for (final j in list) (j['id'] as num).toInt(): j,
    };
    var changed = before.length != after.length;
    await db.transaction((txn) async {
      await txn.delete('rides', where: 'server = ?', whereArgs: [server]);
      final batch = txn.batch();
      for (final MapEntry(key: id, value: j) in after.entries) {
        final text = jsonEncode(j);
        if (before[id] != text) changed = true;
        batch.insert('rides', _row(id, j, text));
      }
      await batch.commit(noResult: true);
    });
    await _putKv('rides_sync', {
      'at': now.millisecondsSinceEpoch,
      'fullAt': now.millisecondsSinceEpoch,
    });
    return RideSyncResult(changed: changed, full: true, count: after.length);
  }

  // 새로 생기거나 내용이 바뀐 라이딩이 있으면 true
  Future<bool> _upsert(List<Map<String, dynamic>> list) async {
    if (list.isEmpty) return false;
    final db = await _database;
    final ids = [for (final j in list) (j['id'] as num).toInt()];
    final before = {
      for (final r in await db.query(
        'rides',
        columns: ['id', 'json'],
        where: 'server = ? AND id IN (${List.filled(ids.length, '?').join(',')})',
        whereArgs: [server, ...ids],
      ))
        r['id'] as int: r['json'] as String,
    };
    var changed = false;
    final batch = db.batch();
    for (final j in list) {
      final id = (j['id'] as num).toInt();
      final text = jsonEncode(j);
      if (before[id] == text) continue;
      changed = true;
      batch.insert('rides', _row(id, j, text), conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
    return changed;
  }

  Map<String, Object> _row(int id, Map<String, dynamic> j, String text) => {
    'server': server,
    'id': id,
    'start_time': _key(parseServerTime(j['startTime'] as String)),
    'json': text,
  };

  // 정렬 · 비교용 시각 문자열 (벽시계 시각, 사전순 = 시간순)
  static String _key(DateTime t) => DateTime(
    t.year,
    t.month,
    t.day,
    t.hour,
    t.minute,
    t.second,
  ).toIso8601String();

  // ── 파워 프로필 ───────────────────────────────────

  Future<PowerProfile?> cachedProfile() async {
    final kv = await _getKv('power_profile');
    return kv == null ? null : PowerProfile.fromJson(kv.$1);
  }

  // 저장된 프로필이 없거나 [profileMaxAge] 보다 오래됐으면 true
  Future<bool> profileStale() async {
    final kv = await _getKv('power_profile');
    return kv == null || _now().difference(kv.$2) > profileMaxAge;
  }

  // 서버에서 새로 받아 저장
  Future<PowerProfile> fetchProfile() async {
    final json = await _powerApi.fetchProfileJson();
    await _putKv('power_profile', json);
    return PowerProfile.fromJson(json);
  }

  // ── kv ───────────────────────────────────────────

  Future<(Map<String, dynamic>, DateTime)?> _getKv(String key) async {
    final db = await _database;
    final rows = await db.query(
      'kv',
      where: 'server = ? AND key = ?',
      whereArgs: [server, key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return (
      jsonDecode(rows.first['json'] as String) as Map<String, dynamic>,
      DateTime.fromMillisecondsSinceEpoch(rows.first['saved_at'] as int),
    );
  }

  Future<void> _putKv(String key, Map<String, dynamic> value) async {
    final db = await _database;
    await db.insert('kv', {
      'server': server,
      'key': key,
      'json': jsonEncode(value),
      'saved_at': _now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // 테스트용
  Future<void> close() async => (await _db)?.close();
}
