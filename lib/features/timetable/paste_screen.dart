import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/design/design.dart';
import '../../core/format.dart';
import '../../domain/models.dart';
import '../../domain/timetable_logic.dart';
import '../../domain/timetable_text.dart';

/// 붙여넣기 화면을 열고, 넣었으면 알려 준다.
Future<void> openPaste(BuildContext context) async {
  final done = await Navigator.of(context).push(MaterialPageRoute<bool>(builder: (_) => const PasteScreen()));
  if ((done ?? false) && context.mounted) showToast(context, '시간표에 넣었어요');
}

/// 클로드가 짠 시간표 글을 붙여넣어 넣는 화면. 붙여넣기 → 바뀌는 곳 보기 → 적용.
/// Lifecraft의 Time에도 같은 화면이 있다. 고치면 두 앱을 같이 고칠 것.
class PasteScreen extends ConsumerStatefulWidget {
  const PasteScreen({super.key});

  @override
  ConsumerState<PasteScreen> createState() => _PasteScreenState();
}

/// 아이 한 명 몫: 어느 시간표에 무엇이 바뀌는지
class _Plan {
  final PastedTable table;
  final Child child;
  final TimetableVersion? target;
  final String versionName;
  final PasteDiff diff;

  /// 없어지는 일정이 있는 글인지("지우지 않기"를 골라도 스위치는 남아야 한다)
  final bool canRemove;

  /// 기간이 정해진 방학은 저절로 쓰이고, 이미 쓰는 시간표는 고를 것이 없다.
  final bool canChooseCurrent;

  const _Plan(this.table, this.child, this.target, this.versionName, this.diff, this.canRemove, this.canChooseCurrent);
}

class _PasteScreenState extends ConsumerState<PasteScreen> {
  final _text = TextEditingController();
  bool _busy = false;

