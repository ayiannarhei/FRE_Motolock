import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:csv/csv.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const MotoLockApp());
  loadPoppins();
}

const double kAlcoholLimit = 0.050;

// Shared layout tokens.
const double kControlHeight = 40;
const double kControlRadius = 10;
const double kGap = 18;
const double kPlotHeight = 250;
const double kCardRadius = 16;

const String kFont = 'Poppins';

Future<void> loadPoppins() async {
  const base =
      'https://raw.githubusercontent.com/google/fonts/main/ofl/poppins/Poppins-';
  const weights = [
    'Regular',
    'Medium',
    'SemiBold',
    'Bold',
    'ExtraBold',
    'Black',
  ];
  try {
    final loader = FontLoader(kFont);
    for (final weight in weights) {
      loader.addFont(
        http
            .get(Uri.parse('$base$weight.ttf'))
            .then((response) => ByteData.sublistView(response.bodyBytes)),
      );
    }
    await loader.load().timeout(const Duration(seconds: 8));
  } catch (_) {
    // Offline or blocked: keep the default font.
  }
}

final Uint8List kLogoBytes = base64Decode(kAppIconJpg);

// ============================================================
// THEME + BRAND COLORS
// ============================================================

/// Light / dark mode switch. Flip it with [setDarkMode] so [C] and the
/// widget tree change together.
final ValueNotifier<bool> darkMode = ValueNotifier<bool>(false);

void setDarkMode(bool value) {
  C.dark = value;
  darkMode.value = value;
}

/// Brand palette. Brand/semantic colours are constant; text, surface and
/// border colours follow the selected theme.
class C {
  static bool dark = false;

  // ---- constant brand + semantic colours ----
  static const red = Color(0xFFED1C24); // MotoLock red
  static const darkRed = Color(0xFFA3141A);
  static const green = Color(0xFF0E9F6E); // "allowed" state
  static const amber = Color(0xFFF59E0B);
  static const indigo = Color(0xFF5B6CF0);
  static const white = Colors.white;
  static const neutral = Color(0xFF64748B); // neutral status colour
  static const soft = Color(0xFF8A92A3); // pending / unknown status colour

  // ---- theme-aware colours ----
  static Color get ink =>
      dark ? const Color(0xFFF1F3F7) : const Color(0xFF101217);
  static Color get ink2 =>
      dark ? const Color(0xFFD3D8E2) : const Color(0xFF2A2F38);
  static Color get slate =>
      dark ? const Color(0xFFAEB6C6) : const Color(0xFF3B4252);
  static Color get gray =>
      dark ? const Color(0xFF9BA2B3) : const Color(0xFF737987);
  static Color get muted =>
      dark ? const Color(0xFF5E6575) : const Color(0xFFB0B5C1);
  static Color get border =>
      dark ? const Color(0xFF2B303B) : const Color(0xFFE8EBF0);
  static Color get surface =>
      dark ? const Color(0xFF0D0F14) : const Color(0xFFF5F6F9);
  static Color get card => dark ? const Color(0xFF161920) : Colors.white;
  static Color get raised =>
      dark ? const Color(0xFF1D212A) : const Color(0xFFF7F8FA);
  static Color get softRed =>
      dark ? const Color(0xFF3A1519) : const Color(0xFFFFEDEE);
  static Color get redText => dark ? const Color(0xFFFF7A80) : darkRed;
  static Color get tip =>
      dark ? const Color(0xFF2B303B) : const Color(0xFF101217);
  static Color get shadow =>
      dark ? Colors.transparent : const Color(0x0F101217);
}

ThemeData buildTheme(bool dark) {
  final scheme = ColorScheme.fromSeed(
    seedColor: C.red,
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: C.red,
    surface: C.card,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: dark ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: C.surface,
    colorScheme: scheme,
    fontFamily: kFont,
    dividerColor: C.border,
    canvasColor: C.card,
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: C.tip,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 11),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: C.red),
  );
}

// ============================================================
// OUTCOMES
// ============================================================

enum Outcome {
  unlocked(
    'Completed',
    'Ride session completed',
    C.green,
    Icons.lock_open_rounded,
  ),
  blocked(
    'Failed Breath Test',
    'Breath test failed',
    C.red,
    Icons.no_drinks_rounded,
  ),
  face(
    'Verification Failed',
    'Rider verification failed',
    C.neutral,
    Icons.face_retouching_off_rounded,
  ),
  incomplete(
    'Incomplete',
    'Helmet or safety check incomplete',
    C.amber,
    Icons.warning_amber_rounded,
  ),
  inProgress(
    'In Progress',
    'Ride session is still active',
    C.neutral,
    Icons.hourglass_top_rounded,
  ),
  pending(
    'Pending',
    'Ride session has not started',
    C.soft,
    Icons.schedule_rounded,
  ),
  failed(
    'Failed',
    'MotoLock recorded a failed session',
    C.darkRed,
    Icons.error_outline_rounded,
  ),
  unknown(
    'Not Recorded',
    'Session status is not recorded',
    C.soft,
    Icons.help_outline_rounded,
  );

  final String label;
  final String result;
  final Color color;
  final IconData icon;

  const Outcome(this.label, this.result, this.color, this.icon);

  bool get isResolved =>
      this != Outcome.inProgress &&
      this != Outcome.pending &&
      this != Outcome.unknown;

  bool get isFailure => isResolved && this != Outcome.unlocked;

  static Outcome of(String rawStatus) {
    final status = rawStatus
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^(ride|session)_'), '')
        .replaceAll(RegExp(r'[\s-]+'), '_');

    if (const {
      'failed_face',
      'failed_identity',
      'verification_failed',
      'face_verification_failed',
    }.contains(status)) {
      return Outcome.face;
    }
    if (const {'failed_helmet', 'helmet_check_failed'}.contains(status)) {
      return Outcome.incomplete;
    }
    if (const {
      'failed_brac',
      'failed_alcohol',
      'failed_sobriety',
      'sobriety_test_failed',
      'restricted',
    }.contains(status)) {
      return Outcome.blocked;
    }
    if (const {
      'ongoing',
      'in_progress',
      'started',
      'testing',
      'verifying',
    }.contains(status)) {
      return Outcome.inProgress;
    }
    if (const {'pending', 'queued'}.contains(status)) return Outcome.pending;

    if (const {'passed', 'completed', 'cleared', 'unlocked'}.contains(status)) {
      return Outcome.unlocked;
    }
    if (const {'failed', 'locked', 'lockout_triggered'}.contains(status) ||
        status.startsWith('failed_')) {
      return Outcome.failed;
    }
    return Outcome.unknown;
  }
}

// ============================================================
// BrAC RANGES
// ============================================================

class BracRange {
  final String label;
  final double min;
  final double? max; // exclusive; null = no upper bound

  const BracRange(this.label, this.min, this.max);

  bool contains(double v) => v >= min && (max == null || v < max!);
  bool get overLimit => min >= kAlcoholLimit;
}

const bracRanges = [
  BracRange('0.000', 0, 0.001),
  BracRange('0.001–0.019', 0.001, 0.020),
  BracRange('0.020–0.049', 0.020, kAlcoholLimit),
  BracRange('0.050–0.099', kAlcoholLimit, 0.100),
  BracRange('0.100+', 0.100, null),
];

// ============================================================
// CSV CELL HELPERS
// ============================================================

const _nullTokens = {'', 'null', 'n/a', 'na', 'undefined'};

/// Returns the trimmed cell text, or null when the cell is empty/"null".
String? cleanCell(Object? raw) {
  final value = raw?.toString().trim() ?? '';
  return _nullTokens.contains(value.toLowerCase()) ? null : value;
}

/// A BrAC reading must be a finite, non-negative number; anything else is
/// treated as not recorded (never replaced by a made-up value).
double? parseReading(String? value) {
  if (value == null) return null;
  final n = double.tryParse(value);
  if (n == null || !n.isFinite || n < 0) return null;
  return n;
}

/// "2026-11-23 05:03:07+00" and "2026-11-23 05:04:27.394293+00" -> UTC.
DateTime? parseTimestamp(String? raw) {
  if (raw == null) return null;
  var text = raw.trim();
  if (text.isEmpty || text.toLowerCase() == 'null') return null;
  text = text.replaceFirst(' ', 'T');
  text = text.replaceFirstMapped(
    RegExp(r'(T[\d:.]+)([+-]\d{2})$'),
    (m) => '${m[1]}${m[2]}:00',
  );
  return DateTime.tryParse(text)?.toUtc();
}

List<List<dynamic>> decodeCsv(String text) {
  var clean = text;
  if (clean.startsWith('﻿')) clean = clean.substring(1);
  if (clean.startsWith('ï»¿')) clean = clean.substring(3);
  if (clean.trim().isEmpty) return const [];
  return csv.decode(clean);
}

/// Rows read from one CSV file plus what could not be used.
class CsvParse<T> {
  final List<T> records;
  final int rowsRead; // non-blank data rows
  final int skipped; // rows dropped because no usable timestamp
  final String? firstSkip;
  final int unreadableNumbers; // BrAC cells that were present but invalid

  const CsvParse({
    required this.records,
    required this.rowsRead,
    required this.skipped,
    required this.firstSkip,
    required this.unreadableNumbers,
  });
}

// ============================================================
// USERS (users.csv) — loaded at runtime, used to resolve names
// ============================================================

class UserDirectory {
  final Map<String, String> _names; // lower-cased id -> name
  final int rows;

  const UserDirectory._(this._names, this.rows);

  static const empty = UserDirectory._({}, 0);

  /// Reads `id,name`. Rows whose name is empty or "null" are kept out of the
  /// lookup so the caller falls back to the original id.
  static UserDirectory parse(String text) {
    final rows = decodeCsv(text);
    if (rows.isEmpty) {
      throw const FormatException('Users file is empty (no header row found).');
    }
    final headers = rows.first
        .map((v) => v.toString().trim().toLowerCase())
        .toList();
    final idCol = headers.indexOf('id');
    final nameCol = headers.indexOf('name');
    if (idCol < 0 || nameCol < 0) {
      throw const FormatException(
        'Users file is missing required column(s): id, name.',
      );
    }
    final map = <String, String>{};
    var count = 0;
    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.every((c) => c.toString().trim().isEmpty)) continue;
      count++;
      final id = idCol < row.length ? cleanCell(row[idCol]) : null;
      final name = nameCol < row.length ? cleanCell(row[nameCol]) : null;
      if (id == null || name == null) continue;
      map[id.toLowerCase()] = name;
    }
    return UserDirectory._(map, count);
  }

  /// Name for a user id, or null when there is no match / no name.
  /// Exact match first; ids shortened to 8+ characters by an export are
  /// matched by prefix, but only when exactly one user fits.
  String? nameFor(String? id) {
    if (id == null) return null;
    final key = id.trim().toLowerCase();
    if (key.isEmpty) return null;
    final exact = _names[key];
    if (exact != null) return exact;
    if (key.length < 8) return null;
    String? found;
    for (final entry in _names.entries) {
      if (entry.key.startsWith(key) || key.startsWith(entry.key)) {
        if (found != null && found != entry.value) return null; // ambiguous
        found = entry.value;
      }
    }
    return found;
  }
}

// ============================================================
// RIDE RECORD MODEL
// ============================================================

final _attemptPattern = RegExp(
  r'attempt\s+(\d+)\s+of\s+(\d+)',
  caseSensitive: false,
);

