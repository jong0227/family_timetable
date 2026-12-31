import 'models.dart';

/// 클로드가 짠 시간표를 글로 주고받는 형식. 사람도 읽을 수 있고 앱도 그대로 알아듣는다.
///
/// **가족 시간표 앱과 Lifecraft가 이 파일을 똑같이 쓴다.** 형식을 바꾸면 두 앱과
/// `skill/family-timetable-paste/SKILL.md`를 같이 바꿀 것.
const kPasteHead = '[가족시간표]';
const kPasteTail = '[끝]';

/// 스킬이 없는 클로드에게도 통하게, 지금 시간표와 함께 복사해 주는 안내.
const kPasteGuide = '''
시간표를 다 짜면 아래 형식 그대로, 코드 블록 하나로 적어 줘. 그대로 복사해서 가족 시간표 앱에 붙여넣을 거야.

[가족시간표]
아이: 앱에 있는 아이 이름
시간표: 3학년 1학기
월수금 | 15:00-16:00 | 학원 | 피아노 | 음악 학원 | 악보 챙기기
월 | 09:00-09:40 | 1교시 | 국어
[끝]

규칙
- 한 줄에 일정 하나: 요일 | 시작-끝 | 종류 | 이름 | 장소 | 메모. 장소와 메모는 없으면 뺀다.
- 요일은 월화수목금토일. 시간과 내용이 모두 같으면 "월수금"처럼 붙여 쓴다.
- 시간은 24시간제(오후 3시는 15:00).
- 종류는 학교 교시면 "1교시"처럼 쓰고, 나머지는 방과후, 학원, 활동, 돌봄, 학교, 기타 중 하나.
- 바뀐 것만 적지 말고 그 아이의 일주일 일정을 모두 적는다. 안 적은 일정은 없어진다.
- "시간표:"에 새 이름을 쓰면 새 시간표가 만들어진다. 지금 시간표를 고치는 거면 이름을 그대로 둔다.
- 방학 시간표는 그 아래에 "기간: 2027-07-21~2027-08-18"을 적는다.
- 아이가 여럿이면 "아이:"부터 이어서 적고, [끝]은 맨 마지막에 한 번만 쓴다.
- 모르는 시간은 지어내지 말고 먼저 물어본다.''';

/// 글을 못 알아들은 까닭. 어디를 고치면 되는지 사람 말로 적는다.
class PasteFormatError implements Exception {
  final String message;
  const PasteFormatError(this.message);
  @override
  String toString() => message;
}

/// 글에서 읽은 아이 한 명의 시간표. 일정의 id는 아직 비어 있다.
class PastedTable {
  final String childName;

  /// 안 적었으면 null(지금 쓰는 시간표에 넣는다)
  final String? versionName;
  final DateTime? start;
  final DateTime? end;
  final List<Entry> entries;

  const PastedTable({required this.childName, this.versionName, this.start, this.end, required this.entries});

  bool get hasPeriod => start != null && end != null;
}

String _squash(String s) => s.replaceAll(RegExp(r'\s+'), '');

/// 이름이 같은 시간표인지(띄어쓰기는 보지 않는다)
bool sameVersionName(String a, String b) => _squash(a) == _squash(b);

/// 글의 이름에 맞는 아이. 성을 붙이거나 뺀 것까지는 알아본다. 둘 이상 맞으면 고르지 않는다.
Child? matchChild(String name, List<Child> children) {
  final n = _squash(name);
  if (n.isEmpty) return children.length == 1 ? children.single : null;
  final exact = children.where((c) => _squash(c.name) == n).toList();
  if (exact.isNotEmpty) return exact.length == 1 ? exact.single : null;
  final close = children.where((c) {
    final m = _squash(c.name);
    return m.length > 1 && n.length > 1 && (m.endsWith(n) || n.endsWith(m));
  }).toList();
  return close.length == 1 ? close.single : null;
}

