import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lovegirl_flutter/features/study/study_editor.dart';
import 'package:lovegirl_flutter/features/study/study_review.dart';
import 'package:lovegirl_flutter/features/study/study_screen.dart';
import 'package:lovegirl_flutter/features/study/study_workspace.dart';
import 'package:provider/provider.dart';

const _longOption = '第一次国内革命战争时期关于新民主主义革命的基本思想、'
    '早期探索的现实背景、实践基础及其历史意义，需要结合教材原文完整阅读。';
const _question = StudyQuestion(
    kind: StudyQuestionKind.choice,
    prompt: '下列哪项与讲义的表述一致？',
    answer: _longOption,
    source: '阅读样本',
    options: [_longOption, '另一个选项']);

Widget _phone(Widget page) => MaterialApp(
    builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(1.7)),
        child: child!),
    home: page);

class _Workspace extends StudyWorkspace {
  _Workspace(List<StudyCard> lessons) : super(null) {
    cards = lessons;
  }

  @override
  bool get ready => true;

  bool failNextSave = false;
  final saves = <StudyCard>[];

  @override
  Future<void> saveCard(StudyCard card) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('No network');
    }
    saves.add(card);
    cards = [for (final old in cards) old.id == card.id ? card : old];
    notifyListeners();
  }
}

