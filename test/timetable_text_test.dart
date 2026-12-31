import 'dart:io';

import 'package:family_timetable/app/bootstrap.dart';
import 'package:family_timetable/core/design/app_theme.dart';
import 'package:family_timetable/core/design/palette.dart';
import 'package:family_timetable/data/family_store.dart';
import 'package:family_timetable/data/timetable_repository.dart';
import 'package:family_timetable/domain/models.dart';
import 'package:family_timetable/domain/timetable_logic.dart';
import 'package:family_timetable/domain/timetable_text.dart';
import 'package:family_timetable/features/timetable/paste_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Entry e(String id, int d, int s, String title, {EntryKind kind = EntryKind.academy, int? period, String place = ''}) =>
    Entry(id: id, weekday: d, start: s, end: s + 60, title: title, kind: kind, period: period, place: place);

String text(String body) => '$kPasteHead\n$body\n$kPasteTail';

void main() {
  var n = 0;
  String id() => 'n${n++}';
  PasteFormatError refused(String raw) {
    try {
      parseTimetableText(raw);
    } on PasteFormatError catch (e) {
      return e;
    }
    fail('받아들이면 안 되는 글: $raw');
  }

  test('스킬 파일과 안내의 보기를 그대로 읽는다', () {
    final skill = File('skill/family-timetable-paste/SKILL.md').readAsStringSync();
    final t = parseTimetableText(skill.split('```')[1]).single;
    expect(t.childName, '첫째');
    expect(t.versionName, '3학년 1학기');
    expect(t.entries, hasLength(5 + 3 + 1 + 1));
    final piano = t.entries.firstWhere((e) => e.title == '피아노');
    expect((piano.start, piano.end, piano.place, piano.memo), (900, 960, '음악 학원', '악보 챙기기'));
    expect(t.entries.first.period, 1);
    // 안내에 적은 종류가 앱의 종류와 같다
    for (final k in EntryKind.values) {
      expect(skill, contains('`${k.label}`'));
      expect(kPasteGuide, contains(k.label));
    }
    // 안내와 지금 시간표를 통째로 붙여넣어도 맨 마지막 것을 읽는다
    final all = parseTimetableText('$kPasteGuide\n\n${text('아이: 둘째\n월 | 9:00-10:00 | 돌봄 | 어린이집')}');
    expect(all.single.childName, '둘째');
  });

  test('클로드가 조금 다르게 적어도 알아듣는다', () {
    final t = parseTimetableText('''
여기 있어요!
```
[가족시간표]
아이： 첫째
| 요일 | 시간 | 종류 | 이름 |
|---|---|---|---|
| 월·수 | 15:00 ~ 16:00 | 학원 | 피아노 |
- 평일 ｜ 9:00–9:40 ｜ 학교 1교시 ｜ 국어
토요일 | 10:00-11:00 | 활동 | 수영 | - | 수영모
[끝]
```
복사하세요.''').single;
    expect(t.entries, hasLength(2 + 5 + 1));
    expect(t.entries.last.place, '');
    expect(t.entries.last.memo, '수영모');
  });

  test('아이가 여럿이면 나눠 읽고, 방학 기간도 읽는다', () {
    final l = parseTimetableText(
      text(
        '아이: 첫째\n시간표: 3학년 여름방학\n기간: 2027-07-21~2027-08-18\n월 | 10:00-11:00 | 활동 | 수영\n아이: 둘째\n평일 | 9:00-16:00 | 돌봄 | 어린이집',
      ),
    );
    expect(l, hasLength(2));
    expect(l.first.start, DateTime(2027, 7, 21));
    expect(l.last.versionName, isNull);
    expect(l.last.hasPeriod, isFalse);
    expect(l.last.entries, hasLength(5));
  });

  test('잘못된 글은 어디가 왜 틀렸는지 알린다', () {
    const ok = '아이: 첫째\n월 | 15:00-16:00 | 학원 | 피아노';
    expect(refused('안녕').message, contains(kPasteHead));
    expect(refused('$kPasteHead\n$ok').message, contains('끊겼어요'));
    expect(refused(text('아이: 첫째')).message, contains('하나도 없어요'));
    for (final (bad, why) in [
      ('월 | 3시 | 학원 | 피아노', '시간은'),
      ('월 | 15:00-14:00 | 학원 | 피아노', '끝나는 시각'),
      ('월 | 15:70-16:00 | 학원 | 피아노', '없는 시각'),
      ('언제 | 15:00-16:00 | 학원 | 피아노', '요일'),
      ('월 | 15:00-16:00 | 놀이 | 피아노', '종류는'),
      ('월 | 15:00-16:00 | 학원', '모두 있어야'),
      ('피아노는 월요일', '무슨 뜻인지'),
      ('기간: 2027-02-30~2027-03-02', '기간은'),
      ('월 | 9:00-9:40 | 1교시 | 국어\n월 | 9:50-10:30 | 1교시 | 수학', '두 번'),
    ]) {
      expect(refused(text('$ok\n$bad')).message, contains(why), reason: bad);
    }
    expect(
      refused(text('아이: 첫째\n시간표: 3학년 1학기\n기간: 2027-03-02~2027-07-20\n월 | 9:00-9:40 | 1교시 | 국어')).message,
      contains('방학'),
    );
  });

  test('내보낸 글을 다시 붙여넣으면 바뀌는 게 없다', () {
    final entries = [
      e('a', 1, 540, '국어', kind: EntryKind.school, period: 1),
      e('b', 1, 900, '피아노', place: '음악 | 학원'),
      e('c', 3, 900, '피아노', place: '음악 | 학원'),
      e('d', 6, 600, '수영', kind: EntryKind.activity).copyWith(memo: '수영모\n수건'),
    ];
    final v = TimetableVersion(
      id: 'v',
      childId: 'k',
      name: '3학년 여름방학',
      startDate: DateTime(2027, 7, 21),
      endDate: DateTime(2027, 8, 18),
      entries: entries,
      createdAt: DateTime(2027),
      updatedAt: DateTime(2027),
    );
    final kid = Child(
      id: 'k',
      name: '첫째',
      colorIndex: 0,
      institution: Institution.elementary,
      order: 0,
      updatedAt: DateTime(2027),
    );
    final out = timetableToText([(kid, v)]);
    expect(out, contains('월수 | 15:00-16:00 | 학원 | 피아노 | 음악 / 학원'));
    final back = parseTimetableText(out).single;
    expect(back.start, v.startDate);
    expect(back.entries, hasLength(4));
    final plain = [
      for (final x in entries) x.copyWith(place: x.place.replaceAll('|', '/'), memo: x.memo.replaceAll('\n', ' ')),
    ];
    expect(diffPaste(plain, back.entries, newId: id).isSame, isTrue);
  });

  test('같은 일정은 id·데려다주는 사람·메모를 지킨다', () {
    final old = [
      e('piano', 1, 900, '피아노').copyWith(pickupMemberId: 'dad', memo: '악보'),
      e('swim', 2, 900, '수영'),
      e('art', 4, 900, '미술'),
    ];
    final d = diffPaste(old, [e('', 1, 930, '피아노'), e('', 5, 900, '수영'), e('', 3, 900, '영어')], newId: id);
    expect(d.changed.map((c) => c.$2.id), ['piano', 'swim']);
    final piano = d.result.firstWhere((x) => x.id == 'piano');
    expect((piano.start, piano.pickupMemberId, piano.memo), (930, 'dad', '악보'));
    expect(d.added.single.title, '영어');
    expect(d.removed.single.id, 'art');
    expect(d.result, hasLength(3));

    // 지우지 않기: 다른 요일의 수영은 옮긴 게 아니라 하나 더
    final keep = diffPaste(old, [e('', 5, 900, '수영')], removeMissing: false, newId: id);
    expect(keep.removed, isEmpty);
    expect(keep.result, hasLength(4));
    expect(keep.result.map((x) => x.id).toSet(), hasLength(4));
  });

  test('학원만 적은 글은 학교 교시를 지우지 않는다', () {
    final old = [e('k1', 1, 540, '국어', kind: EntryKind.school, period: 1), e('p', 1, 900, '피아노')];
    final d = diffPaste(old, [e('', 2, 900, '수영')], newId: id);
    expect(d.keptPeriods, 1);
    expect(d.result.map((x) => x.id), contains('k1'));
    expect(d.removed.single.id, 'p');
  });

  test('아이 이름은 성이 붙어도 찾고, 헷갈리면 고르지 않는다', () {
    Child c(String name) => Child(
      id: name,
      name: name,
      colorIndex: 0,
      institution: Institution.elementary,
      order: 0,
      updatedAt: DateTime(2027),
    );
    expect(matchChild('김하늘', [c('하늘'), c('바다')])?.name, '하늘');
    expect(matchChild('하늘', [c('김하늘'), c('이하늘')]), isNull);
    expect(matchChild('구름', [c('하늘')]), isNull);
    expect(matchChild('', [c('하늘')])?.name, '하늘');
  });

  group('저장', () {
    late LocalFamilyStore store;
    late TimetableRepository repo;
    late Child kid;

    setUp(() async {
      store = LocalFamilyStore.memory();
      repo = TimetableRepository(store, actorName: '엄마');
      kid = await repo.addChild(
        name: '첫째',
        institution: Institution.elementary,
        grade: 2,
        colorIndex: 0,
        order: 0,
        firstVersionName: '2학년 2학기',
      );
    });

    Future<List<TimetableVersion>> versions() async =>
        (await store.read(Collections.versions)).values.map(TimetableVersion.fromJson).toList();
    Future<List<Revision>> revisions() async =>
        (await store.read(Collections.revisions)).values.map(Revision.fromJson).toList()
          ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

    test('미리보기를 연 사이 다른 가족이 넣은 일정도 기록에 남고, 되돌릴 수 있다', () async {
      final seen = (await versions()).single;
      await repo.upsertEntry(seen, e('late', 4, 900, '미술'));
      final before = (await revisions()).first;
      final t = parseTimetableText(text('아이: 첫째\n월 | 15:00-16:00 | 학원 | 피아노')).single;
      final v = await repo.applyPaste(kid, t, target: seen, versionName: seen.name);
      expect(v.entries.single.title, '피아노');
      expect(v.entries.single.id, isNotEmpty);
      final r = (await revisions()).first;
      expect((r.summary, r.by), ('붙여넣기: 추가 1 · 삭제 1', '엄마'));
      expect((await repo.restoreRevision(v, before)).entries.single.id, 'late');
    });

    test('방학은 기간이 되면 저절로 쓰이고 학기는 그대로 남는다', () async {
      final t = parseTimetableText(
        text('아이: 첫째\n시간표: 2학년 겨울방학\n기간: 2027-01-04~2027-02-28\n월 | 10:00-11:00 | 활동 | 수영'),
      ).single;
      await repo.applyPaste(kid, t, versionName: t.versionName!);
      final now = Child.fromJson((await store.read(Collections.children))[kid.id]!);
      expect(now.currentVersionId, kid.currentVersionId);
      final all = await versions();
      expect(effectiveVersion(now, all, DateTime(2027, 1, 10))!.name, '2학년 겨울방학');
      expect(effectiveVersion(now, all, DateTime(2027, 3, 3))!.name, '2학년 2학기');
    });

    testWidgets('붙여넣으면 바뀌는 곳을 보여 주고, 누르면 들어간다', (tester) async {
      AppFonts.useGoogleFonts = false;
      tester.view.physicalSize = const Size(360, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final mom = await repo.addMember('엄마', MemberRole.parent);
      final v0 = (await versions()).single;
      await repo.addEntries(v0, [
        e('', 1, 540, '국어', kind: EntryKind.school, period: 1),
        e('', 1, 900, '피아노'),
        e('', 4, 900, '미술'),
      ]);
      SharedPreferences.setMockInitialValues({'memberId': mom.id});
      final prefs = await SharedPreferences.getInstance();
      var clip = '그냥 글';
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.getData') return {'text': clip};
        if (c.method == 'Clipboard.setData') clip = (c.arguments as Map)['text'] as String;
        return null;
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bootstrapProvider.overrideWithValue(Bootstrap(prefs: prefs, localStore: store, firebaseReady: false)),
          ],
          child: MaterialApp(
            theme: ThemeData(extensions: const [AppPalette.light]),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PasteScreen())),
                  child: const Text('열기'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('복사한 글 붙여넣기'));
      await tester.pumpAndSettle();
      expect(find.textContaining('시작하는 글이 아니에요'), findsOneWidget);
      expect(find.text('이대로 넣기'), findsNothing);

      // 클로드에게 줄 글에는 안내와 지금 시간표가 함께 들어간다
      await tester.tap(find.text('클로드에게 줄 글 복사'));
      await tester.pumpAndSettle();
      expect(clip, contains('목 | 15:00-16:00 | 학원 | 미술'));
      await tester.tap(find.text('복사한 글 붙여넣기'));
      await tester.pumpAndSettle();
      expect(find.text('지금 시간표와 똑같아요'), findsOneWidget);

      await tester.enterText(
        find.byType(TextField),
        text('아이: 첫째\n월 | 15:30-16:30 | 학원 | 피아노\n수 | 15:00-16:00 | 활동 | 수영'),
      );
      await tester.pumpAndSettle();
      expect(find.text('추가 1 · 변경 1 · 삭제 1'), findsOneWidget);
      expect(find.textContaining('교시는 그대로'), findsOneWidget);
      await tester.tap(find.text('글에 없는 일정은 지우기'));
      await tester.pumpAndSettle();
      expect(find.text('추가 1 · 변경 1'), findsOneWidget);
      await tester.tap(find.text('글에 없는 일정은 지우기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('이대로 넣기'));
      await tester.pumpAndSettle();
      expect(find.byType(PasteScreen), findsNothing);
      final saved = (await versions()).single.entries;
      expect(saved.map((x) => x.title).toSet(), {'국어', '피아노', '수영'});
      expect(tester.takeException(), isNull);
    });
  });
}