class Ride {
  final String id;
  final String rider; // rider id exactly as exported ('' if missing)
  final String? knownName; // from users.csv, null when unmatched
  final String? device;
  final String status;
  final DateTime started;
  final DateTime? ended;
  final double?
  finalReading; // CSV column initial_brac_level, shown as Final BrAC
  final String? failureReason;
  final String? verificationMethod;
  final String? verificationResult;
  final String? endReason;
  final int? attempt;
  final int? attemptLimit;

  const Ride({
    required this.id,
    required this.rider,
    required this.knownName,
    required this.device,
    required this.status,
    required this.started,
    required this.ended,
    required this.finalReading,
    required this.failureReason,
    required this.verificationMethod,
    required this.verificationResult,
    required this.endReason,
    required this.attempt,
    required this.attemptLimit,
  });

  Outcome get outcome => Outcome.of(status);

  /// Primary rider text: the user's name, otherwise the original rider id.
  String get riderName =>
      knownName ?? (rider.isEmpty ? 'Unknown rider' : shortId(rider));

  String get result => failureReason ?? outcome.result;

  bool get overLimit => finalReading != null && finalReading! >= kAlcoholLimit;

  String get rowKey => id.isEmpty ? '${started.toIso8601String()}|$rider' : id;
}

// ============================================================
// RIDE CSV PARSING
// ============================================================

class RideCsv {
  static const optionalColumns = [
    'id',
    'device_id',
    'end_time',
    'initial_brac_level', // DISPLAY MAPPING: shown as "Final BrAC"
    'failure_reason',
    'verification_method',
    'verification_result',
    'end_reason',
  ];

  static CsvParse<Ride> parse(String text, UserDirectory users) {
    final rows = decodeCsv(text);
    if (rows.isEmpty) {
      throw const FormatException('Ride data is empty (no header row found).');
    }
    final headers = rows.first
        .map((v) => v.toString().trim().toLowerCase())
        .toList();
    int col(String name) => headers.indexOf(name);

    // The export names the rider column user_id; older exports used rider_id.
    final riderCol = col('rider_id') >= 0 ? col('rider_id') : col('user_id');
    final missing = [
      for (final name in ['start_time', 'status'])
        if (col(name) < 0) name,
      if (riderCol < 0) 'rider_id (or user_id)',
    ];
    if (missing.isNotEmpty) {
      throw FormatException(
        'Ride data is missing required column(s): ${missing.join(', ')}.',
      );
    }

    final startCol = col('start_time');
    final statusCol = col('status');
    final optional = {for (final name in optionalColumns) name: col(name)};

    String? cell(List<dynamic> row, int i) =>
        i < 0 || i >= row.length ? null : cleanCell(row[i]);
    String? opt(List<dynamic> row, String name) => cell(row, optional[name]!);

    final records = <Ride>[];
    var read = 0;
    var skipped = 0;
    var badNumbers = 0;
    String? firstSkip;

    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.every((c) => c.toString().trim().isEmpty)) continue;
      read++;

      final started = parseTimestamp(cell(row, startCol));
      if (started == null) {
        skipped++;
        firstSkip ??= 'row ${i + 1} has a missing or invalid start_time';
        continue;
      }

      // Display mapping: initial_brac_level is shown as "Final BrAC".
      final finalRaw = opt(row, 'initial_brac_level');
      final finalReading = parseReading(finalRaw);
      if (finalRaw != null && finalReading == null) badNumbers++;

      final rider = cell(row, riderCol) ?? '';
      final reason = opt(row, 'failure_reason');
      final attemptMatch = reason == null
          ? null
          : _attemptPattern.firstMatch(reason);

      records.add(
        Ride(
          id: opt(row, 'id') ?? '',
          rider: rider,
          knownName: users.nameFor(rider),
          device: opt(row, 'device_id'),
          status: (cell(row, statusCol) ?? '').toLowerCase(),
          started: started,
          ended: parseTimestamp(opt(row, 'end_time')),
          finalReading: finalReading,
          failureReason: reason,
          verificationMethod: normalizeVerificationMethod(
            opt(row, 'verification_method'),
          ),
          verificationResult: opt(row, 'verification_result')?.toLowerCase(),
          endReason: opt(row, 'end_reason'),
          attempt: attemptMatch == null
              ? null
              : int.tryParse(attemptMatch.group(1)!),
          attemptLimit: attemptMatch == null
              ? null
              : int.tryParse(attemptMatch.group(2)!),
        ),
      );
    }

    records.sort((a, b) => b.started.compareTo(a.started)); // newest first
    return CsvParse(
      records: records,
      rowsRead: read,
      skipped: skipped,
      firstSkip: firstSkip,
      unreadableNumbers: badNumbers,
    );
  }
}

// ============================================================
// COMPANION REQUEST MODEL + PARSING
// ============================================================

class CompanionRequest {
  final String id;
  final String riderId;
  final String? riderKnownName;
  final int? attempt;
  final double? alcohol;
  final String status; // lower-cased, 'unknown' if missing
  final DateTime createdAt;
  final DateTime? expiresAt;
  final DateTime? respondedAt;
  final String? respondedBy;
  final String? responderKnownName;

  const CompanionRequest({
    required this.id,
    required this.riderId,
    required this.riderKnownName,
    required this.attempt,
    required this.alcohol,
    required this.status,
    required this.createdAt,
    required this.expiresAt,
    required this.respondedAt,
    required this.respondedBy,
    required this.responderKnownName,
  });

  String get riderName =>
      riderKnownName ?? (riderId.isEmpty ? 'Unknown rider' : shortId(riderId));

  String? get responderName => respondedBy == null
      ? null
      : (responderKnownName ?? shortId(respondedBy!));

  /// Seconds between created_at and responded_at. Null when there is no
  /// response, or when the timestamps are out of order (invalid).
  double? get responseSeconds {
    final responded = respondedAt;
    if (responded == null) return null;
    final ms = responded.difference(createdAt).inMilliseconds;
    return ms < 0 ? null : ms / 1000.0;
  }

  bool get hasInvalidResponse => respondedAt != null && responseSeconds == null;
}

class CompanionRequestCsv {
  static const optionalColumns = [
    'id',
    'attempt',
    'alcohol_percent',
    'expires_at',
    'responded_at',
    'responded_by',
  ];

  static CsvParse<CompanionRequest> parse(String text, UserDirectory users) {
    final rows = decodeCsv(text);
    if (rows.isEmpty) {
      throw const FormatException(
        'Companion data is empty (no header row found).',
      );
    }
    final headers = rows.first
        .map((v) => v.toString().trim().toLowerCase())
        .toList();
    int col(String name) => headers.indexOf(name);

    final missing = [
      for (final name in ['rider_id', 'status', 'created_at'])
        if (col(name) < 0) name,
    ];
    if (missing.isNotEmpty) {
      throw FormatException(
        'Companion data is missing required column(s): ${missing.join(', ')}.',
      );
    }

    final riderCol = col('rider_id');
    final statusCol = col('status');
    final createdCol = col('created_at');
    final optional = {for (final name in optionalColumns) name: col(name)};

    String? cell(List<dynamic> row, int i) =>
        i < 0 || i >= row.length ? null : cleanCell(row[i]);
    String? opt(List<dynamic> row, String name) => cell(row, optional[name]!);

    final records = <CompanionRequest>[];
    var read = 0;
    var skipped = 0;
    var badNumbers = 0;
    String? firstSkip;

    for (var i = 1; i < rows.length; i++) {
      final row = rows[i];
      if (row.every((c) => c.toString().trim().isEmpty)) continue;
      read++;

      final created = parseTimestamp(cell(row, createdCol));
      if (created == null) {
        skipped++;
        firstSkip ??= 'row ${i + 1} has a missing or invalid created_at';
        continue;
      }

      final alcoholRaw = opt(row, 'alcohol_percent');
      final alcohol = parseReading(alcoholRaw);
      if (alcoholRaw != null && alcohol == null) badNumbers++;

      final riderId = cell(row, riderCol) ?? '';
      final by = opt(row, 'responded_by');

      records.add(
        CompanionRequest(
          id: opt(row, 'id') ?? '',
          riderId: riderId,
          riderKnownName: users.nameFor(riderId),
          attempt: int.tryParse(opt(row, 'attempt') ?? ''),
          alcohol: alcohol,
          status: (cell(row, statusCol) ?? 'unknown').toLowerCase(),
          createdAt: created,
          expiresAt: parseTimestamp(opt(row, 'expires_at')),
          respondedAt: parseTimestamp(opt(row, 'responded_at')),
          respondedBy: by,
          responderKnownName: users.nameFor(by),
        ),
      );
    }

    records.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return CsvParse(
      records: records,
      rowsRead: read,
      skipped: skipped,
      firstSkip: firstSkip,
      unreadableNumbers: badNumbers,
    );
  }
}

class CompanionAnalytics {
  final List<CompanionRequest> requests;
  CompanionAnalytics(this.requests);

  int get total => requests.length;
  int count(String status) => requests.where((r) => r.status == status).length;

  /// Request counts per status that actually occurs in the data.
  late final Map<String, int> statusCounts = () {
    final map = <String, int>{};
    for (final r in requests) {
      map[r.status] = (map[r.status] ?? 0) + 1;
    }
    const order = ['used', 'pending', 'expired', 'declined'];
    int rank(String s) {
      final i = order.indexOf(s);
      return i < 0 ? order.length : i;
    }

    final keys = map.keys.toList()
      ..sort((x, y) {
        final byRank = rank(x).compareTo(rank(y));
        return byRank != 0 ? byRank : x.compareTo(y);
      });
    return {for (final k in keys) k: map[k]!};
  }();

  late final List<double> responseTimes = requests
      .map((r) => r.responseSeconds)
      .whereType<double>()
      .toList();

  double? get averageResponseSeconds => responseTimes.isEmpty
      ? null
      : responseTimes.reduce((a, b) => a + b) / responseTimes.length;
}

// ============================================================
// RIDE ANALYTICS
// ============================================================

class DayStat {
  final DateTime day;
  final Map<Outcome, int> counts;
  const DayStat(this.day, this.counts);
  int count(Outcome o) => counts[o] ?? 0;
  int get total => counts.values.fold(0, (a, b) => a + b);
}

DateTime dayOf(DateTime d) {
  final local = d.toLocal();
  return DateTime(local.year, local.month, local.day);
}

class Analytics {
  final List<Ride> rides;
  Analytics(this.rides);

  late final int total = rides.length;

  late final Map<Outcome, int> byOutcome = {
    for (final o in Outcome.values)
      o: rides.where((r) => r.outcome == o).length,
  };

  int count(Outcome o) => byOutcome[o] ?? 0;

  /// Sessions whose recorded status ended in success or failure.
  late final int resolved = rides.where((r) => r.outcome.isResolved).length;

  late final int failures = rides.where((r) => r.outcome.isFailure).length;

  double? get failureRate => resolved == 0 ? null : failures / resolved * 100;

  /// Rides that have a Final BrAC value in the CSV; others are left out.
  late final List<Ride> withFinal = rides
      .where((r) => r.finalReading != null)
      .toList();

  late final double? avgFinal = withFinal.isEmpty
      ? null
      : withFinal.map((r) => r.finalReading!).reduce((a, b) => a + b) /
            withFinal.length;

  late final Ride? peakReading = withFinal.isEmpty
      ? null
      : withFinal.reduce((a, b) => a.finalReading! >= b.finalReading! ? a : b);

  late final int overLimit = withFinal.where((r) => r.overLimit).length;

  late final int riders = rides
      .map((r) => r.rider)
      .where((rider) => rider.isNotEmpty)
      .toSet()
      .length;