List<PastedTable> parseTimetableText(String raw) {
  final lines = raw.replaceAll('\r', '').split('\n');
  // 대화를 통째로 복사했으면 맨 마지막에 짠 것을 읽는다.
  final head = lines.lastIndexWhere((l) => _squash(l).contains(kPasteHead));
  if (head < 0) {
    throw const PasteFormatError('$kPasteHead로 시작하는 글이 아니에요. 클로드가 만든 글을 처음부터 끝까지 복사해 주세요.');
  }
  final tail = lines.indexWhere((l) => _squash(l).contains(kPasteTail), head + 1);
  if (tail < 0) {
    throw const PasteFormatError('글이 중간에 끊겼어요. $kPasteTail까지 모두 복사해 주세요.');
  }

  final out = <PastedTable>[];
  String? child, version;
  DateTime? start, end;
  var entries = <Entry>[];
  void flush() {
    if (child == null && entries.isEmpty) return;
    final who = child ?? '';
    if (entries.isEmpty) throw PasteFormatError('${who.isEmpty ? '' : '$who의 '}일정이 하나도 없어요.');
    if (start != null && !(version ?? '').contains('방학')) {
      throw const PasteFormatError('"기간:"은 이름에 방학이 들어간 시간표에만 적을 수 있어요.');
    }
    out.add(PastedTable(childName: who, versionName: version, start: start, end: end, entries: entries));
    version = start = end = null;
    entries = [];
  }

  for (var i = head + 1; i < tail; i++) {
    // 목록 기호나 표 모양으로 적어 줘도 알아듣는다.
    final line = lines[i].replaceAll('｜', '|').replaceFirst(RegExp(r'^\s*(?:[-*•]\s+)?\|?\s*'), '').trim();
    if (line.isEmpty || line.startsWith('```') || line.startsWith('#')) continue;
    if (RegExp(r'^[-|:\s]+$').hasMatch(line) || RegExp(r'^요일\s*\|').hasMatch(line)) continue;
    Never bad(String why) => throw PasteFormatError('"$line"\n$why');

    if (!line.contains('|')) {
      final m = RegExp(r'^(아이|시간표|기간)\s*[:：]\s*(.*)$').firstMatch(line);
      if (m == null) bad('무슨 뜻인지 모르겠어요. "요일 | 시작-끝 | 종류 | 이름"으로 적어 주세요.');
      final value = m[2]!.trim();
      if (value.isEmpty) continue;
      switch (m[1]) {
        case '아이':
          flush();
          child = value;
        case '시간표':
          version = value;
        default:
          final d = RegExp(r'\d{4}-\d{1,2}-\d{1,2}').allMatches(value).map((x) => _date(x[0]!)).toList();
          if (d.length != 2 || d.contains(null)) bad('기간은 "2027-07-21~2027-08-18"처럼 적어 주세요.');
          if (d[1]!.isBefore(d[0]!)) bad('끝나는 날이 시작하는 날보다 빨라요.');
          (start, end) = (d[0], d[1]);
      }
      continue;
    }

    final f = line.split('|').map((x) => x.trim()).toList();
    if (f.length < 4 || f[3].isEmpty) bad('"요일 | 시작-끝 | 종류 | 이름"이 모두 있어야 해요.');
    final days = _days(f[0]);
    if (days == null) bad('요일을 알아볼 수 없어요. "월" 또는 "월수금"처럼 적어 주세요.');
    final t = RegExp(r'^(\d{1,2}):(\d{2})\s*[-~–—]\s*(\d{1,2}):(\d{2})$').firstMatch(f[1]);
    if (t == null) bad('시간은 "15:00-16:00"처럼 적어 주세요.');
    final [h1, m1, h2, m2] = [for (var k = 1; k <= 4; k++) int.parse(t[k]!)];
    final from = h1 * 60 + m1, to = h2 * 60 + m2;
    if (m1 > 59 || m2 > 59 || to > 24 * 60) bad('없는 시각이에요.');
    if (to <= from) bad('끝나는 시각이 시작보다 늦어야 해요. 오후 3시는 15:00이에요.');
    final kindText = _squash(f[2]);
    final p = RegExp(r'^(?:학교)?(\d{1,2})교시$').firstMatch(kindText);
    final period = p == null ? null : int.parse(p[1]!);
    final kind = p != null ? EntryKind.school : EntryKind.values.where((k) => k.label == kindText).firstOrNull;
    if (kind == null) bad('종류는 1교시, ${EntryKind.values.map((k) => k.label).join(', ')} 중에서 적어 주세요.');
    if (period != null && (period < 1 || period > 12)) bad('교시를 확인해 주세요.');
    String opt(int k) => f.length > k && f[k] != '-' ? f[k] : '';
    for (final d in days) {
      if (period != null && entries.any((e) => e.weekday == d && e.period == period)) {
        bad('${weekdayLabel(d)}요일 $period교시가 두 번 있어요.');
      }
      if (entries.any((e) => e.weekday == d && e.start == from && e.end == to && e.title == f[3])) continue;
      entries.add(
        Entry(
          id: '',
          weekday: d,
          start: from,
          end: to,
          title: f[3],
          kind: kind,
          period: period,
          place: opt(4),
          memo: opt(5),
        ),
      );
    }
  }
  flush();
  if (out.isEmpty) throw const PasteFormatError('글 안에 일정이 없어요.');
  return out;
}