  /// 아이 id → 고른 값. 없으면 기본값을 쓴다.
  final _keep = <String>{};
  final _current = <String, bool>{};

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) return showToast(context, '복사해 둔 글이 없어요');
    FocusManager.instance.primaryFocus?.unfocus();
    _keep.clear();
    _current.clear();
    _text.text = text;
  }

  Future<void> _copyGuide(List<Child> children) async {
    final now = timetableToText([for (final c in children) (c, ref.read(currentVersionProvider(c.id)))]);
    await Clipboard.setData(ClipboardData(text: '$kPasteGuide\n\n지금 시간표\n$now'));
    if (mounted) showToast(context, '복사했어요. 클로드에게 붙여넣고 바꿀 점을 말해 주세요');
  }

  /// 글이 비었으면 빈 목록. 못 알아들으면 [PasteFormatError].
  List<_Plan> _plans(List<Child> children) {
    if (_text.text.trim().isEmpty) return const [];
    final versions = ref.watch(versionsProvider).valueOrNull ?? const <TimetableVersion>[];
    final out = <_Plan>[];
    for (final t in parseTimetableText(_text.text)) {
      final names = children.map((c) => c.name).join(', ');
      if (t.childName.isEmpty && children.length > 1) {
        throw PasteFormatError('누구 시간표인지 없어요. "아이: 이름"을 적어 주세요. 앱에 있는 아이: $names');
      }
      final child = matchChild(t.childName, children);
      if (child == null) {
        throw PasteFormatError('"${t.childName}"에 맞는 아이가 앱에 없어요. "아이:" 줄을 고쳐 주세요. 앱에 있는 아이: $names');
      }
      final using = ref.watch(currentVersionProvider(child.id));
      final name = t.versionName ?? using?.name ?? suggestVersionName(child, DateTime.now());
      final mine = versions.where((v) => v.childId == child.id).toList();
      // 이름이 같은 시간표가 둘이면 지금 쓰는 쪽
      final target = using != null && sameVersionName(using.name, name)
          ? using
          : mine.where((v) => sameVersionName(v.name, name)).firstOrNull;
      if (out.any((p) => p.child.id == child.id && sameVersionName(p.versionName, name))) {
        throw PasteFormatError('${child.name}의 "$name"이 두 번 있어요. 하나로 합쳐 주세요.');
      }
      final before = target?.entries ?? const <Entry>[];
      PasteDiff diff(bool remove) => diffPaste(before, t.entries, removeMissing: remove, newId: () => '');
      final all = diff(true);
      final dated = t.hasPeriod || (target?.hasPeriod ?? false);
      out.add(
        _Plan(
          t,
          child,
          target,
          target?.name ?? name,
          _keep.contains(child.id) ? diff(false) : all,
          all.removed.isNotEmpty || _keep.contains(child.id),
          !dated && (target == null || (target.id != using?.id && target.id != child.currentVersionId)),
        ),
      );
    }
    return out;
  }

  bool _isCurrent(_Plan p) => p.canChooseCurrent && (_current[p.child.id] ?? p.target == null);

  bool _periodChanges(_Plan p) =>
      p.target != null &&
      p.table.hasPeriod &&
      (p.target!.startDate != p.table.start || p.target!.endDate != p.table.end);

  bool _changes(_Plan p) => p.target == null || !p.diff.isSame || _isCurrent(p) || _periodChanges(p);

  Future<void> _apply(List<_Plan> plans) async {
    setState(() => _busy = true);
    final repo = ref.read(repositoryProvider);
    try {
      for (final p in plans.where(_changes)) {
        await repo.applyPaste(
          p.child,
          p.table,
          target: p.target,
          versionName: p.versionName,
          removeMissing: !_keep.contains(p.child.id),
          makeCurrent: _isCurrent(p),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showToast(context, e is PasteFormatError ? e.message : '저장하지 못했어요. 인터넷을 확인하고 다시 눌러 주세요');
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final perms = ref.watch(permissionsProvider);
    final children = [
      for (final c in ref.watch(childrenProvider).valueOrNull ?? const <Child>[])
        if (perms.canManageVersions(c)) c,
    ];
    var plans = const <_Plan>[];
    String? error;
    try {
      plans = _plans(children);
    } on PasteFormatError catch (e) {
      error = e.message;
    }
    final ready = plans.any(_changes);
    return Scaffold(
      appBar: AppBar(title: const Text('시간표 붙여넣기')),
      bottomNavigationBar: plans.isEmpty
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(AppGap.page, AppGap.sm, AppGap.page, AppGap.lg),
              child: FilledButton(
                onPressed: ready && !_busy ? () => _apply(plans) : null,
                child: Text(ready ? '이대로 넣기' : '지금 시간표와 똑같아요'),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(AppGap.page, AppGap.sm, AppGap.page, AppGap.xl),
        children: [
          if (plans.isEmpty) ...[
            Text(
              '클로드가 만들어 준 시간표 글을 복사한 다음 아래를 눌러 주세요. 무엇이 바뀌는지 먼저 보여 드려요.',
              style: TextStyle(fontSize: AppText.bodyLg, color: p.textMuted, height: 1.5),
            ),
            const SizedBox(height: AppGap.lg),
            FilledButton.icon(
              onPressed: _paste,
              icon: const Icon(Icons.content_paste_rounded, size: 20),
              label: const Text('복사한 글 붙여넣기'),
            ),
            const SizedBox(height: AppGap.lg),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppGap.md),
              child: Text(
                error,
                style: TextStyle(
                  fontSize: AppText.bodyLg,
                  fontWeight: FontWeight.w600,
                  color: p.status.urgentText,
                  height: 1.5,
                ),
              ),
            ),
          for (final plan in plans) ...[_card(plan), const SizedBox(height: AppGap.md)],
          if (_text.text.isNotEmpty) ...[
            TextField(
              controller: _text,
              minLines: 4,
              maxLines: 14,
              style: const TextStyle(fontSize: AppText.body, height: 1.5),
              decoration: const InputDecoration(labelText: '붙여넣은 글 (여기서 고쳐도 돼요)'),
            ),
            const SizedBox(height: AppGap.md),
          ],
          if (plans.isEmpty && children.isNotEmpty)
            DashCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    '클로드에게 맡기기',
                    style: TextStyle(fontSize: AppText.titleLg, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: AppGap.xs),
                  Text(
                    '지금 시간표와 적는 방법을 함께 복사해요. 클로드에게 붙여넣고 "수요일에 수영을 넣어 줘"처럼 말하면 돼요.',
                    style: TextStyle(fontSize: AppText.body, color: p.textMuted, height: 1.5),
                  ),
                  const SizedBox(height: AppGap.md),
                  OutlinedButton.icon(
                    onPressed: () => _copyGuide(children),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('클로드에게 줄 글 복사'),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(_Plan plan) {
    final p = context.palette;
    final d = plan.diff;
    final muted = TextStyle(fontSize: AppText.body, color: p.textMuted, height: 1.5);
    String line(Entry e) => '${describeEntry(e)}  ${e.timeText}';
    String extra(Entry e) => [e.place, e.memo].where((x) => x.isNotEmpty).join(' · ');
    Widget group(String title, Color color, List<Widget> rows) => Padding(
      padding: const EdgeInsets.only(top: AppGap.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(fontSize: AppText.label, fontWeight: FontWeight.w700, color: color),
          ),
          ...rows,
        ],
      ),
    );
    Widget row(String text, {String? before}) => Padding(
      padding: const EdgeInsets.only(top: AppGap.xs),
      child: Text.rich(
        TextSpan(
          children: [
            if (before != null) TextSpan(text: '$before\n', style: muted),
            TextSpan(text: before == null ? text : '→ $text'),
          ],
        ),
        style: const TextStyle(fontSize: AppText.bodyLg, height: 1.4),
      ),
    );
    List<Entry> byDay(List<Entry> l) =>
        [...l]..sort((a, b) => (a.weekday * 2000 + a.start).compareTo(b.weekday * 2000 + b.start));
    // 시각과 이름이 같으면 장소나 메모가 바뀐 것이라 그것까지 적는다.
    Widget change(Entry a, Entry b) => line(a) == line(b)
        ? row('${line(b)}  ${extra(b)}', before: '${line(a)}  ${extra(a)}'.trim())
        : row(line(b), before: line(a));
    final period = plan.table.hasPeriod
        ? '${formatDateShort(plan.table.start!)}~${formatDateShort(plan.table.end!)}에 저절로 쓰여요'
        : null;
    return DashCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${plan.child.name} · ${plan.versionName}',
            style: const TextStyle(fontSize: AppText.titleLg, fontWeight: FontWeight.w700),
          ),
          Text(
            [
              if (plan.target == null) '새 시간표를 만들어요' else if (d.isSame) '바뀌는 일정이 없어요' else d.summary,
              ?period,
            ].join(' · '),
            style: muted,
          ),
          if (d.removed.isNotEmpty)
            group('없어지는 일정', p.status.urgentText, [for (final e in byDay(d.removed)) row(line(e))]),
          if (d.changed.isNotEmpty) group('바뀌는 일정', p.status.infoText, [for (final (a, b) in d.changed) change(a, b)]),
          if (d.added.isNotEmpty)
            group('새로 넣는 일정', p.status.positiveText, [for (final e in byDay(d.added)) row(line(e))]),
          if (d.keptPeriods > 0) ...[
            const SizedBox(height: AppGap.md),
            Text('글에 학교 교시가 없어서 지금 교시는 그대로 둬요.', style: muted),
          ],
          if (plan.canRemove)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('글에 없는 일정은 지우기'),
              value: !_keep.contains(plan.child.id),
              onChanged: (on) => setState(() => on ? _keep.remove(plan.child.id) : _keep.add(plan.child.id)),
            ),
          if (plan.canChooseCurrent)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('지금부터 이 시간표 쓰기'),
              subtitle: const Text('끄면 넣어만 두고, 시간표 앱의 학기 목록에서 나중에 골라요'),
              value: _isCurrent(plan),
              onChanged: (on) => setState(() => _current[plan.child.id] = on),
            ),
        ],
      ),
    );
  }
}