  late final List<int> bracCounts = [
    for (final range in bracRanges)
      withFinal.where((r) => range.contains(r.finalReading!)).length,
  ];

  /// Days that have at least one ride, oldest first.
  late final List<DayStat> daily = () {
    final map = <DateTime, Map<Outcome, int>>{};
    for (final r in rides) {
      final counts = map.putIfAbsent(dayOf(r.started), () => {});
      counts[r.outcome] = (counts[r.outcome] ?? 0) + 1;
    }
    final days = map.keys.toList()..sort();
    return [for (final d in days) DayStat(d, map[d]!)];
  }();
}

// ============================================================
// FORMAT HELPERS
// ============================================================

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

const String kNotRecorded = 'Not recorded';

String brac(double? v) => v == null ? '—' : v.toStringAsFixed(3);

String pct(num v) => '${v.toStringAsFixed(1)}%';

String shortId(String v) {
  if (v.isEmpty) return '—';
  return v.length > 8 ? v.substring(0, 8) : v;
}

String shortDate(DateTime d) => '${_months[d.month - 1]} ${d.day}';

String longDate(DateTime d) => '${shortDate(d)}, ${d.year}';

String dateTime(DateTime? date) {
  if (date == null) return '—';
  final d = date.toLocal();
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final minute = d.minute.toString().padLeft(2, '0');
  return '${longDate(d)} · $hour:$minute ${d.hour < 12 ? 'AM' : 'PM'}';
}

String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';

String capitalize(String v) =>
    v.isEmpty ? v : '${v[0].toUpperCase()}${v.substring(1)}';

String duration(double? seconds) {
  if (seconds == null) return '—';
  if (seconds < 10) return '${seconds.toStringAsFixed(1)} sec';
  if (seconds < 60) return '${seconds.round()} sec';
  final minutes = seconds ~/ 60;
  final rest = (seconds % 60).round();
  return rest == 60 ? '${minutes + 1} min 0 sec' : '$minutes min $rest sec';
}

/// "controller_restarted" -> "Controller restarted".
String humanize(String raw) => capitalize(raw.replaceAll('_', ' '));

String? normalizeVerificationMethod(String? method) {
  final value = method?.trim().toLowerCase();
  if (value == null || value.isEmpty || value == 'none') return null;
  return value;
}

String verificationLabel(String? method) {
  final normalized = normalizeVerificationMethod(method);
  return normalized == null ? 'None' : capitalize(normalized);
}

String companionStatusLabel(String status) =>
    status == 'unknown' ? kNotRecorded : capitalize(status);

Color companionStatusColor(String status) {
  switch (status) {
    case 'used':
      return C.green;
    case 'pending':
      return C.indigo;
    case 'expired':
      return C.amber;
    case 'declined':
      return C.red;
    default:
      return C.soft;
  }
}

// ============================================================
// APP
// ============================================================

class MotoLockApp extends StatelessWidget {
  const MotoLockApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: darkMode,
      builder: (context, dark, _) {
        C.dark = dark; // keep the palette in step with the theme
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'MotoLock',
          theme: buildTheme(dark),
          themeAnimationDuration: Duration.zero,
          home: const AnalyticsDashboard(),
        );
      },
    );
  }
}

// ============================================================
// NOTIFICATION MODEL — built only from the loaded data
// ============================================================

class AppNotice {
  final IconData icon;
  final Color color;
  final String title;
  final String detail;
  final VoidCallback? onTap;
  const AppNotice({
    required this.icon,
    required this.color,
    required this.title,
    required this.detail,
    this.onTap,
  });
}

// ============================================================
// DASHBOARD
// ============================================================

class AnalyticsDashboard extends StatefulWidget {
  const AnalyticsDashboard({super.key});

  @override
  State<AnalyticsDashboard> createState() => _AnalyticsDashboardState();
}

class _AnalyticsDashboardState extends State<AnalyticsDashboard> {
  final scrollController = ScrollController();
  final tableSearchController = TextEditingController();
  final overviewKey = GlobalKey();
  final ridesKey = GlobalKey();

  Analytics a = Analytics(const []);
  CompanionAnalytics companion = CompanionAnalytics(const []);
  UserDirectory users = UserDirectory.empty;
  CsvParse<Ride>? rideParse;
  CsvParse<CompanionRequest>? companionParse;
  String? rideError;
  String? companionError;
  String? usersError;
  bool loading = true;

  // Ride record filters — set by the table controls and the charts.
  Outcome? outcomeFilter;
  int? bracFilter; // set by tapping the BrAC chart
  DateTime? dayFilter; // set by tapping the line chart
  bool overLimitOnly = false;
  String riderFilter = 'all';
  String verificationFilter = 'all';
  String search = '';
  static const kNoVerification = '__none__';

  // Companion record filters.
  String companionSearch = '';
  String? companionStatusFilter;
  DateTime? companionDayFilter;
  int companionPage = 0;
  int companionSortColumn = 2; // REQUESTED
  bool companionSortAscending = false; // newest first
  static const companionPageSize = 10;

  bool sidebarOpen = false;

  // Which records the single Records table shows: 0 = ride, 1 = companion.
  int recordsView = 0;

  // Ride table state.
  int page = 0;
  int sortColumn = 2;
  bool sortAscending = true;
  static const pageSize = 10;

  String? selectedRideKey;
  String? selectedCompanionKey;

  @override
  void initState() {
    super.initState();
    darkMode.addListener(onThemeChanged);
    loadAssetData();
  }

  @override
  void dispose() {
    darkMode.removeListener(onThemeChanged);
    scrollController.dispose();
    tableSearchController.dispose();
    super.dispose();
  }

  void onThemeChanged() {
    if (mounted) setState(() {});
  }

  // ==========================================================
  // DATA LOADING
  // ==========================================================

  Future<String?> tryLoad(List<String> paths) async {
    for (final path in paths) {
      try {
        return await rootBundle.loadString(path);
      } catch (_) {
        // try the next candidate
      }
    }
    return null;
  }

  /// Loads the CSV assets at runtime. Each file is loaded on its own, so one
  /// bad file does not hide the others.
  Future<void> loadAssetData() async {
    String? rideLoadError;
    String? companionLoadError;
    final rideText = await tryLoad(['assets/ride.csv']);
    if (rideText == null) rideLoadError = 'Ride data could not be loaded.';
    final companionText = await tryLoad(['assets/companion.csv']);
    if (companionText == null) {
      companionLoadError = 'Companion data could not be loaded.';
    }
    // users.csv is the source of rider names (the export may carry a
    // doubled extension, so both spellings are tried).
    final usersText = await tryLoad([
      'assets/users.csv',
      'assets/users.csv.csv',
    ]);
    if (!mounted) return;
    setState(
      () => applyCsv(
        rideText: rideText,
        companionText: companionText,
        usersText: usersText,
        rideLoadError: rideLoadError,
        companionLoadError: companionLoadError,
      ),
    );
  }

  void loadBuiltInData() {
    setState(() => loading = true);
    loadAssetData();
  }

  /// Parses the CSV texts and resets every filter. Call inside setState.
  void applyCsv({
    String? rideText,
    String? companionText,
    String? usersText,
    String? rideLoadError,
    String? companionLoadError,
  }) {
    rideError = rideLoadError;
    companionError = companionLoadError;
    usersError = null;
    rideParse = null;
    companionParse = null;
    users = UserDirectory.empty;

    // Users first: rider names are resolved while the other files are read.
    if (usersText == null) {
      usersError =
          'User names could not be loaded; rider IDs are shown instead.';
    } else {
      try {
        users = UserDirectory.parse(usersText);
      } on FormatException catch (e) {
        usersError = '${e.message} Rider IDs are shown instead.';
      } catch (_) {
        usersError =
            'User names could not be read; rider IDs are shown instead.';
      }
    }

    if (rideText != null) {
      try {
        rideParse = RideCsv.parse(rideText, users);
      } on FormatException catch (e) {
        rideError = e.message;
      } catch (e) {
        rideError = 'Ride data could not be read: $e';
      }
    }
    if (companionText != null) {
      try {
        companionParse = CompanionRequestCsv.parse(companionText, users);
      } on FormatException catch (e) {
        companionError = e.message;
      } catch (e) {
        companionError = 'Companion data could not be read: $e';
      }
    }

    a = Analytics(rideParse?.records ?? <Ride>[]);
    companion = CompanionAnalytics(
      companionParse?.records ?? <CompanionRequest>[],
    );
    clearFilters();
    clearCompanionFilters();
    loading = false;
  }

  void clearFilters() {
    outcomeFilter = null;
    bracFilter = null;
    dayFilter = null;
    overLimitOnly = false;
    riderFilter = 'all';
    verificationFilter = 'all';
    search = '';
    page = 0;
    companionSearch = '';
    companionPage = 0;
    tableSearchController.clear();
  }

  /// Resets the companion view. The search text is shared by both views.
  void clearCompanionFilters() {
    companionStatusFilter = null;
    companionDayFilter = null;
    companionPage = 0;
    search = '';
    companionSearch = '';
    page = 0;
    tableSearchController.clear();
  }

  bool get hasFilters =>
      outcomeFilter != null ||
      bracFilter != null ||
      dayFilter != null ||
      overLimitOnly ||
      riderFilter != 'all' ||
      verificationFilter != 'all' ||
      search.isNotEmpty;

  bool get hasCompanionFilters =>
      companionStatusFilter != null ||
      companionDayFilter != null ||
      companionSearch.isNotEmpty;

