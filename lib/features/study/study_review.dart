import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../widgets/rebuild_controls.dart';
import 'study_book_theme.dart';
import 'study_coach.dart';
import 'study_pdf.dart';
import 'study_workspace.dart';

part 'study_practice_analysis.dart';

class StudyReview extends StatefulWidget {
  const StudyReview({
    super.key,
    required this.workspace,
    required this.cards,
    this.returnLabel = '返回备考',
    this.revisitNotes = false,
  });

  final StudyWorkspace workspace;
  final List<StudyCard> cards;
  final String returnLabel;
  final bool revisitNotes;

  @override
  State<StudyReview> createState() => _StudyReviewState();
}

enum _Verdict { correct, incorrect, selfCheck, skipped }

enum _ChoiceMark { correct, selectedCorrect, selectedWrong, missed }

class _ReviewAnswer {
  const _ReviewAnswer(this.verdict, this.responses,
      {this.marks = const {}, this.differences = const {}});

  final _Verdict verdict;
  final List<String> responses;
  final Map<int, _ChoiceMark> marks;
  final Map<int, String> differences;
}

class _StudyReviewState extends State<StudyReview> {
  final _fields = List.generate(8, (_) => TextEditingController());
  final _scroll = ScrollController();
  final _selected = <int>{};
  final _finished = <StudyCard>[];
  int _cardIndex = 0;
  int _questionIndex = 0;
  bool _cardPassed = true;
  late bool _reading = widget.revisitNotes;
  _ReviewAnswer? _answer;
  bool _analysisOpen = false;
  int _step = 0;
  List<StudyExplanation> _aiSteps = const [];
  bool _loadingSteps = false;
  String? _stepError;
  bool _saving = false;
  StudyCard? _pendingSave;
  String? _saveError;

  StudyCard get _card => widget.cards[_cardIndex];
  StudyQuestion get _question => _card.questions[_questionIndex];
  bool get _lastQuestion => _questionIndex == _card.questions.length - 1;

  bool get _choice =>
      _question.kind == StudyQuestionKind.choice ||
      _question.kind == StudyQuestionKind.multiChoice;

  List<String> get _labels => switch (_question.kind) {
        StudyQuestionKind.blank => const ['你的答案'],
        StudyQuestionKind.multiBlank => [
            for (var i = 1; i <= _question.answerParts.length; i++) '第 $i 空',
          ],
        StudyQuestionKind.journal => const ['借方科目', '贷方科目', '金额'],
        _ => const [],
      };

  @override
  void dispose() {
    _scroll.dispose();
    for (final field in _fields) {
      field.dispose();
    }
    super.dispose();
  }

  _ReviewAnswer _judge(List<String> entered, {required bool skipped}) {
    final question = _question;
    if (_choice) {
      final correct = question.kind == StudyQuestionKind.choice
          ? [question.answer]
          : question.answerParts;
      final marks = <int, _ChoiceMark>{};
      for (final (index, option) in question.options.indexed) {
        final selected = _selected.contains(index);
        final expected = correct.contains(option);
        if (selected && expected) {
          marks[index] = _ChoiceMark.selectedCorrect;
        } else if (selected) {
          marks[index] = _ChoiceMark.selectedWrong;
        } else if (expected) {
          marks[index] =
              question.kind == StudyQuestionKind.multiChoice && !skipped
                  ? _ChoiceMark.missed
                  : _ChoiceMark.correct;
        }
      }
      final passed = _selected.length == correct.length &&
          marks.values
                  .where((mark) => mark == _ChoiceMark.selectedCorrect)
                  .length ==
              correct.length;
      return _ReviewAnswer(
        skipped
            ? _Verdict.skipped
            : passed
                ? _Verdict.correct
                : _Verdict.incorrect,
        [for (final i in _selected) question.options[i]],
        marks: marks,
      );
    }
    if (skipped) return _ReviewAnswer(_Verdict.skipped, entered);
    switch (question.kind) {
      case StudyQuestionKind.journal:
        final expected = question.answer.split('\n');
        if (expected.length != 3 || num.tryParse(expected.last) == null) {
          return _ReviewAnswer(_Verdict.selfCheck, entered);
        }
        final errors = question.checkJournal(entered);
        final differences = {
          for (final (i, label) in _labels.indexed)
            if (errors.contains(label)) i: expected[i].trim(),
        };
        return _ReviewAnswer(
          differences.isEmpty ? _Verdict.correct : _Verdict.incorrect,
          entered,
          differences: differences,
        );
      case StudyQuestionKind.blank:
      case StudyQuestionKind.multiBlank:
        final matched = question.kind == StudyQuestionKind.blank
            ? entered.single == question.answer
            : question.checkMultiBlank(entered);
        return _ReviewAnswer(
            matched ? _Verdict.correct : _Verdict.selfCheck, entered);
      default:
        return _ReviewAnswer(_Verdict.selfCheck, entered);
    }
  }