/// "2027-02-30"처럼 없는 날은 null
DateTime? _date(String s) {
  final [y, m, d] = s.split('-').map(int.parse).toList();
  final t = DateTime(y, m, d);
  return t.month == m && t.day == d ? t : null;
}

List<int>? _days(String raw) {
  final s = raw.replaceAll('요일', '').replaceAll(RegExp(r'[\s,·/]'), '');
  if (s == '매일') return const [1, 2, 3, 4, 5, 6, 7];
  if (s == '평일') return const [1, 2, 3, 4, 5];
  if (s == '주말') return const [6, 7];
  final r = RegExp('^([월화수목금토일])[~-]([월화수목금토일])\$').firstMatch(s);
  if (r != null) {
    final a = kWeekdayLabels.indexOf(r[1]!) + 1, b = kWeekdayLabels.indexOf(r[2]!) + 1;
    return a <= b ? [for (var d = a; d <= b; d++) d] : null;
  }
  final out = {for (final c in s.split('')) kWeekdayLabels.indexOf(c) + 1};
  return out.isEmpty || out.contains(0) ? null : (out.toList()..sort());
}

/// 지금 시간표를 같은 형식의 글로. 요일만 다른 일정은 한 줄로 묶는다.
String timetableToText(Iterable<(Child, TimetableVersion?)> tables) {
  // 칸을 나누는 기호와 줄바꿈이 내용에 있으면 형식이 깨진다.
  String clean(String s) => s.replaceAll('|', '/').replaceAll(RegExp(r'\s+'), ' ').trim();
  String hm(int m) => '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
  String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  final b = StringBuffer('$kPasteHead\n');
  for (final (child, v) in tables) {
    b.writeln('아이: ${clean(child.name)}');
    if (v == null) continue;
    b.writeln('시간표: ${clean(v.name)}');
    if (v.hasPeriod) b.writeln('기간: ${day(v.startDate!)}~${day(v.endDate!)}');
    final rows = <String, Set<int>>{};
    for (final e in [...v.entries]..sort((a, b) => a.start.compareTo(b.start))) {
      final cells = [
        '${hm(e.start)}-${hm(e.end)}',
        e.period == null ? e.kind.label : '${e.period}교시',
        clean(e.title),
        if (e.place.isNotEmpty || e.memo.isNotEmpty) e.place.isEmpty ? '-' : clean(e.place),
        if (e.memo.isNotEmpty) clean(e.memo),
      ];
      (rows[cells.join(' | ')] ??= {}).add(e.weekday);
    }
    final sorted = rows.entries.map((r) => (r.value.toList()..sort(), r.key)).toList()
      ..sort((a, b) => a.$1.first.compareTo(b.$1.first));
    for (final (days, text) in sorted) {
      b.writeln('${days.map(weekdayLabel).join()} | $text');
    }
  }
  b.write(kPasteTail);
  return b.toString();
}