  void scrollToSection(GlobalKey key, {bool closeDrawer = false}) {
    if (closeDrawer) Navigator.of(context).pop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = key.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeInOutCubic,
          alignment: 0.03,
        );
      }
    });
  }

  /// Applies a filter coming from a chart or notification.
  void drillDown(void Function() apply) {
    setState(() {
      clearFilters();
      apply();
      recordsView = 0;
    });
    scrollToSection(ridesKey);
  }

  // ==========================================================
  // LOAD PROBLEMS (shown only when something is actually wrong)
  // ==========================================================

  List<String> get loadProblems {
    final problems = <String>[];
    if (usersError != null) problems.add(usersError!);
    if (rideError != null) {
      problems.add(rideError!);
    } else if (rideParse != null) {
      final p = rideParse!;
      if (p.rowsRead == 0)
        problems.add('The ride data contains no ride records.');
      if (p.skipped > 0) {
        problems.add(
          'Ride data: ${plural(p.skipped, 'row')} skipped (${p.firstSkip}).',
        );
      }
      if (p.unreadableNumbers > 0) {
        problems.add(
          'Ride data: ${plural(p.unreadableNumbers, 'BrAC value')} could not be '
          'read as a number and shown as not recorded.',
        );
      }
    }
    if (companionError != null) {
      problems.add(companionError!);
    } else if (companionParse != null) {
      final p = companionParse!;
      if (p.rowsRead == 0) {
        problems.add('The companion data contains no companion requests.');
      }
      if (p.skipped > 0) {
        problems.add(
          'Companion data: ${plural(p.skipped, 'row')} skipped (${p.firstSkip}).',
        );
      }
    }
    return problems;
  }

  // ==========================================================
  // NOTIFICATIONS — derived from the loaded records only
  // ==========================================================

  List<CompanionRequest> get pendingRequests =>
      companion.requests.where((r) => r.status == 'pending').toList();

  Ride? get latestFailedTest {
    for (final r in a.rides) {
      // rides are sorted newest first at parse time
      if (r.outcome == Outcome.blocked) return r;
    }
    return null;
  }

  /// Items that need attention (counted on the bell).
  List<AppNotice> get attentionNotices {
    final list = <AppNotice>[];
    for (final r in pendingRequests) {
      list.add(
        AppNotice(
          icon: Icons.support_agent_rounded,
          color: C.indigo,
          title: 'Companion request pending',
          detail:
              '${r.riderName}${r.alcohol == null ? '' : ' · BrAC ${brac(r.alcohol)}'}'
              ' · ${dateTime(r.createdAt)}',
          onTap: () => filterCompanionStatus('pending'),
        ),
      );
    }
    for (final p in loadProblems) {
      list.add(
        AppNotice(
          icon: Icons.error_outline_rounded,
          color: C.red,
          title: 'Data issue',
          detail: p,
        ),
      );
    }
    return list;
  }

  /// Informational items (not counted on the bell).
  List<AppNotice> get activityNotices {
    final list = <AppNotice>[];
    final failed = latestFailedTest;
    if (failed != null) {
      list.add(
        AppNotice(
          icon: Icons.no_drinks_rounded,
          color: C.red,
          title: 'Latest failed breath test',
          detail:
              '${failed.riderName} · BrAC ${brac(failed.finalReading)}'
              ' · ${dateTime(failed.started)}',
          onTap: () => drillDown(() => outcomeFilter = Outcome.blocked),
        ),
      );
    }
    return list;
  }

  Widget notificationBell() {
    final attention = attentionNotices;
    final activity = activityNotices;
    final menuWidth = math.max(
      0.0,
      math.min(300.0, MediaQuery.sizeOf(context).width - 32),
    );

    Widget sectionLabel(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          letterSpacing: 0.8,
          fontWeight: FontWeight.w600,
          color: C.gray,
        ),
      ),
    );

    Widget noticeTile(AppNotice n) {
      return MenuItemButton(
        onPressed: n.onTap ?? () {},
        style: ButtonStyle(
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          overlayColor: WidgetStatePropertyAll(C.border.withAlpha(90)),
        ),
        child: SizedBox(
          width: menuWidth,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: n.color.withAlpha(30),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(n.icon, size: 17, color: n.color),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        n.title,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: C.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        n.detail,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.35,
                          color: C.gray,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final items = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Text(
          'Notifications',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: C.ink,
          ),
        ),
      ),
      if (attention.isEmpty && activity.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: SizedBox(
            width: math.max(0.0, menuWidth - 32),
            child: Text(
              'You are all caught up. Nothing needs attention right now.',
              style: TextStyle(fontSize: 12, color: C.gray),
            ),
          ),
        ),
      if (attention.isNotEmpty) ...[
        sectionLabel('NEEDS ATTENTION'),
        for (final n in attention.take(6)) noticeTile(n),
        if (attention.length > 6)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              '+${attention.length - 6} more',
              style: TextStyle(fontSize: 11.5, color: C.gray),
            ),
          ),
      ],
      if (activity.isNotEmpty) ...[
        sectionLabel('LATEST ACTIVITY'),
        for (final n in activity) noticeTile(n),
      ],
      const SizedBox(height: 6),
    ];

    return MenuAnchor(
      style: menuStyle.copyWith(
        maximumSize: WidgetStatePropertyAll(Size(menuWidth, 380)),
        elevation: const WidgetStatePropertyAll(8),
        shadowColor: WidgetStatePropertyAll(
          C.dark ? Colors.black : const Color(0x33101217),
        ),
      ),
      menuChildren: items,
      builder: (context, controller, _) => headerIconButton(
        icon: Icons.notifications_none_rounded,
        badge: attention.length,
        onTap: () {
          if (controller.isOpen) {
            controller.close();
            return;
          }
          // Float the popup under the bell with a 16px gap from the screen
          // edges so it never sticks to the side of the window.
          final box = context.findRenderObject() as RenderBox;
          final origin = box.localToGlobal(Offset.zero);
          final screenW = MediaQuery.sizeOf(context).width;
          final left = (origin.dx + box.size.width - menuWidth).clamp(
            16.0,
            math.max(16.0, screenW - 16 - menuWidth),
          );
          controller.open(
            position: Offset(left - origin.dx, box.size.height + 8),
          );
        },
      ),
    );
  }

  Widget headerIconButton({
    required IconData icon,
    required VoidCallback onTap,
    int badge = 0,
  }) {
    return Material(
      color: C.raised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kControlRadius),
        side: BorderSide(color: C.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        canRequestFocus: false,
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        splashColor: Colors.transparent,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        onTap: onTap,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(icon, size: 21, color: C.ink2),
              if (badge > 0)
                Positioned(
                  top: 5,
                  right: 5,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 16),
                    height: 16,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: C.red,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: C.card, width: 1.5),
                    ),
                    child: Text(
                      badge > 9 ? '9+' : '$badge',
                      style: const TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ==========================================================
  // FILTERED + SORTED RIDE RECORDS
  // ==========================================================

  List<Ride> get filtered {
    final query = search.trim().toLowerCase();
    final range = bracFilter == null ? null : bracRanges[bracFilter!];

    final rows = a.rides.where((r) {
      if (outcomeFilter != null && r.outcome != outcomeFilter) return false;
      if (dayFilter != null && dayOf(r.started) != dayFilter) return false;
      if (range != null &&
          (r.finalReading == null || !range.contains(r.finalReading!))) {
        return false;
      }
      if (overLimitOnly && !r.overLimit) return false;
      if (riderFilter != 'all' && r.rider != riderFilter) return false;
      if (verificationFilter != 'all' &&
          (r.verificationMethod ?? kNoVerification) != verificationFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return [
        r.id,
        r.rider,
        r.riderName,
        r.knownName ?? '',
        r.device ?? '',
        r.status,
        humanize(r.status),
        r.outcome.label,
        r.result,
        r.endReason ?? '',
        r.verificationMethod ?? '',
        verificationLabel(r.verificationMethod),
        r.verificationResult ?? '',
        r.attempt == null ? '' : 'attempt ${r.attempt}',
        brac(r.finalReading),
        dateTime(r.started),
      ].any((text) => text.toLowerCase().contains(query));
    }).toList();

    int compare<T extends Comparable>(T? x, T? y) {
      if (x == null && y == null) return 0;
      if (x == null) return 1; // empty values always last
      if (y == null) return -1;
      return sortAscending ? x.compareTo(y) : y.compareTo(x);
    }

    rows.sort((x, y) {
      switch (sortColumn) {
        case 0:
          return compare(
            x.rider.isEmpty ? null : x.riderName.toLowerCase(),
            y.rider.isEmpty ? null : y.riderName.toLowerCase(),
          );
        case 1:
          return compare(x.device, y.device);
        case 3:
          return compare(x.finalReading, y.finalReading);
        case 4:
          return compare(x.attempt, y.attempt);
        case 5:
          return compare(x.verificationMethod, y.verificationMethod);
        case 6:
          return compare(x.outcome.index, y.outcome.index);
        default:
          return compare(x.started, y.started);
      }
    });
    return rows;
  }

  /// Distinct rider ids in the ride data with their session counts.
  List<MapEntry<String, int>> get riderOptions {
    final counts = <String, int>{};
    for (final r in a.rides) {
      if (r.rider.isEmpty) continue;
      counts[r.rider] = (counts[r.rider] ?? 0) + 1;
    }
    return counts.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
  }

  String riderNameFor(String id) =>
      users.nameFor(id) ?? (id.isEmpty ? 'Unknown rider' : shortId(id));

  List<String> get verificationOptions {
    final methods = <String>{};
    var hasNone = false;
    for (final r in a.rides) {
      final m = r.verificationMethod;
      if (m != null)
        methods.add(m);
      else
        hasNone = true;
    }
    if (hasNone) methods.add(kNoVerification);
    return methods.toList()..sort();
  }

  // ==========================================================
  // FILTERED + SORTED COMPANION RECORDS
  // ==========================================================

  List<CompanionRequest> get filteredCompanionRequests {
    final query = companionSearch.trim().toLowerCase();
    final rows = companion.requests.where((request) {
      if (companionStatusFilter != null &&
          request.status != companionStatusFilter) {
        return false;
      }
      if (companionDayFilter != null &&
          dayOf(request.createdAt) != companionDayFilter) {
        return false;
      }
      if (query.isEmpty) return true;
      return [
        request.riderId,
        request.riderName,
        request.riderKnownName ?? '',
        request.status,
        request.id,
        request.respondedBy ?? '',
        request.responderName ?? '',
        request.attempt == null ? '' : 'attempt ${request.attempt}',
        brac(request.alcohol),
        dateTime(request.createdAt),
      ].any((text) => text.toLowerCase().contains(query));
    }).toList();

    int compare<T extends Comparable>(T? x, T? y) {
      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;
      return companionSortAscending ? x.compareTo(y) : y.compareTo(x);
    }

    rows.sort((x, y) {
      switch (companionSortColumn) {
        case 0:
          return compare(
            x.responderName?.toLowerCase(),
            y.responderName?.toLowerCase(),
          );
        case 1:
          return compare(
            x.riderId.isEmpty ? null : x.riderName.toLowerCase(),
            y.riderId.isEmpty ? null : y.riderName.toLowerCase(),
          );
        case 3:
          return compare(x.alcohol, y.alcohol);
        case 4:
          return compare(x.attempt, y.attempt);
        case 5:
          return compare(x.status, y.status);
        case 6:
          return compare(x.responseSeconds, y.responseSeconds);
        default:
          return compare(x.createdAt, y.createdAt);
      }
    });
    return rows;
  }

  // ==========================================================
  // SHARED CONTROLS
  // ==========================================================

  void onSearchChanged(String text) {
    setState(() {
      search = text;
      companionSearch = text;
      page = 0;
      companionPage = 0;
    });
  }

  void setOutcome(Outcome? o) => setState(() {
    outcomeFilter = o;
    page = 0;
  });

  void setRider(String id) => setState(() {
    riderFilter = id;
    page = 0;
  });

  void setVerification(String m) => setState(() {
    verificationFilter = m;
    page = 0;
  });

  void setCompanionStatus(String? status) => setState(() {
    companionStatusFilter = status;
    companionPage = 0;
  });

  void filterCompanionStatus(String status) {
    setState(() {
      companionStatusFilter = status;
      companionDayFilter = null;
      companionPage = 0;
      recordsView = 1;
    });
    scrollToSection(ridesKey);
  }

  MenuStyle get menuStyle => MenuStyle(
    backgroundColor: WidgetStatePropertyAll(C.card),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(vertical: 6)),
    maximumSize: const WidgetStatePropertyAll(Size.fromHeight(380)),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: C.border),
      ),
    ),
  );

  Widget menuItem(String label, bool selected, VoidCallback onTap) {
    return MenuItemButton(
      onPressed: onTap,
      trailingIcon: selected
          ? const Icon(Icons.check_rounded, size: 16, color: C.red)
          : null,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          color: selected ? C.red : C.ink2,
        ),
      ),
    );
  }

  /// Face of every table dropdown: fixed height, radius and type size.
  Widget controlButton({
    required String label,
    String? value,
    IconData? trailing,
    bool active = false,
    required VoidCallback onTap,
  }) {
    return Material(
      color: active ? C.softRed : C.raised,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(kControlRadius),
        side: BorderSide(color: active ? C.red.withAlpha(110) : C.border),
      ),
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: kControlHeight,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: C.ink2,
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 6),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: active ? C.redText : C.ink,
                  ),
                ),
              ],
              if (trailing != null) ...[
                const SizedBox(width: 6),
                Icon(trailing, size: 16, color: C.gray),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget menuSelect({
    required String label,
    required String valueText,
    required String selected,
    required String defaultKey,
    required List<(String, String)> options,
    required ValueChanged<String> onSelected,
  }) {
    return MenuAnchor(
      style: menuStyle,
      menuChildren: [
        for (final o in options)
          menuItem(o.$2, o.$1 == selected, () => onSelected(o.$1)),
      ],
      builder: (context, controller, _) => controlButton(
        label: label,
        value: valueText,
        trailing: Icons.expand_more_rounded,
        active: selected != defaultKey,
        onTap: () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Widget statusChoice(
    String label,
    bool selected,
    VoidCallback onTap,
    Color dot,
  ) {
    return ChoiceChip(
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => onTap(),
      avatar: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: selected ? Colors.white : dot,
          shape: BoxShape.circle,
        ),
      ),
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: selected ? Colors.white : C.ink2,
      ),
      selectedColor: C.red,
      backgroundColor: C.card,
      side: BorderSide(color: selected ? C.red : C.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    );
  }

  /// Search + filter row of the records table: one row on wide screens,
  /// stacked on narrow ones.
  Widget recordsToolbar({
    required String hint,
    required List<Widget> controls,
  }) {
    return LayoutBuilder(
      builder: (context, box) {
        final searchField = SearchField(
          controller: tableSearchController,
          hint: hint,
          onChanged: onSearchChanged,
          onClear: clearSearch,
        );
        final group = Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: controls,
        );
        if (box.maxWidth < 760) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [searchField, const SizedBox(height: 10), group],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(width: 280, child: searchField),
            const SizedBox(width: 12),
            Expanded(child: group),
          ],
        );
      },
    );
  }

  // ==========================================================
  // LAYOUT
  // ==========================================================

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 1100;
        final pad = constraints.maxWidth >= 700 ? 28.0 : 16.0;

        return Scaffold(
          backgroundColor: C.surface,
          drawer: desktop
              ? null
              : Drawer(
                  backgroundColor: C.card,
                  width: 260,
                  child: SafeArea(child: sidebar(closeDrawer: true)),
                ),
          body: Row(
            children: [
              if (desktop)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  width: sidebarOpen ? 260 : 76,
                  child: sidebar(expanded: sidebarOpen),
                ),
              Expanded(
                child: Column(
                  children: [
                    topbar(desktop),
                    Expanded(
                      child: SingleChildScrollView(
                        controller: scrollController,
                        padding: EdgeInsets.fromLTRB(pad, 28, pad, 64),
                        child: SizedBox(
                          width: double.infinity,
                          child: content(),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ==========================================================
  // SIDEBAR
  // ==========================================================

  Widget logo(double size) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.25),
      child: Image.memory(
        kLogoBytes,
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) =>
            Icon(Icons.shield_rounded, color: C.red, size: size),
      ),
    );
  }

  Widget sidebar({bool expanded = true, bool closeDrawer = false}) {
    return Container(
      decoration: BoxDecoration(
        color: C.card,
        border: Border(right: BorderSide(color: C.border)),
      ),
      child: ClipRect(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = expanded && constraints.maxWidth > 200;
            return Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 20 : 14,
                24,
                wide ? 20 : 14,
                20,
              ),
              child: Column(
                crossAxisAlignment: wide
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Row(
                    mainAxisAlignment: wide
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      logo(32),
                      if (wide) ...[
                        const SizedBox(width: 8),
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: 'Moto',
                                style: TextStyle(color: C.ink),
                              ),
                              const TextSpan(
                                text: 'Lock',
                                style: TextStyle(color: C.red),
                              ),
                            ],
                          ),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 28),
                  Padding(
                    padding: const EdgeInsets.only(top: 12, bottom: 8),
                    child: Text(
                      'MAIN',
                      style: TextStyle(
                        fontSize: wide ? 11 : 9,
                        letterSpacing: 1,
                        color: C.gray,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  Tooltip(
                    message: wide ? '' : 'Dashboard',
                    child: Material(
                      color: C.red.withAlpha(31),
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: () {
                          if (closeDrawer) Navigator.of(context).pop();
                          scrollController.animateTo(
                            0,
                            duration: const Duration(milliseconds: 350),
                            curve: Curves.easeInOutCubic,
                          );
                        },
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: wide ? 12 : 14,
                            vertical: 11,
                          ),
                          child: Row(
                            mainAxisSize: wide
                                ? MainAxisSize.max
                                : MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.dashboard_rounded,
                                size: 18,
                                color: C.red,
                              ),
                              if (wide) ...[
                                const SizedBox(width: 10),
                                const Text(
                                  'Dashboard',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: C.red,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Divider(color: C.border, height: 32),
                  Row(
                    mainAxisAlignment: wide
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      Tooltip(
                        message: wide ? '' : 'Lee Ji-eun',
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: C.red,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.group_rounded,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (wide) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Lee Ji-eun',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: C.ink,
                                ),
                              ),
                              Text(
                                'System Administrator',
                                style: TextStyle(fontSize: 11, color: C.gray),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // ==========================================================
  // TOP BAR — date/time on the left, bell + theme toggle on the right
  // ==========================================================

  Widget topbar(bool desktop) {
    return Container(
      height: 72,
      padding: EdgeInsets.symmetric(horizontal: desktop ? 24 : 12),
      decoration: BoxDecoration(
        color: C.card,
        border: Border(bottom: BorderSide(color: C.border)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final showClock = box.maxWidth >= 560;
          return Row(
            children: [
              Builder(
                builder: (ctx) => IconButton(
                  onPressed: () => desktop
                      ? setState(() => sidebarOpen = !sidebarOpen)
                      : Scaffold.of(ctx).openDrawer(),
                  icon: Icon(Icons.menu_rounded, color: C.ink),
                ),
              ),
              const SizedBox(width: 8),
              if (showClock)
                Expanded(child: LiveClock(dark: C.dark))
              else
                const Spacer(),
              const SizedBox(width: 12),
              notificationBell(),
              const SizedBox(width: 10),
              headerIconButton(
                icon: C.dark
                    ? Icons.light_mode_rounded
                    : Icons.dark_mode_rounded,
                onTap: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  setDarkMode(!C.dark);
                },
              ),
            ],
          );
        },
      ),
    );
  }

  // ==========================================================
  // PAGE CONTENT
  // ==========================================================

  String get noRideMessage => rideError != null
      ? 'Ride data could not be loaded.'
      : 'There are no ride records.';

  String get noCompanionMessage => companionError != null
      ? 'Companion data could not be loaded.'
      : 'There are no companion requests.';

  Widget content() {
    if (loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 120),
        child: Center(child: CircularProgressIndicator(color: C.red)),
      );
    }

    if (rideError != null && companionError != null) {
      return panel(
        title: 'Unable to load dashboard data',
        subtitle:
            'Neither data file could be used. Check that the CSV assets are '
            'listed under flutter > assets in pubspec.yaml and use the expected headers.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              '$rideError\n$companionError',
              style: TextStyle(color: C.redText, height: 1.5),
            ),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: loadBuiltInData,
              child: const Text('Reload data'),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        KeyedSubtree(
          key: overviewKey,
          child: Text(
            'Dashboard',
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              color: C.ink,
              letterSpacing: -0.6,
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Monitor MotoLock ride sessions, Final BrAC results and companion requests',
          style: TextStyle(fontSize: 13.5, color: C.gray),
        ),
        const SizedBox(height: 22),
        loadProblemBanner(),
        kpiGrid(),
        const SizedBox(height: 36),
        sectionHeading('Charts & Trends'),
        const SizedBox(height: 16),
        chartSection(),
        const SizedBox(height: 36),
        KeyedSubtree(
          key: ridesKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              sectionHeading('Records'),
              const SizedBox(height: 16),
              recordsPanel(),
            ],
          ),
        ),
      ],
    );
  }

  Widget loadProblemBanner() {
    final problems = loadProblems;
    if (problems.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: C.softRed,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: C.red.withAlpha(90)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.error_outline_rounded, color: C.red, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final text in problems)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Text(
                        text,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: C.redText,
                          height: 1.4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget sectionHeading(String title) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 22,
          decoration: BoxDecoration(
            color: C.red,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: C.ink,
              letterSpacing: -0.3,
            ),
          ),
        ),
      ],
    );
  }

  BoxDecoration card() {
    return BoxDecoration(
      color: C.card,
      borderRadius: BorderRadius.circular(kCardRadius),
      border: Border.all(color: C.border),
      boxShadow: [
        BoxShadow(color: C.shadow, blurRadius: 14, offset: const Offset(0, 4)),
      ],
    );
  }

  Widget panel({
    required String title,
    String? subtitle,
    required Widget child,
    bool fill = false,
  }) {
    return Container(
      width: fill ? null : double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w600,
              color: C.ink,
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: C.gray),
            ),
          ],
          SizedBox(height: subtitle == null ? 16 : 20),
          child,
          if (fill) const Spacer(),
        ],
      ),
    );
  }

  Widget legendItem(String text, Color color, {VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 7),
            Text(text, style: TextStyle(fontSize: 11.5, color: C.ink2)),
          ],
        ),
      ),
    );
  }

  Widget emptyChart(String text) {
    return SizedBox(
      height: kPlotHeight,
      child: Center(
        child: Text(text, style: TextStyle(color: C.gray)),
      ),
    );
  }

  /// Lays items out in rows of equal-width cells; cells in a row stretch to
  /// the tallest one so neighbours share top and bottom edges.
  Widget equalHeightGrid(
    List<Widget> items, {
    required double minItemWidth,
    double spacing = kGap,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = math.max(
          1,
          math.min(
            items.length,
            ((constraints.maxWidth + spacing) / (minItemWidth + spacing))
                .floor(),
          ),
        );
        final rows = <Widget>[];
        for (var start = 0; start < items.length; start += columns) {
          final chunk = items.sublist(
            start,
            math.min(start + columns, items.length),
          );
          final cells = <Widget>[];
          for (var i = 0; i < columns; i++) {
            if (i > 0) cells.add(SizedBox(width: spacing));
            cells.add(
              Expanded(child: i < chunk.length ? chunk[i] : const SizedBox()),
            );
          }
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: cells,
              ),
            ),
          );
        }
        return Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) SizedBox(height: spacing),
              rows[i],
            ],
          ],
        );
      },
    );
  }

  // ==========================================================
  // KPI CARDS — every value is calculated from the loaded CSV rows
  // ==========================================================

  Widget kpiGrid() {
    final hasRides = a.total > 0;
    final hasCompanion = companion.total > 0;
    final failureRate = a.failureRate;
    final avgFinal = a.avgFinal;
    final peak = a.peakReading;
    final avgResponse = companion.averageResponseSeconds;

    final rideRange = a.daily.isEmpty
        ? ''
        : '${shortDate(a.daily.first.day)} – ${longDate(a.daily.last.day)}';

    // "N/A" = no data to calculate from; a real zero shows as 0.
    final cards = [
      KpiCard(
        title: 'Total Ride Sessions',
        value: hasRides ? '${a.total}' : 'N/A',
        caption: hasRides
            ? '$rideRange · ${a.riders == 0 ? 'riders not recorded' : plural(a.riders, 'rider')}'
            : noRideMessage,
        icon: Icons.two_wheeler_rounded,
        accent: C.red,
      ),
      KpiCard(
        title: 'Failure Rate',
        value: failureRate == null ? 'N/A' : pct(failureRate),
        caption: failureRate == null
            ? (hasRides ? 'No session has a final status yet' : noRideMessage)
            : '${a.failures} of ${a.resolved} sessions with a final status failed',
        icon: Icons.error_outline_rounded,
        accent: C.amber,
        progress: failureRate == null ? null : failureRate / 100,
      ),
      KpiCard(
        title: 'Average Final BrAC',
        value: avgFinal == null ? 'N/A' : brac(avgFinal),
        caption: avgFinal == null
            ? (hasRides ? 'No session has a Final BrAC reading' : noRideMessage)
            : '${plural(a.overLimit, 'reading')} at or above ${brac(kAlcoholLimit)}'
                  '${peak == null ? '' : ' · peak ${brac(peak.finalReading)}'}',
        icon: Icons.air_rounded,
        accent: C.indigo,
      ),
      KpiCard(
        title: 'Companion Requests',
        value: hasCompanion ? '${companion.total}' : 'N/A',
        caption: hasCompanion
            ? companion.statusCounts.entries
                      .map(
                        (e) =>
                            '${e.value} ${companionStatusLabel(e.key).toLowerCase()}',
                      )
                      .join(' · ') +
                  (avgResponse == null
                      ? ''
                      : ' · avg reply ${duration(avgResponse)}')
            : noCompanionMessage,
        icon: Icons.support_agent_rounded,
        accent: C.green,
      ),
    ];

    return equalHeightGrid(cards, minItemWidth: 250);
  }

  // ==========================================================
  // CHARTS
  // ==========================================================

  Widget chartSection() {
    // Exactly three charts:
    //   line - ride sessions over time      (ride data)
    //   bar  - Final BrAC range comparison  (ride data)
    //   pie  - companion request outcomes   (companion data)
    Widget trend({bool fill = false}) => panel(
      title: 'Daily Ride Sessions',
      subtitle: 'Sessions per day by outcome',
      child: dailyLine(),
      fill: fill,
    );
    Widget distribution({bool fill = false}) => panel(
      title: 'Final BrAC Distribution',
      subtitle: 'Sessions per Final BrAC range',
      child: bracBars(),
      fill: fill,
    );
    Widget outcomes({bool fill = false}) => panel(
      title: 'Companion Request Outcomes',
      subtitle: 'Share of requests with a final outcome',
      child: companionPie(),
      fill: fill,
    );

    Widget equalRow(List<Widget> panels) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < panels.length; i++) ...[
              if (i > 0) const SizedBox(width: kGap),
              Expanded(child: panels[i]),
            ],
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 1100) {
          return equalRow([
            trend(fill: true),
            distribution(fill: true),
            outcomes(fill: true),
          ]);
        }
        if (constraints.maxWidth >= 720) {
          return Column(
            children: [
              trend(),
              const SizedBox(height: kGap),
              equalRow([distribution(fill: true), outcomes(fill: true)]),
            ],
          );
        }
        return Column(
          children: [
            trend(),
            const SizedBox(height: kGap),
            distribution(),
            const SizedBox(height: kGap),
            outcomes(),
          ],
        );
      },
    );
  }

  // ---------- PIE: companion request outcomes ----------

  List<MapEntry<String, int>> get companionOutcomes => companion
      .statusCounts
      .entries
      .where((e) => e.key != 'pending' && e.key != 'unknown')
      .toList();

  Widget companionPie() {
    if (companion.total == 0) return emptyChart(noCompanionMessage);
    final outcomes = companionOutcomes;
    final resolved = outcomes.fold<int>(0, (sum, e) => sum + e.value);
    if (resolved == 0)
      return emptyChart('No companion request has a final outcome yet.');

    return Column(
      children: [
        SizedBox(
          height: kPlotHeight,
          child: Stack(
            alignment: Alignment.center,
            children: [
              PieChart(
                PieChartData(
                  sectionsSpace: 3,
                  centerSpaceRadius: 54,
                  borderData: FlBorderData(show: false),
                  pieTouchData: PieTouchData(
                    touchCallback: (event, response) {
                      if (event is! FlTapUpEvent) return;
                      final i = response?.touchedSection?.touchedSectionIndex;
                      if (i == null || i < 0 || i >= outcomes.length) return;
                      filterCompanionStatus(outcomes[i].key);
                    },
                  ),
                  sections: [
                    for (final e in outcomes)
                      PieChartSectionData(
                        value: e.value.toDouble(),
                        color:
                            companionStatusFilter == null ||
                                companionStatusFilter == e.key
                            ? companionStatusColor(e.key)
                            : companionStatusColor(e.key).withAlpha(70),
                        radius: 40,
                        title: e.value / resolved >= 0.08
                            ? pct(e.value / resolved * 100)
                            : '',
                        titleStyle: const TextStyle(
                          fontFamily: kFont,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                  ],
                ),
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeInOutCubic,
              ),
              IgnorePointer(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$resolved',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        color: C.ink,
                      ),
                    ),
                    Text(
                      'requests',
                      style: TextStyle(fontSize: 11, color: C.gray),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 14,
          alignment: WrapAlignment.center,
          children: [
            for (final e in outcomes)
              legendItem(
                '${companionStatusLabel(e.key)}  ${e.value} · '
                '${pct(e.value / resolved * 100)}',
                companionStatusColor(e.key),
                onTap: () => filterCompanionStatus(e.key),
              ),
          ],
        ),
      ],
    );
  }

  // ---------- BAR: Final BrAC distribution ----------

  String bracAxisLabel(int i) {
    final parts = bracRanges[i].label.split('–');
    return parts.length == 2
        ? '${parts[0]}–\n${parts[1]}'
        : bracRanges[i].label;
  }

  Widget bracBars() {
    if (a.withFinal.isEmpty) {
      return emptyChart(
        a.total == 0 ? noRideMessage : 'No session has a Final BrAC reading.',
      );
    }
    final counts = a.bracCounts;
    final peak = counts.reduce(math.max);
    final step = math.max(1, (peak / 4).ceil());
    final maxY = (step * 4).toDouble();

    Color colorFor(int i) {
      final base = bracRanges[i].overLimit ? C.red : C.green;
      return bracFilter == null || bracFilter == i ? base : base.withAlpha(60);
    }

    return Column(
      children: [
        SizedBox(
          height: kPlotHeight,
          child: BarChart(
            BarChartData(
              minY: 0,
              maxY: maxY,
              alignment: BarChartAlignment.spaceAround,
              borderData: FlBorderData(show: false),
              gridData: FlGridData(
                drawVerticalLine: false,
                horizontalInterval: step.toDouble(),
                getDrawingHorizontalLine: (_) =>
                    FlLine(color: C.border, strokeWidth: 1),
              ),
              barTouchData: BarTouchData(
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => C.tip,
                  tooltipBorderRadius: BorderRadius.circular(8),
                  getTooltipItem: (group, _, rod, _) => BarTooltipItem(
                    'BrAC ${bracRanges[group.x].label}\n',
                    const TextStyle(
                      fontFamily: kFont,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 11,
                    ),
                    children: [
                      TextSpan(
                        text: plural(rod.toY.toInt(), 'session'),
                        style: const TextStyle(
                          fontFamily: kFont,
                          color: Color(0xFFB0B5C1),
                          fontWeight: FontWeight.w500,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                touchCallback: (event, response) {
                  if (event is! FlTapUpEvent) return;
                  final i = response?.spot?.touchedBarGroupIndex;
                  if (i == null || i < 0 || i >= counts.length) return;
                  drillDown(() => bracFilter = i);
                },
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  axisNameSize: 22,
                  axisNameWidget: Text(
                    'Sessions',
                    style: TextStyle(fontSize: 10.5, color: C.gray),
                  ),
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 30,
                    interval: step.toDouble(),
                    getTitlesWidget: (v, _) => Text(
                      v.toInt().toString(),
                      style: TextStyle(fontSize: 10, color: C.gray),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  axisNameSize: 22,
                  axisNameWidget: Text(
                    'Final BrAC range',
                    style: TextStyle(fontSize: 10.5, color: C.gray),
                  ),
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 44,
                    getTitlesWidget: (v, _) {
                      final i = v.toInt();
                      if (i < 0 || i >= counts.length)
                        return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          bracAxisLabel(i),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 10,
                            color: bracFilter == i ? C.red : C.gray,
                            fontWeight: bracFilter == i
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              barGroups: [
                for (int i = 0; i < counts.length; i++)
                  BarChartGroupData(
                    x: i,
                    barRods: [
                      BarChartRodData(
                        toY: counts[i].toDouble(),
                        width: 28,
                        color: colorFor(i),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(5),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOutCubic,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 14,
          alignment: WrapAlignment.center,
          children: [
            legendItem('Below ${brac(kAlcoholLimit)} limit', C.green),
            legendItem('At or above limit', C.red),
          ],
        ),
      ],
    );
  }

  // ---------- LINE: daily ride sessions ----------

  Widget dailyLine() {
    final days = a.daily;
    if (days.isEmpty) return emptyChart(noRideMessage);

    // Only the outcomes that occur in the data get a line and legend entry.
    final present = Outcome.values.where((o) => a.count(o) > 0).toList();

    final peak = days.fold<int>(
      0,
      (m, d) => math.max(m, present.map(d.count).reduce(math.max)),
    );
    final step = math.max(1, (peak / 4).ceil());
    final labelStep = math.max(1, (days.length / 5).ceil());
    final selected = dayFilter == null
        ? -1
        : days.indexWhere((d) => d.day == dayFilter);

    LineChartBarData series(Outcome o) {
      return LineChartBarData(
        spots: [
          for (int i = 0; i < days.length; i++)
            FlSpot(i.toDouble(), days[i].count(o).toDouble()),
        ],
        isCurved: true,
        preventCurveOverShooting: true,
        color: o.color,
        barWidth: 2.5,
        dotData: FlDotData(
          show: true,
          checkToShowDot: (spot, _) => spot.y > 0 || spot.x == selected,
          getDotPainter: (spot, _, _, _) => FlDotCirclePainter(
            radius: spot.x == selected ? 6 : 3.5,
            color: o.color,
            strokeWidth: 2,
            strokeColor: C.card,
          ),
        ),
        belowBarData: BarAreaData(
          show: o == Outcome.unlocked,
          color: o.color.withAlpha(24),
        ),
      );
    }

    return Column(
      children: [
        SizedBox(
          height: kPlotHeight,
          child: LineChart(
            LineChartData(
              minX: 0,
              maxX: math.max(1, days.length - 1).toDouble(),
              minY: 0,
              maxY: (step * 4).toDouble(),
              borderData: FlBorderData(show: false),
              gridData: FlGridData(
                drawVerticalLine: false,
                horizontalInterval: step.toDouble(),
                getDrawingHorizontalLine: (_) =>
                    FlLine(color: C.border, strokeWidth: 1),
              ),
              extraLinesData: ExtraLinesData(
                verticalLines: [
                  if (selected >= 0)
                    VerticalLine(
                      x: selected.toDouble(),
                      color: C.red.withAlpha(90),
                      strokeWidth: 1.5,
                      dashArray: [4, 4],
                    ),
                ],
              ),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  axisNameSize: 22,
                  axisNameWidget: Text(
                    'Sessions',
                    style: TextStyle(fontSize: 10.5, color: C.gray),
                  ),
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: step.toDouble(),
                    reservedSize: 30,
                    getTitlesWidget: (v, _) => Text(
                      v.toInt().toString(),
                      style: TextStyle(fontSize: 10, color: C.gray),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  axisNameSize: 22,
                  axisNameWidget: Text(
                    'Date',
                    style: TextStyle(fontSize: 10.5, color: C.gray),
                  ),
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: 1,
                    reservedSize: 30,
                    getTitlesWidget: (v, _) {
                      final i = v.toInt();
                      final lastDay =
                          i == days.length - 1 &&
                          i % labelStep >= labelStep / 2;
                      if (v != i.toDouble() ||
                          i < 0 ||
                          i >= days.length ||
                          (i % labelStep != 0 && !lastDay)) {
                        return const SizedBox.shrink();
                      }
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          shortDate(days[i].day),
                          style: TextStyle(fontSize: 10, color: C.gray),
                        ),
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                getTouchedSpotIndicator: (bar, indexes) => [
                  for (final _ in indexes)
                    TouchedSpotIndicatorData(
                      FlLine(color: C.border, strokeWidth: 1.5),
                      FlDotData(
                        getDotPainter: (_, _, bar, _) => FlDotCirclePainter(
                          radius: 5,
                          color: bar.color ?? C.ink,
                          strokeWidth: 2,
                          strokeColor: C.card,
                        ),
                      ),
                    ),
                ],
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => C.tip,
                  tooltipBorderRadius: BorderRadius.circular(8),
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipItems: (spots) => [
                    for (final s in spots)
                      LineTooltipItem(
                        '${s.barIndex == 0 ? '${longDate(days[s.x.toInt()].day)}\n' : ''}'
                        '${present[s.barIndex].label}: ${s.y.toInt()}',
                        TextStyle(
                          fontFamily: kFont,
                          color: s.barIndex == 0
                              ? Colors.white
                              : const Color(0xFFB0B5C1),
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                  ],
                ),
                touchCallback: (event, response) {
                  if (event is! FlTapUpEvent) return;
                  final spots = response?.lineBarSpots;
                  if (spots == null || spots.isEmpty) return;
                  final d = days[spots.first.x.toInt()];
                  drillDown(() => dayFilter = d.day);
                },
              ),
              lineBarsData: [for (final o in present) series(o)],
            ),
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeInOutCubic,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 14,
          alignment: WrapAlignment.center,
          children: [
            for (final o in present)
              legendItem('${o.label}  ${a.count(o)}', o.color),
          ],
        ),
      ],
    );
  }

  // ==========================================================
  // RECORDS — shared controls
  // ==========================================================

  Widget noRowsBox(IconData icon, String message, {double height = 170}) {
    return Container(
      height: height,
      width: double.infinity,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: C.raised,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: C.muted, size: 34),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: C.gray),
          ),
        ],
      ),
    );
  }

  Widget pager({
    required int current,
    required int pages,
    required String summary,
    required ValueChanged<int> onPage,
  }) {
    final first = math.max(0, math.min(current - 2, pages - 5));
    final last = math.min(pages, first + 5);

    final info = Text(summary, style: TextStyle(fontSize: 12, color: C.gray));
    final controls = Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        pageButton(
          Icons.chevron_left_rounded,
          current > 0 ? () => onPage(current - 1) : null,
        ),
        for (var p = first; p < last; p++)
          pageNumber(p + 1, p == current, () => onPage(p)),
        pageButton(
          Icons.chevron_right_rounded,
          current < pages - 1 ? () => onPage(current + 1) : null,
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              info,
              const SizedBox(height: 12),
              Align(alignment: Alignment.centerRight, child: controls),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(child: info),
            const SizedBox(width: 24),
            controls,
          ],
        );
      },
    );
  }

  Widget pageNumber(int number, bool selected, VoidCallback onTap) {
    return Material(
      color: selected ? C.red : C.card,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 38,
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: selected ? null : Border.all(color: C.border),
          ),
          child: Text(
            '$number',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : C.ink,
            ),
          ),
        ),
      ),
    );
  }

  Widget pageButton(IconData icon, VoidCallback? onPressed) {
    final enabled = onPressed != null;
    return Material(
      color: C.card,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: C.border),
          ),
          child: Icon(icon, color: enabled ? C.ink : C.muted),
        ),
      ),
    );
  }

  void clearSearch() {
    setState(() {
      tableSearchController.clear();
      search = '';
      companionSearch = '';
      page = 0;
      companionPage = 0;
    });
  }

  // ==========================================================
  // RECORDS — one table, two views (ride / companion)
  // ==========================================================

  Widget recordsPanel() {
    final isRide = recordsView == 0;

    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          isRide ? 'Ride Records' : 'Companion Records',
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w600,
            color: C.ink,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          isRide
              ? 'Ride sessions, breath test results and rider verification'
              : 'Companion retry requests and how they were answered',
          style: TextStyle(fontSize: 12, color: C.gray),
        ),
      ],
    );

    final switcher = SegmentedButton<int>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(
          value: 0,
          icon: const Icon(Icons.two_wheeler_rounded, size: 16),
          label: Text('Ride (${a.total})'),
        ),
        ButtonSegment(
          value: 1,
          icon: const Icon(Icons.support_agent_rounded, size: 16),
          label: Text('Companion (${companion.total})'),
        ),
      ],
      selected: {recordsView},
      onSelectionChanged: (selection) =>
          setState(() => recordsView = selection.first),
      style: SegmentedButton.styleFrom(
        foregroundColor: C.ink2,
        backgroundColor: C.card,
        selectedForegroundColor: Colors.white,
        selectedBackgroundColor: C.red,
        side: BorderSide(color: C.border),
      ),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: card(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth < 560) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [title, const SizedBox(height: 12), switcher],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: title),
                  const SizedBox(width: 16),
                  switcher,
                ],
              );
            },
          ),
          if (search.isNotEmpty ||
              (isRide && bracFilter != null) ||
              (isRide && dayFilter != null)) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (search.isNotEmpty)
                  activeFilter('Search: "$search"', () {
                    tableSearchController.clear();
                    search = '';
                    companionSearch = '';
                  }),
                if (isRide && bracFilter != null)
                  activeFilter(
                    'Final BrAC ${bracRanges[bracFilter!].label}',
                    () => bracFilter = null,
                  ),
                if (isRide && dayFilter != null)
                  activeFilter(longDate(dayFilter!), () => dayFilter = null),
              ],
            ),
          ],
          const SizedBox(height: 18),
          isRide ? recordsSection() : companionRecordsSection(),
        ],
      ),
    );
  }

  Widget activeFilter(String label, VoidCallback onRemove) {
    return InputChip(
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 12,
        color: C.redText,
        fontWeight: FontWeight.w500,
      ),
      backgroundColor: C.softRed,
      side: BorderSide(color: C.red.withAlpha(50)),
      deleteIconColor: C.redText,
      onDeleted: () => setState(() {
        onRemove();
        page = 0;
      }),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    );
  }

  // ---------- shared table styling ----------

  TextStyle get headerStyle => TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w600,
    color: C.gray,
    letterSpacing: 0.6,
  );
  TextStyle get cellStyle => TextStyle(fontSize: 12.5, color: C.ink);
  TextStyle get missingStyle => TextStyle(fontSize: 12.5, color: C.gray);

  double spreadSpacing(double width) =>
      width <= 1000 ? 22 : math.min(60, 22 + (width - 1000) / 8);

  /// Rider cell: name first, the id underneath so the record stays traceable.
  Widget riderCell(String primary, String? secondary, String tooltip) {
    return Tooltip(
      message: tooltip,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(primary, style: cellStyle.copyWith(fontWeight: FontWeight.w600)),
          if (secondary != null)
            Text(secondary, style: TextStyle(fontSize: 11, color: C.gray)),
        ],
      ),
    );
  }

  Widget tableShell(Widget Function(double width) table) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: C.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: table(constraints.maxWidth),
          ),
        ),
      ),
    );
  }

  Color? rowColor(Set<WidgetState> states, {bool failure = false}) {
    if (states.contains(WidgetState.selected))
      return C.red.withAlpha(C.dark ? 46 : 26);
    if (states.contains(WidgetState.hovered)) return C.raised;
    return failure ? C.softRed.withAlpha(C.dark ? 120 : 110) : null;
  }

  // ==========================================================
  // RIDE RECORDS
  // ==========================================================

  Widget recordsSection() {
    if (a.total == 0) {
      return SizedBox(
        width: double.infinity,
        child: noRowsBox(Icons.inbox_outlined, noRideMessage, height: 140),
      );
    }

    final rows = filtered;
    final totalPages = rows.isEmpty ? 1 : (rows.length - 1) ~/ pageSize + 1;
    final current = page.clamp(0, totalPages - 1);
    final visible = rows.skip(current * pageSize).take(pageSize).toList();
    final first = rows.isEmpty ? 0 : current * pageSize + 1;
    final last = current * pageSize + visible.length;

    final riderItems = <(String, String)>[
      ('all', 'All riders'),
      for (final r in riderOptions)
        (r.key, '${riderNameFor(r.key)} (${r.value})'),
    ];
    final verificationItems = <(String, String)>[
      ('all', 'All verification'),
      for (final m in verificationOptions)
        (m, m == kNoVerification ? 'None' : capitalize(m)),
    ];

    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          recordsToolbar(
            hint: 'Search rider, device, status or date…',
            controls: [
              menuSelect(
                label: 'Rider',
                valueText: riderFilter == 'all'
                    ? 'All'
                    : riderNameFor(riderFilter),
                selected: riderFilter,
                defaultKey: 'all',
                options: riderItems,
                onSelected: setRider,
              ),
              menuSelect(
                label: 'Verification',
                valueText: verificationFilter == 'all'
                    ? 'All'
                    : verificationFilter == kNoVerification
                    ? 'None'
                    : capitalize(verificationFilter),
                selected: verificationFilter,
                defaultKey: 'all',
                options: verificationItems,
                onSelected: setVerification,
              ),
              outcomeChoice(null, 'All', a.total, C.ink),
              for (final o in Outcome.values.where((o) => a.count(o) > 0))
                outcomeChoice(o, o.label, a.count(o), o.color),
            ],
          ),
          if (hasFilters) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(clearFilters),
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: const Text('Clear filters'),
                  style: TextButton.styleFrom(foregroundColor: C.red),
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (visible.isEmpty)
            noRowsBox(
              Icons.search_off_rounded,
              'No ride sessions match these filters.',
            )
          else
            recordsTable(visible),
          const SizedBox(height: 14),
          pager(
            current: current,
            pages: totalPages,
            summary: rows.isEmpty
                ? 'Showing 0 of 0 records'
                : 'Showing $first–$last of ${rows.length} records'
                      '${rows.length == a.total ? '' : ' (filtered from ${a.total})'}',
            onPage: (p) => setState(() => page = p),
          ),
        ],
      ),
    );
  }

  Widget outcomeChoice(Outcome? value, String label, int count, Color dot) {
    return statusChoice(
      '$label  $count',
      outcomeFilter == value,
      () => setOutcome(value),
      dot,
    );
  }

  Widget recordsTable(List<Ride> visible) {
    DataColumn column(String label, {bool numeric = false}) {
      return DataColumn(
        numeric: numeric,
        label: Text(label, style: headerStyle),
        onSort: (index, ascending) => setState(() {
          sortColumn = index;
          sortAscending = ascending;
          page = 0;
        }),
      );
    }

    Widget reading(double? v) {
      final high = v != null && v >= kAlcoholLimit;
      return Text(
        v == null ? kNotRecorded : brac(v),
        style: v == null
            ? missingStyle
            : TextStyle(
                fontSize: 12.5,
                color: high ? C.redText : C.ink,
                fontWeight: high ? FontWeight.w600 : FontWeight.w400,
              ),
      );
    }

    return tableShell(
      (width) => DataTable(
        showCheckboxColumn: false,
        sortColumnIndex: sortColumn,
        sortAscending: sortAscending,
        headingRowColor: WidgetStatePropertyAll(C.raised),
        headingRowHeight: 46,
        dataRowMinHeight: 58,
        dataRowMaxHeight: 58,
        horizontalMargin: 18,
        columnSpacing: spreadSpacing(width),
        dividerThickness: 0.6,
        columns: [
          column('RIDER'),
          column('DEVICE'),
          column('DATE & TIME'),
          column('FINAL BrAC', numeric: true),
          column('ATTEMPT'),
          column('VERIFICATION'),
          column('OUTCOME'),
        ],
        rows: [
          for (final r in visible)
            DataRow(
              selected: selectedRideKey == r.rowKey,
              onSelectChanged: (_) => setState(
                () => selectedRideKey = selectedRideKey == r.rowKey
                    ? null
                    : r.rowKey,
              ),
              color: WidgetStateProperty.resolveWith(
                (states) => rowColor(states, failure: r.outcome.isFailure),
              ),
              cells: [
                DataCell(
                  riderCell(
                    r.riderName,
                    r.knownName != null ? 'ID ${shortId(r.rider)}' : null,
                    r.rider.isEmpty ? 'Rider not recorded' : r.rider,
                  ),
                ),
                DataCell(
                  r.device == null
                      ? Text(kNotRecorded, style: missingStyle)
                      : Tooltip(
                          message: r.device!,
                          child: Text(shortId(r.device!), style: cellStyle),
                        ),
                ),
                DataCell(Text(dateTime(r.started), style: cellStyle)),
                DataCell(reading(r.finalReading)),
                DataCell(
                  r.attempt == null
                      ? Text('—', style: missingStyle)
                      : Text(
                          r.attemptLimit == null
                              ? '${r.attempt}'
                              : '${r.attempt} of ${r.attemptLimit}',
                          style: cellStyle,
                        ),
                ),
                DataCell(
                  Text(
                    verificationLabel(r.verificationMethod),
                    style: cellStyle,
                  ),
                ),
                DataCell(
                  Tooltip(
                    message: [
                      r.result,
                      if (r.endReason != null)
                        'Ended: ${humanize(r.endReason!)}',
                    ].join('\n'),
                    child: outcomeBadge(r.outcome),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget outcomeBadge(Outcome o) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: o.color.withAlpha(C.dark ? 40 : 26),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(o.icon, size: 13, color: o.color),
          const SizedBox(width: 6),
          Text(
            o.label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: o.color,
            ),
          ),
        ],
      ),
    );
  }

  // ==========================================================
  // COMPANION RECORDS
  // ==========================================================

  Widget companionRecordsSection() {
    if (companion.total == 0) {
      return SizedBox(
        width: double.infinity,
        child: noRowsBox(Icons.inbox_outlined, noCompanionMessage, height: 140),
      );
    }

    final rows = filteredCompanionRequests;
    final pages = rows.isEmpty ? 1 : (rows.length - 1) ~/ companionPageSize + 1;
    final current = companionPage.clamp(0, pages - 1);
    final visible = rows
        .skip(current * companionPageSize)
        .take(companionPageSize)
        .toList();
    final start = rows.isEmpty ? 0 : current * companionPageSize + 1;
    final end = rows.isEmpty ? 0 : current * companionPageSize + visible.length;

    DataColumn column(String label, {bool numeric = false}) {
      return DataColumn(
        numeric: numeric,
        label: Text(label, style: headerStyle),
        onSort: (index, ascending) => setState(() {
          companionSortColumn = index;
          companionSortAscending = ascending;
          companionPage = 0;
        }),
      );
    }

    String responseText(CompanionRequest r) {
      if (r.respondedAt == null) return 'No response';
      if (r.hasInvalidResponse) return 'Invalid timestamps';
      return duration(r.responseSeconds);
    }

    String keyOf(CompanionRequest r) =>
        r.id.isEmpty ? '${r.createdAt.toIso8601String()}|${r.riderId}' : r.id;

    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          recordsToolbar(
            hint: 'Search rider, status or responder…',
            controls: [
              statusChoice(
                'All  ${companion.total}',
                companionStatusFilter == null,
                () => setCompanionStatus(null),
                C.ink,
              ),
              // Pending right beside All, then the remaining statuses.
              for (final e in [
                ...companion.statusCounts.entries.where(
                  (e) => e.key == 'pending',
                ),
                ...companion.statusCounts.entries.where(
                  (e) => e.key != 'pending',
                ),
              ])
                statusChoice(
                  '${companionStatusLabel(e.key)}  ${e.value}',
                  companionStatusFilter == e.key,
                  () => setCompanionStatus(e.key),
                  companionStatusColor(e.key),
                ),
              if (hasCompanionFilters)
                TextButton.icon(
                  onPressed: () => setState(clearCompanionFilters),
                  icon: const Icon(Icons.restart_alt_rounded, size: 18),
                  label: const Text('Clear filters'),
                  style: TextButton.styleFrom(foregroundColor: C.red),
                ),
            ],
          ),
          const SizedBox(height: 16),
          if (visible.isEmpty)
            noRowsBox(
              Icons.search_off_rounded,
              'No companion requests match these filters.',
              height: 130,
            )
          else
            tableShell(
              (width) => DataTable(
                showCheckboxColumn: false,
                sortColumnIndex: companionSortColumn,
                sortAscending: companionSortAscending,
                headingRowColor: WidgetStatePropertyAll(C.raised),
                headingRowHeight: 46,
                dataRowMinHeight: 58,
                dataRowMaxHeight: 58,
                horizontalMargin: 18,
                columnSpacing: spreadSpacing(width),
                dividerThickness: 0.6,
                columns: [
                  column('COMPANION'),
                  column('RIDER'),
                  column('REQUESTED'),
                  column('BrAC', numeric: true),
                  column('ATTEMPT', numeric: true),
                  column('STATUS'),
                  column('RESPONSE TIME'),
                ],
                rows: [
                  for (final r in visible)
                    DataRow(
                      selected: selectedCompanionKey == keyOf(r),
                      onSelectChanged: (_) => setState(
                        () => selectedCompanionKey =
                            selectedCompanionKey == keyOf(r) ? null : keyOf(r),
                      ),
                      color: WidgetStateProperty.resolveWith(
                        (s) => rowColor(s),
                      ),
                      cells: [
                        DataCell(
                          r.respondedBy == null
                              ? Text('No response', style: missingStyle)
                              : Tooltip(
                                  message: r.respondedBy!,
                                  child: Text(
                                    r.responderName!,
                                    style: cellStyle.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                        ),
                        DataCell(
                          riderCell(
                            r.riderName,
                            r.riderKnownName != null
                                ? 'ID ${shortId(r.riderId)}'
                                : null,
                            r.riderId.isEmpty
                                ? 'Rider not recorded'
                                : r.riderId,
                          ),
                        ),
                        DataCell(Text(dateTime(r.createdAt), style: cellStyle)),
                        DataCell(
                          Text(
                            r.alcohol == null ? kNotRecorded : brac(r.alcohol),
                            style: r.alcohol == null ? missingStyle : cellStyle,
                          ),
                        ),
                        DataCell(
                          Text(
                            r.attempt == null ? '—' : '${r.attempt}',
                            style: r.attempt == null ? missingStyle : cellStyle,
                          ),
                        ),
                        DataCell(companionStatusBadge(r.status)),
                        DataCell(
                          Text(
                            responseText(r),
                            style: r.responseSeconds == null
                                ? missingStyle
                                : cellStyle,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          const SizedBox(height: 14),
          pager(
            current: current,
            pages: pages,
            summary: rows.isEmpty
                ? 'Showing 0 of 0 requests'
                : 'Showing $start–$end of ${rows.length} requests'
                      '${rows.length == companion.total ? '' : ' (filtered from ${companion.total})'}',
            onPage: (p) => setState(() => companionPage = p),
          ),
        ],
      ),
    );
  }

  Widget companionStatusBadge(String status) {
    final color = companionStatusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withAlpha(C.dark ? 40 : 26),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        companionStatusLabel(status),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

// ============================================================
// SEARCH FIELD
// ============================================================

class SearchField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const SearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onClear,
  });

  @override
  State<SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<SearchField> {
  final FocusNode focus = FocusNode();

  void refresh() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    focus.addListener(refresh);
  }

  @override
  void dispose() {
    focus.removeListener(refresh);
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: kControlHeight,
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: C.raised,
        borderRadius: BorderRadius.circular(kControlRadius),
        border: Border.all(color: focus.hasFocus ? C.red : C.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(Icons.search_rounded, size: 18, color: C.gray),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: widget.controller,
              focusNode: focus,
              onChanged: widget.onChanged,
              cursorColor: C.red,
              style: TextStyle(fontSize: 13, color: C.ink),
              decoration: InputDecoration.collapsed(
                hintText: widget.hint,
                hintStyle: TextStyle(fontSize: 13, color: C.gray),
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: widget.controller,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox(width: 8)
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: widget.onClear,
                    icon: Icon(Icons.close_rounded, size: 16, color: C.gray),
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 32,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// LIVE CLOCK
// ============================================================

class LiveClock extends StatefulWidget {
  /// Passed in so the clock repaints with the right colours on a theme change.
  final bool dark;
  const LiveClock({super.key, required this.dark});

  @override
  State<LiveClock> createState() => _LiveClockState();
}

class _LiveClockState extends State<LiveClock> {
  static const _days = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  DateTime now = DateTime.now();
  late final Timer timer;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() => now = DateTime.now()),
    );
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hour = now.hour % 12 == 0 ? 12 : now.hour % 12;
    String two(int n) => n.toString().padLeft(2, '0');
    final time =
        '$hour:${two(now.minute)}:${two(now.second)} ${now.hour < 12 ? 'AM' : 'PM'}';

    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '${_days[now.weekday - 1]}, ${longDate(now)}',
            style: TextStyle(fontWeight: FontWeight.w600, color: C.ink),
          ),
          TextSpan(
            text: '   $time',
            style: TextStyle(color: C.gray),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 15),
    );
  }
}

// ============================================================
// KPI CARD — flat card, tinted icon chip and a per-card accent
// ============================================================

class KpiCard extends StatelessWidget {
  final String title;
  final String value;
  final String caption;
  final IconData icon;
  final Color accent;
  final double? progress;

  const KpiCard({
    super.key,
    required this.title,
    required this.value,
    required this.caption,
    required this.icon,
    required this.accent,
    this.progress,
  });

  @override
  Widget build(BuildContext context) {
    // Same structure in every card (header, value, progress slot, two-line
    // caption slot) so neighbouring cards match in height.
    return Container(
      decoration: BoxDecoration(
        color: C.card,
        borderRadius: BorderRadius.circular(kCardRadius),
        border: Border.all(color: C.border),
        boxShadow: [
          BoxShadow(
            color: C.shadow,
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 3, color: accent),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: accent.withAlpha(C.dark ? 46 : 28),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, size: 19, color: accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: C.gray,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w700,
                    color: C.ink,
                    letterSpacing: -0.6,
                  ),
                ),
                SizedBox(
                  height: 16,
                  child: progress == null
                      ? null
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(
                              value: progress!.clamp(0, 1).toDouble(),
                              minHeight: 5,
                              color: accent,
                              backgroundColor: accent.withAlpha(
                                C.dark ? 50 : 36,
                              ),
                            ),
                          ),
                        ),
                ),
                SizedBox(
                  height: 34,
                  child: Text(
                    caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.4,
                      color: C.gray,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ============================================================
// APP ICON
// ============================================================

/// MotoLock admin app icon (public/assets/icon/admin-app-icon.jpg).
const String kAppIconJpg =
    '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';