  void _reveal(List<String> entered, bool wide, {bool skipped = false}) {
    FocusScope.of(context).unfocus();
    setState(() {
      _answer = _judge(entered, skipped: skipped);
      _analysisOpen = wide || skipped;
      _step = _choice && !skipped && _question.explanation.trim().isNotEmpty
          ? 1
          : 0;
    });
  }

  void _reset() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    for (final field in _fields) {
      field.clear();
    }
    _selected.clear();
    _answer = null;
    _analysisOpen = false;
    _step = 0;
    _aiSteps = const [];
    _loadingSteps = false;
    _stepError = null;
    _pendingSave = null;
    _saveError = null;
  }

  void _updateAnalysis(VoidCallback update) => setState(update);

  Future<void> _advance(bool passed) async {
    if (_saving) return;
    final recalled = _cardPassed && passed;
    if (!_lastQuestion) {
      setState(() {
        _cardPassed = recalled;
        _questionIndex++;
        _reset();
      });
      return;
    }
    final reviewed =
        _pendingSave ?? _card.afterReview(recalled, DateTime.now());
    setState(() {
      _pendingSave = reviewed;
      _saving = true;
      _saveError = null;
      _analysisOpen = false;
    });
    try {
      await widget.workspace.saveCard(reviewed);
      if (!mounted) return;
      setState(() {
        _finished.add(reviewed);
        _cardIndex++;
        _questionIndex = 0;
        _cardPassed = true;
        _reading = widget.revisitNotes;
        _reset();
      });
    } catch (failure) {
      if (mounted) {
        setState(() =>
            _saveError = extractServerMessage(failure, fallback: '复习结果暂未保存'));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      StudyBookTheme(child: Builder(builder: _buildBook));

  Widget _buildBook(BuildContext context) {
    if (_finished.length == widget.cards.length) return _completion(context);
    if (_reading) return _reviewNotes(context);
    final theme = Theme.of(context);
    final reduceMotion = rebuildReduceMotion(context);
    return LayoutBuilder(builder: (context, bounds) {
      final wide = bounds.maxWidth >= studyTwoPaneWidth;
      final showSide = wide && _answer != null;
      final showSheet = !wide && _analysisOpen;
      final layoutWidth = math.min(bounds.maxWidth, 1136.0);
      final questionWidth =
          wide ? layoutWidth * .55 : math.min(layoutWidth, 640.0);
      return PopScope(
        canPop: !showSheet,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && showSheet) setState(() => _analysisOpen = false);
        },
        child: Scaffold(
          appBar: AppBar(
            title: Text(_card.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium),
          ),
          body: SafeArea(
            top: false,
            bottom: false,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: SizedBox(
                    width: layoutWidth,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: questionWidth,
                          child: ExcludeSemantics(
                            excluding: showSheet,
                            child: Column(
                              children: [
                                Expanded(
                                    child:
                                        _questionList(context, reduceMotion)),
                                _actions(context, wide, reduceMotion),
                              ],
                            ),
                          ),
                        ),
                        if (showSide)
                          Expanded(
                            child: Container(
                              margin: const EdgeInsets.fromLTRB(4, 8, 20, 16),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.surface,
                                border: Border.all(
                                    color: theme.colorScheme.outlineVariant),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: _analysis(context),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (showSheet) ...[
                  ModalBarrier(
                    color: Colors.black38,
                    dismissible: true,
                    semanticsLabel: '关闭解析',
                    onDismiss: () => setState(() => _analysisOpen = false),
                  ),
                  TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1, end: 0),
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    builder: (_, value, child) => FractionalTranslation(
                        translation: Offset(0, value), child: child),
                    child: DraggableScrollableSheet(
                      initialChildSize: .64,
                      minChildSize: .52,
                      maxChildSize: .95,
                      snap: true,
                      builder: (_, controller) => Material(
                        color: theme.colorScheme.surface,
                        borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(24)),
                        clipBehavior: Clip.antiAlias,
                        child: _analysis(context, sheetScroll: controller),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }

  Widget _questionList(BuildContext context, bool reduceMotion) {
    final theme = Theme.of(context);
    final answer = _answer;
    final question = _question;
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
      children: [
        Row(
          children: [
            Text('${_questionIndex + 1} / ${_card.questions.length}',
                style: theme.textTheme.labelLarge),
            const SizedBox(width: 12),
            Expanded(
              child: LinearProgressIndicator(
                value: (_questionIndex + 1) / _card.questions.length,
                borderRadius: BorderRadius.circular(4),
                minHeight: 3,
              ),
            ),
            const SizedBox(width: 12),
            Text(question.kind.label, style: theme.textTheme.labelMedium),
          ],
        ),
        const SizedBox(height: 22),
        Text(question.prompt,
            style: studySerif(theme.textTheme.headlineSmall,
                    weight: FontWeight.w700)
                .copyWith(height: 1.48)),
        const SizedBox(height: 22),
        if (_choice)
          for (final (index, option) in question.options.indexed)
            _ChoiceTile(
              letter: _letter(index),
              text: option,
              selected: _selected.contains(index),
              multiple: question.kind == StudyQuestionKind.multiChoice,
              mark: answer?.marks[index],
              reduceMotion: reduceMotion,
              onTap: answer != null
                  ? null
                  : () => setState(() {
                        if (question.kind == StudyQuestionKind.choice) {
                          _selected
                            ..clear()
                            ..add(index);
                        } else if (!_selected.add(index)) {
                          _selected.remove(index);
                        }
                      }),
            ),
        for (final (i, label) in _labels.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TextField(
              controller: _fields[i],
              readOnly: answer != null,
              onChanged: (_) => setState(() {}),
              maxLines: question.kind == StudyQuestionKind.journal ? 1 : null,
              keyboardType: question.kind == StudyQuestionKind.journal && i == 2
                  ? const TextInputType.numberWithOptions(decimal: true)
                  : null,
              decoration: InputDecoration(
                labelText: label,
                helperText: answer?.differences[i] == null
                    ? null
                    : '参考 ${answer!.differences[i]}',
                helperMaxLines: 4,
              ),
            ),
          ),
      ],
    );
  }

  Widget _actions(BuildContext context, bool wide, bool reduceMotion) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final entered =
        _fields.take(_labels.length).map((f) => f.text.trim()).toList();
    final answer = _answer;
    final verdict = answer?.verdict;
    final selfCheck = verdict == _Verdict.selfCheck;
    final recall = _question.kind == StudyQuestionKind.recall;
    final canSubmit =
        _choice ? _selected.isNotEmpty : entered.every((v) => v.isNotEmpty);
    final label = switch (verdict) {
      null => recall ? '核对要点' : '提交答案',
      _Verdict.selfCheck => '要点答到了',
      _ => _lastQuestion ? '完成考点' : '下一题',
    };
    final result = answer == null ? null : _resultText(answer);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.outlineVariant)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.fromLTRB(20, 9, 20, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (result != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Semantics(
                  liveRegion: true,
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(verdict),
                    tween: Tween(begin: .25, end: 1),
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    builder: (_, opacity, child) =>
                        Opacity(opacity: opacity, child: child),
                    child: Text(result, style: theme.textTheme.titleSmall),
                  ),
                ),
              ),
            if (_saveError case final error?)
              Text(error,
                  style:
                      theme.textTheme.bodySmall?.copyWith(color: colors.error)),
            Row(
              children: [
                if (answer == null && !recall)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextButton(
                      onPressed: () => _reveal(entered, wide, skipped: true),
                      child: const Text('先看解析'),
                    ),
                  ),
                if (answer != null && !wide && !selfCheck)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TextButton(
                      onPressed: () => setState(() => _analysisOpen = true),
                      child: const Text('看解析'),
                    ),
                  ),
                Expanded(
                  child: FilledButton(
                    style: const ButtonStyle(animationDuration: Duration.zero),
                    onPressed: _saving
                        ? null
                        : answer == null
                            ? canSubmit
                                ? () => _reveal(entered, wide || recall)
                                : null
                            : () => _advance(
                                verdict == _Verdict.correct || selfCheck),
                    child: Text(_saving
                        ? '正在保存…'
                        : _saveError == null
                            ? label
                            : '重试保存'),
                  ),
                ),
              ],
            ),
            if (selfCheck)
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  if (!wide)
                    TextButton(
                      onPressed: () => setState(() => _analysisOpen = true),
                      child: const Text('看解析'),
                    ),
                  TextButton(
                    onPressed: _saving ? null : () => _advance(false),
                    child: const Text('明天再练'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  String _resultText(_ReviewAnswer answer) {
    if (answer.verdict == _Verdict.skipped) return '已看参考答案';
    if (answer.verdict == _Verdict.selfCheck) return '对照参考答案';
    if (answer.verdict == _Verdict.correct) return '回答正确';
    if (!_choice) {
      return '${answer.differences.keys.map((i) => _labels[i]).join('、')}需要核对';
    }
    final selected = [
      for (final (i, _) in _question.options.indexed)
        if (_selected.contains(i)) _letter(i),
    ];
    final correct = [
      for (final entry in answer.marks.entries)
        if (entry.value != _ChoiceMark.selectedWrong) _letter(entry.key),
    ];
    return '你选 ${selected.join('、')}  ·  正确 ${correct.join('、')}';
  }

  Widget _reviewNotes(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('今日复习')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView(
                    key: ValueKey(_card.id),
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 28),
                    children: [
                      Text(_card.title, style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 20),
                      Text(_card.notes,
                          style: studySerif(theme.textTheme.bodyLarge)
                              .copyWith(height: 1.7)),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
                  child: FilledButton(
                    onPressed: () => setState(() => _reading = false),
                    child: const Text('开始练习'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _completion(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('本次复习')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
              children: [
                Icon(Icons.check_circle_outline,
                    size: 40, color: theme.colorScheme.primary),
                const SizedBox(height: 16),
                Text('已完成 ${_finished.length} 个考点',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineSmall),
                const SizedBox(height: 22),
                for (final item in _finished) ...[
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.title),
                    subtitle: Text(item.level == 0
                        ? '明天再练 · ${item.dueOn}'
                        : '下次复习 · ${item.dueOn}'),
                  ),
                ],
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(widget.returnLabel),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _letter(int index) => String.fromCharCode(65 + index);

class _ChoiceTile extends StatelessWidget {
  const _ChoiceTile({
    required this.letter,
    required this.text,
    required this.selected,
    required this.multiple,
    required this.mark,
    required this.reduceMotion,
    required this.onTap,
  });

  final String letter;
  final String text;
  final bool selected;
  final bool multiple;
  final _ChoiceMark? mark;
  final bool reduceMotion;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final green = dark ? const Color(0xff9bd4af) : const Color(0xff28704c);
    final (badge, icon, ink) = switch (mark) {
      _ChoiceMark.correct => ('正确', Icons.check_rounded, green),
      _ChoiceMark.selectedCorrect => ('选对了', Icons.check_rounded, green),
      _ChoiceMark.selectedWrong => ('你选的', Icons.close_rounded, colors.error),
      _ChoiceMark.missed => ('漏选', Icons.check_rounded, green),
      null => ('', null, colors.primary),
    };
    final filled = selected || mark != null;
    final duration = reduceMotion
        ? Duration.zero
        : Duration(milliseconds: mark == null ? 120 : 180);
    final indicatorWidth = MediaQuery.textScalerOf(context).scale(40);
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Semantics(
        selected: selected,
        label: badge.isEmpty ? null : badge,
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: filled
                ? Color.alphaBlend(ink.withAlpha(18), colors.surface)
                : colors.surface,
            border: Border.all(color: filled ? ink : colors.outlineVariant),
            borderRadius: BorderRadius.circular(13),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(13),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(9, 10, 12, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: indicatorWidth,
                      child: Column(
                        children: [
                          AnimatedContainer(
                            duration: duration,
                            width: 30,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: selected ? ink : colors.surface,
                              border: Border.all(
                                  color: filled ? ink : colors.outlineVariant),
                              borderRadius:
                                  BorderRadius.circular(multiple ? 7 : 15),
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              clipBehavior: Clip.none,
                              children: [
                                Center(
                                    child: Text(letter,
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                                color: selected
                                                    ? colors.onPrimary
                                                    : colors.onSurface))),
                                if (icon != null)
                                  Positioned(
                                    right: -5,
                                    top: -4,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: colors.surface,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Icon(icon,
                                          size: 15,
                                          color: ink,
                                          semanticLabel:
                                              mark == _ChoiceMark.selectedWrong
                                                  ? '误选'
                                                  : '正确选项'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Text(badge.isEmpty ? ' ' : badge,
                              maxLines: 1,
                              style: theme.textTheme.labelSmall
                                  ?.copyWith(fontSize: 11, color: ink)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(text,
                            style: theme.textTheme.bodyLarge
                                ?.copyWith(height: 1.44)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