/// 붙여넣으면 무엇이 바뀌는지. 화면은 이걸 보여 주고, 저장은 [result]를 그대로 쓴다.
class PasteDiff {
  final List<Entry> result;
  final List<Entry> added;
  final List<(Entry before, Entry after)> changed;
  final List<Entry> removed;

  /// 글에 학교 교시가 하나도 없어서 그대로 둔 교시 수
  final int keptPeriods;

  const PasteDiff({
    required this.result,
    required this.added,
    required this.changed,
    required this.removed,
    required this.keptPeriods,
  });

  bool get isSame => added.isEmpty && changed.isEmpty && removed.isEmpty;

  String get summary => [
    if (added.isNotEmpty) '추가 ${added.length}',
    if (changed.isNotEmpty) '변경 ${changed.length}',
    if (removed.isNotEmpty) '삭제 ${removed.length}',
  ].join(' · ');
}

/// 지금 일정([before])에 글의 일정([pasted])을 맞춰 본다.
///
/// - 같은 일정은 **id를 그대로 쓴다**. 댓글과 데려다주는 사람이 일정에 붙어 있어서다.
/// - 글에 교시가 하나도 없으면 학교 교시는 건드리지 않는다. 학원만 짜 달라고 한 글일 때가 많다.
/// - 글에 장소·메모가 비어 있으면 있던 것을 남긴다.
/// - [removeMissing]이 거짓이면 글에 없는 일정도 남긴다.
PasteDiff diffPaste(
  List<Entry> before,
  List<Entry> pasted, {
  bool removeMissing = true,
  required String Function() newId,
}) {
  bool isPeriod(Entry e) => e.kind == EntryKind.school && e.period != null;
  final keepPeriods = !pasted.any(isPeriod);
  final kept = keepPeriods ? before.where(isPeriod).toList() : <Entry>[];
  final left = [
    for (final e in before)
      if (!kept.contains(e)) e,
  ];
  final match = <int, Entry>{};
  void pair(bool Function(Entry old, Entry now) same) {
    for (var i = 0; i < pasted.length; i++) {
      if (match.containsKey(i)) continue;
      final now = pasted[i];
      final found = left.where((o) => same(o, now)).toList()
        ..sort((a, b) => (a.start - now.start).abs().compareTo((b.start - now.start).abs()));
      if (found.isEmpty) continue;
      match[i] = found.first;
      left.remove(found.first);
    }
  }

  bool sameThing(Entry a, Entry b) => a.kind == b.kind && _squash(a.title) == _squash(b.title);
  pair((o, n) => isPeriod(o) && isPeriod(n) && o.weekday == n.weekday && o.period == n.period);
  pair((o, n) => !isPeriod(n) && !isPeriod(o) && sameThing(o, n) && o.weekday == n.weekday && o.start == n.start);
  pair((o, n) => !isPeriod(n) && !isPeriod(o) && sameThing(o, n) && o.weekday == n.weekday);
  // 지우지 않고 더하기만 할 때 요일이 다른 것은 옮긴 게 아니라 하나 더 생긴 것이다.
  if (removeMissing) pair((o, n) => !isPeriod(n) && !isPeriod(o) && sameThing(o, n));

  final added = <Entry>[], changed = <(Entry, Entry)>[], result = <Entry>[...kept];
  for (var i = 0; i < pasted.length; i++) {
    final now = pasted[i], old = match[i];
    if (old == null) {
      final e = now.copyWith(id: newId());
      added.add(e);
      result.add(e);
      continue;
    }
    final e = now.copyWith(
      id: old.id,
      place: now.place.isEmpty ? old.place : now.place,
      memo: now.memo.isEmpty ? old.memo : now.memo,
      pickupMemberId: old.pickupMemberId,
    );
    final moved =
        [e.weekday, e.start, e.end, e.title, e.period, e.place, e.memo].join('|') !=
        [old.weekday, old.start, old.end, old.title, old.period, old.place, old.memo].join('|');
    if (moved) changed.add((old, e));
    result.add(moved ? e : old);
  }
  if (!removeMissing) result.addAll(left);
  return PasteDiff(
    result: result,
    added: added,
    changed: changed,
    removed: removeMissing ? left : const [],
    keptPeriods: kept.length,
  );
}