void main() {
  testWidgets('PDF verification makes a long choice wrap inside its field',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_phone(Builder(builder: (context) {
      return Scaffold(
          body: TextButton(
              onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const StudyQuestionEditor(
                      notes: '阅读样本', question: _question, allowJournal: false)),
              child: const Text('打开核对')));
    })));
    await tester.tap(find.text('打开核对'));
    await tester.pumpAndSettle();

    final editable = find.byWidgetPredicate((widget) =>
        widget is EditableText && widget.controller.text == _longOption);
    final field = tester.state<EditableTextState>(editable);
    final render = field.renderEditable;
    final text = field.widget.controller.text;
    final first = render.getLocalRectForCaret(const TextPosition(offset: 0));
    final last = render.getLocalRectForCaret(TextPosition(offset: text.length));
    expect(last.top, greaterThan(first.top));
    expect(last.bottom, lessThanOrEqualTo(render.size.height + 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'a long choice fits and can be selected at large text on narrow screens',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 620));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final workspace = StudyWorkspace(null);
    addTearDown(workspace.dispose);
    final card = StudyCard(
        id: 'chapter-test',
        subject: StudySubject.politics,
        title: '毛概第一章',
        reference: '',
        notes: '阅读样本',
        questions: const [_question]);
    await tester
        .pumpWidget(_phone(StudyReview(workspace: workspace, cards: [card])));

    final choice = find.text(_longOption);
    final render = tester.renderObject<RenderParagraph>(choice);
    final last = render
        .getBoxesForSelection(TextSelection(
            baseOffset: _longOption.length - 1,
            extentOffset: _longOption.length))
        .single;
    final first = render
        .getBoxesForSelection(
            const TextSelection(baseOffset: 0, extentOffset: 1))
        .single;
    expect(last.top, greaterThan(first.top));
    expect(last.right, lessThanOrEqualTo(render.size.width + 1));
    expect(last.bottom, lessThanOrEqualTo(render.size.height + 1));
    await tester.tap(choice);
    await tester.scrollUntilVisible(find.text('提交答案').hitTestable(), 180);
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交答案'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('回答正确').hitTestable(), 180);
    expect(find.text('回答正确'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dark review actions have contrast from the first enabled frame',
      (tester) async {
    final workspace = _Workspace(const [
      StudyCard(
        id: 'dark-review',
        subject: StudySubject.politics,
        title: '第一章',
        reference: '',
        notes: '阅读样本',
        questions: [_question],
      ),
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: StudyReview(workspace: workspace, cards: workspace.cards),
    ));
    await tester.tap(find.text('另一个选项'));
    await tester.pump();

    void expectLegibleAction(String label) {
      final text = find.text(label);
      final button = find.widgetWithText(FilledButton, label);
      final surface =
          find.descendant(of: button, matching: find.byType(Material));
      final ink = DefaultTextStyle.of(tester.element(text)).style.color!;
      final background = tester.widget<Material>(surface.first).color!;
      final paintedInk = Color.alphaBlend(ink, background);
      expect(
        (background.computeLuminance() + .05) /
            (paintedInk.computeLuminance() + .05),
        greaterThan(4.5),
      );
    }

    expectLegibleAction('提交答案');
    await tester.tap(find.text('提交答案'));
    await tester.pump();
    expectLegibleAction('完成考点');
  });

  testWidgets('a lesson opens its notes before its own practice',
      (tester) async {
    final workspace = _Workspace([
      const StudyCard(
          id: 'chapter-one',
          subject: StudySubject.politics,
          title: '第一章',
          reference: '讲义第 1 页',
          notes: '先阅读这一节的考点。',
          questions: [_question]),
      const StudyCard(
          id: 'lecture-only',
          subject: StudySubject.politics,
          title: '第二章',
          reference: '讲义第 2 页',
          notes: '这一节暂时只有原文。',
          questions: []),
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
        home: ChangeNotifierProvider<StudyWorkspace>.value(
            value: workspace, child: const StudyScreen())));

    await tester.tap(find.text('开始阅读'));
    await tester.pumpAndSettle();
    expect(find.text('先阅读这一节的考点。'), findsOneWidget);
    expect(find.text('讲义第 1 页'), findsOneWidget);
    await tester.tap(find.text('本节练习 · 1 题'));
    await tester.pumpAndSettle();
    expect(find.text(_question.prompt), findsOneWidget);
    expect(tester.widget<Text>(find.text(_question.prompt)).style?.fontFamily,
        'StudyBookSerif');
    await tester.tap(find.text(_longOption));
    await tester.scrollUntilVisible(find.text('提交答案').hitTestable(), 180);
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交答案'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('完成考点'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('返回讲义'));
    await tester.pumpAndSettle();
    expect(find.text('先阅读这一节的考点。'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('继续阅读'), findsOneWidget);

    await tester.tap(find.text('第二章'));
    await tester.pumpAndSettle();
    expect(find.text('这一节暂时只有原文。'), findsOneWidget);
    expect(find.text('添加练习题'), findsOneWidget);
    expect(find.byType(StudyEditor), findsNothing);
  });

  testWidgets('today review recaps the due lesson before its practice',
      (tester) async {
    final workspace = _Workspace(const [
      StudyCard(
          id: 'chapter-new',
          subject: StudySubject.politics,
          title: '未学新章',
          reference: '',
          notes: '首次阅读',
          questions: [_question]),
      StudyCard(
          id: 'chapter-due',
          subject: StudySubject.politics,
          title: '已到期的章节',
          reference: '',
          notes: '已经读过',
          questions: [_question],
          dueOn: '2000-01-01',
          attempts: 1),
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
        home: ChangeNotifierProvider<StudyWorkspace>.value(
            value: workspace, child: const StudyScreen())));
    expect(find.text('1 个考点待练习'), findsOneWidget);
    await tester.tap(find.text('今日复习'));
    await tester.pumpAndSettle();
    final review = tester.widget<StudyReview>(find.byType(StudyReview));
    expect(review.cards.map((card) => card.id), ['chapter-due']);
    expect(find.text('已经读过'), findsOneWidget);
    expect(find.text(_question.prompt), findsNothing);
    await tester.tap(find.text('开始练习'));
    await tester.pumpAndSettle();
    expect(find.text(_question.prompt), findsOneWidget);
  });

  testWidgets('tablet directory switches the reader in the same screen',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1024, 680);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final workspace = _Workspace(const [
      StudyCard(
          id: 'first',
          subject: StudySubject.politics,
          title: '认识论',
          reference: '',
          notes: '第一节的讲义正文。',
          questions: [_question]),
      StudyCard(
          id: 'second',
          subject: StudySubject.politics,
          title: '实践论',
          reference: '',
          notes: '第二节的讲义正文。',
          questions: [_question]),
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
        home: ChangeNotifierProvider<StudyWorkspace>.value(
            value: workspace, child: const StudyScreen())));
    final chapter = find.text('实践论');
    final first = find.text('第一节的讲义正文。');
    expect(tester.getTopLeft(first).dx,
        greaterThan(tester.getTopLeft(chapter).dx));
    await tester.tap(chapter);
    await tester.pumpAndSettle();
    expect(find.text('专升本备考'), findsOneWidget);
    expect(find.text('章节目录'), findsOneWidget);
    expect(first, findsNothing);
    expect(find.text('第二节的讲义正文。'), findsOneWidget);
    await tester.tap(find.text('本节练习 · 1 题'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text(_question.prompt)).dy,
        lessThan(tester.getTopLeft(find.text(_longOption)).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('rotation keeps selected answer and marks the correct choice',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final workspace = _Workspace(const [
      StudyCard(
          id: 'rotate',
          subject: StudySubject.politics,
          title: '第一章',
          reference: '',
          notes: '阅读样本',
          questions: [_question]),
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(
        _phone(StudyReview(workspace: workspace, cards: workspace.cards)));
    await tester.tap(find.text('另一个选项').hitTestable());
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(1100, 700);
    await tester.pumpAndSettle();

    final submit = find.widgetWithText(FilledButton, '提交答案');
    expect(tester.getTopLeft(find.text(_question.prompt)).dy,
        lessThan(tester.getTopLeft(find.text(_longOption)).dy));
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(
        find.byWidgetPredicate(
            (widget) => widget is Icon && widget.semanticLabel == '正确选项'),
        findsOneWidget);
    expect(
        find.byWidgetPredicate(
            (widget) => widget is Icon && widget.semanticLabel == '误选'),
        findsOneWidget);
    expect(find.text('完成考点').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.text('解析')).dx,
        greaterThan(tester.getTopLeft(find.text(_longOption)).dx));
    tester.view.physicalSize = const Size(390, 800);
    await tester.pumpAndSettle();
    expect(find.byTooltip('收起解析').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('收起解析'));
    await tester.pumpAndSettle();
    expect(find.text('你选 B  ·  正确 A'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'phone keeps wrong selection in view and offers an existing follow-up',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final workspace = _Workspace(const [
      StudyCard(
        id: 'chapter-followup',
        subject: StudySubject.politics,
        title: '第一章',
        reference: '讲义',
        notes: '阅读样本',
        questions: [
          StudyQuestion(
            kind: StudyQuestionKind.choice,
            prompt: '从以下选项选出正确的一项。',
            options: ['第一项', '第二项', _longOption, '末尾正确项'],
            answer: '末尾正确项',
            source: '阅读样本',
            explanation: '先回到材料找判断依据。',
          ),
          _question,
        ],
      ),
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(
        _phone(StudyReview(workspace: workspace, cards: workspace.cards)));
    final selected = find.text('第二项');
    await tester.tap(selected);
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(selected);
    await tester.tap(find.text('提交答案'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(selected), before);
    expect(find.text('你选 B  ·  正确 D').hitTestable(), findsOneWidget);
    expect(find.text('解析'), findsNothing);
    await tester.tap(find.text('看解析'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('题库解析'));
    await tester.pumpAndSettle();
    expect(find.text('先回到材料找判断依据。'), findsOneWidget);
    await tester.tap(find.byTooltip('收起解析'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(selected), before);
    await tester.tap(find.text('看解析'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('试一道同考点题'), 140,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('试一道同考点题'));
    await tester.pumpAndSettle();
    expect(find.text(_question.prompt), findsOneWidget);
    expect(workspace.saves, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'retry keeps a guessed answer scheduled for tomorrow exactly once',
      (tester) async {
    final workspace = _Workspace(const [
      StudyCard(
        id: 'retry',
        subject: StudySubject.politics,
        title: '第一章',
        reference: '',
        notes: '阅读样本',
        questions: [_question],
      ),
    ])
      ..failNextSave = true;
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
        home: StudyReview(workspace: workspace, cards: workspace.cards)));
    await tester.tap(find.text(_longOption));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交答案'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('看解析'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('猜对了，明天再练'), 120,
        scrollable: find.byType(Scrollable).last);
    await tester.tap(find.text('猜对了，明天再练'));
    await tester.pumpAndSettle();
    expect(workspace.saves, isEmpty);
    expect(find.text('解析'), findsNothing);
    expect(find.text('回答正确'), findsOneWidget);
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(workspace.saves.single.attempts, 1);
    final now = DateTime.now();
    final tomorrow = studyDay(DateTime(now.year, now.month, now.day + 1));
    expect(workspace.saves.single.dueOn, tomorrow);
    expect(find.text('明天再练 · $tomorrow'), findsOneWidget);
  });

  testWidgets('two mistakes schedule a single topic for the next day',
      (tester) async {
    final workspace = _Workspace(const [
      StudyCard(
        id: 'topic-review',
        subject: StudySubject.politics,
        title: '实践与认识',
        reference: '',
        notes: '阅读样本',
        questions: [_question, _question],
      ),
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
        home: StudyReview(workspace: workspace, cards: workspace.cards)));
    for (final action in ['下一题', '完成考点']) {
      await tester.tap(find.text('另一个选项'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('提交答案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    final reviewed = workspace.saves.single;
    expect(reviewed.attempts, 1);
    final today = DateTime.now();
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    expect(workspace.due(today), isEmpty);
    expect(workspace.due(tomorrow).map((card) => card.id), ['topic-review']);

    var card = reviewed;
    var date = tomorrow;
    for (final days in [3, 7, 14, 14]) {
      card = card.afterReview(true, date);
      date = DateTime(date.year, date.month, date.day + days);
      expect(card.dueOn, studyDay(date));
    }
  });

  testWidgets(
      'multi-choice distinguishes a missed answer from a wrong selection',
      (tester) async {
    final workspace = _Workspace(const [
      StudyCard(
        id: 'multi-choice',
        subject: StudySubject.politics,
        title: '第一章',
        reference: '',
        notes: '阅读样本',
        questions: [
          StudyQuestion(
            kind: StudyQuestionKind.multiChoice,
            prompt: '选出符合材料的两项。',
            options: ['甲项', '乙项', '丙项', '丁项'],
            answerParts: ['甲项', '丙项'],
            answer: '甲项、丙项',
            source: '阅读样本',
          ),
        ],
      )
    ]);
    addTearDown(workspace.dispose);
    await tester.pumpWidget(MaterialApp(
        home: StudyReview(workspace: workspace, cards: workspace.cards)));
    await tester.tap(find.text('甲项'));
    await tester.tap(find.text('乙项'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交答案'));
    await tester.pumpAndSettle();
    expect(find.text('漏选'), findsOneWidget);
    expect(find.text('你选的'), findsOneWidget);
    expect(find.text('你选 A、B  ·  正确 A、C'), findsOneWidget);
  });

  final written = [
    (
      kind: StudyQuestionKind.blank,
      prompt: '标准是什么？',
      answer: '实践',
      parts: <String>[],
      entered: ['实践活动'],
      submit: '提交答案',
      grade: '对照参考答案',
    ),
    (
      kind: StudyQuestionKind.multiBlank,
      prompt: '填写 ____ 与 ____ 。',
      answer: '实践、认识',
      parts: ['实践', '认识'],
      entered: ['实践，', '认识'],
      submit: '提交答案',
      grade: '回答正确',
    ),
    (
      kind: StudyQuestionKind.recall,
      prompt: '回忆实践与认识的关系。',
      answer: '实践是认识的基础。',
      parts: <String>[],
      entered: <String>[],
      submit: '核对要点',
      grade: '对照参考答案',
    ),
    (
      kind: StudyQuestionKind.journal,
      prompt: '写出收到货款 100 元的会计分录。',
      answer: '银行存款\n应收账款\n100',
      parts: <String>[],
      entered: ['银行存款', '应收账款', '90'],
      submit: '提交答案',
      grade: '金额需要核对',
    ),
  ];
  for (final sample in written) {
    testWidgets('${sample.kind.name} keeps the response and correct feedback',
        (tester) async {
      final workspace = _Workspace([
        StudyCard(
          id: 'written-practice',
          subject: StudySubject.accounting,
          title: '答题',
          reference: '',
          notes: '阅读样本',
          questions: [
            StudyQuestion(
              kind: sample.kind,
              prompt: sample.prompt,
              answer: sample.answer,
              answerParts: sample.parts,
              source: '阅读样本',
            ),
          ],
        ),
      ]);
      addTearDown(workspace.dispose);
      await tester.pumpWidget(MaterialApp(
          home: StudyReview(workspace: workspace, cards: workspace.cards)));
      for (final (i, response) in sample.entered.indexed) {
        await tester.enterText(find.byType(TextField).at(i), response);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text(sample.submit));
      await tester.pumpAndSettle();
      expect(find.text(sample.grade), findsOneWidget);
      for (final response in sample.entered) {
        expect(find.text(response), findsOneWidget);
      }
      if (sample.kind == StudyQuestionKind.journal) {
        expect(find.text('参考 100'), findsOneWidget);
        expect(find.text('参考 应收账款'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
