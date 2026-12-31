import 'package:family_timetable/app/bootstrap.dart';
import 'package:family_timetable/app/providers.dart';
import 'package:family_timetable/core/design/app_theme.dart';
import 'package:family_timetable/core/design/components/time_input.dart';
import 'package:family_timetable/core/design/palette.dart';
import 'package:family_timetable/data/family_store.dart';
import 'package:family_timetable/data/timetable_repository.dart';
import 'package:family_timetable/domain/models.dart';
import 'package:family_timetable/domain/timetable_logic.dart';
import 'package:family_timetable/features/timetable/timetable_screen.dart';
import 'package:family_timetable/features/timetable/widgets/time_scale_grid.dart';
import 'package:family_timetable/features/timetable/widgets/week_grid.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "오전에 일정이 있는데 안 보이고, 주말 보기를 누르니 보였다"(실사용 신고)에서 찾은 것들.
void main() {
  setUpAll(() => AppFonts.useGoogleFonts = false);

  const swim = Entry(id: 'sat', weekday: 6, start: 600, end: 660, title: '수영', kind: EntryKind.activity);
  const piano = Entry(id: 'mon', weekday: 1, start: 900, end: 960, title: '피아노', kind: EntryKind.academy);

  late LocalFamilyStore store;
  late TimetableRepository repo;
  late TimetableVersion version;

  Future<TimetableVersion> latest() async =>
      TimetableVersion.fromJson((await store.read(Collections.versions))[version.id]!);

  Future<void> open(WidgetTester tester, List<Entry> entries, {double width = 360}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    store = LocalFamilyStore.memory();
    repo = TimetableRepository(store, actorName: '엄마');
    final mom = await repo.addMember('엄마', MemberRole.parent);
    SharedPreferences.setMockInitialValues({'memberId': mom.id});
    final prefs = await SharedPreferences.getInstance();
    final c = await repo.addChild(name: '첫째', institution: Institution.elementary, colorIndex: 0, order: 0);
    version = TimetableVersion.fromJson((await store.read(Collections.versions))[c.currentVersionId!]!);
    if (entries.isNotEmpty) version = await repo.addEntries(version, entries);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bootstrapProvider.overrideWithValue(Bootstrap(prefs: prefs, localStore: store, firebaseReady: false)),
          // 2026-09-09는 수요일
          todayProvider.overrideWith((_) => DateTime(2026, 9, 9)),
        ],
        child: MaterialApp(
          theme: ThemeData(extensions: const [AppPalette.light]),
          home: const Scaffold(body: TimetableScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('평일에 주말 일정이 숨으면 숨었다고 알려 주고, 누르면 보인다', (tester) async {
    await open(tester, [swim, piano]);
    expect(find.text('수영'), findsNothing);
    expect(find.text('주말 일정 1개가 숨어 있어요'), findsOneWidget);
    expect(find.text('토 10:00 수영'), findsOneWidget);
    await tester.tap(find.text('주말 일정 1개가 숨어 있어요'));
    await tester.pumpAndSettle();
    expect(find.text('수영'), findsOneWidget);
    expect(find.textContaining('숨어 있어요'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('주말 일정이 없으면 알림도 없다', (tester) async {
    await open(tester, [piano]);
    expect(find.textContaining('숨어 있어요'), findsNothing);
  });

  testWidgets('평일에 토요일 일정을 새로 넣으면 바로 보인다', (tester) async {
    await open(tester, [piano]);
    await repo.addEntries(version, [swim]);
    await tester.pumpAndSettle();
    expect(find.text('수영'), findsOneWidget);
  });

  testWidgets('시작에 "10"만 치고 길이 칩을 눌러도 10시로 저장된다', (tester) async {
    await open(tester, []);
    await tester.tap(find.text('추가'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('일정 추가'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, '이름 (예: 피아노, 수학)'), '논술');
    await tester.tap(find.text('화').last);
    await tester.pump();
    final start = find.descendant(of: find.byType(TimeInputField).first, matching: find.byType(TextField));
    await tester.tap(start);
    await tester.pump();
    await tester.enterText(start, '10');
    await tester.pump();
    await tester.tap(find.text('50분'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '추가').last);
    await tester.pumpAndSettle();
    final e = (await latest()).entries.single;
    expect((e.start, e.end), (600, 650));
  });

  testWidgets('간단히 보기: 같은 교시에 두 일정이 있어도 둘 다 보인다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [AppPalette.light]),
        home: const Scaffold(
          body: WeekGrid(
            entries: [
              Entry(id: 'a', weekday: 1, start: 540, end: 580, title: '국어', kind: EntryKind.school, period: 1),
              Entry(id: 'b', weekday: 1, start: 540, end: 580, title: '체험', kind: EntryKind.school, period: 1),
            ],
          ),
        ),
      ),
    );
    expect(find.text('국어'), findsOneWidget);
    expect(find.text('체험'), findsOneWidget);
  });

  test('교시 입력을 저장해도 메모·데려다주는 사람과 겹친 교시가 남는다', () async {
    final store = LocalFamilyStore.memory();
    final repo = TimetableRepository(store, actorName: '엄마');
    final c = await repo.addChild(name: '첫째', institution: Institution.elementary, colorIndex: 0, order: 0);
    var v = TimetableVersion.fromJson((await store.read(Collections.versions))[c.currentVersionId!]!);
    v = await repo.addEntries(v, const [
      Entry(id: 'dup', weekday: 1, start: 540, end: 580, title: '체험', kind: EntryKind.school, period: 1),
      Entry(
        id: 'a',
        weekday: 1,
        start: 540,
        end: 580,
        title: '국어',
        kind: EntryKind.school,
        period: 1,
        place: '도서관',
        memo: '책 챙기기',
        pickupMemberId: 'm',
      ),
    ]);
    v = await repo.replaceSchoolDay(v, 1, [
      (subject: '국어', start: 540, end: 580),
      (subject: '수학', start: 590, end: 630),
    ]);
    final a = v.entries.singleWhere((e) => e.id == 'a');
    expect((a.place, a.memo, a.pickupMemberId), ('도서관', '책 챙기기', 'm'));
    expect(v.entries.map((e) => e.title).toSet(), {'국어', '체험', '수학'});
  });

  // 어떤 시간표든 보이는 요일의 일정은 빠짐없이, 축 안에, 눌러 볼 수 있는 높이로 그려져야 한다.
  testWidgets('시간 비례 보기: 무작위 시간표 300개에서 사라지는 일정이 없다', (tester) async {
    var seed = 7;
    int rnd(int n) => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) ~/ 65536 % n;
    for (var round = 0; round < 300; round++) {
      final entries = <Entry>[
        for (var i = 0; i < 4 + rnd(14); i++)
          () {
            final period = rnd(2) == 0;
            final start = 6 * 60 + rnd(150) * 5;
            return Entry(
              id: '$i',
              weekday: 1 + rnd(7),
              start: start,
              end: start + 30 + rnd(18) * 5,
              title: '일정$i',
              kind: period ? EntryKind.school : EntryKind.values[rnd(EntryKind.values.length)],
              period: period ? 1 + rnd(7) : null,
            );
          }(),
      ];
      final fold = round.isEven;
      final days = round % 3 == 0 ? const [1, 2, 3, 4, 5, 6, 7] : const [1, 2, 3, 4, 5];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(extensions: const [AppPalette.light]),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TimeScaleGrid(entries: entries, weekdays: days, foldSchool: fold, onTapEntry: (_) {}),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull, reason: 'round $round');
      final grid = tester.getRect(find.byType(TimeScaleGrid));
      for (final e in entries.where((e) => days.contains(e.weekday))) {
        if (fold && e.kind == EntryKind.school && e.period != null) continue; // '학교' 한 칸으로 합쳐진다
        final cell = find.ancestor(of: find.text(shortTitle(e.title)), matching: find.byType(InkWell));
        expect(cell, findsOneWidget, reason: 'round $round ${describeEntry(e)}');
        final r = tester.getRect(cell);
        expect(r.height, greaterThan(18), reason: 'round $round ${describeEntry(e)}');
        expect(r.top >= grid.top && r.bottom <= grid.bottom + 0.5, isTrue, reason: 'round $round ${describeEntry(e)}');
      }
    }
  });
}
