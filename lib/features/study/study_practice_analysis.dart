part of 'study_review.dart';

extension on _StudyReviewState {
  List<StudyExplanation> _analysisSteps(_ReviewAnswer answer) {
    final question = _question;
    return [
      (
        title: _choice ? '核对选项' : '参考答案',
        detail: _choice
            ? [
                for (final entry in answer.marks.entries)
                  if (entry.value != _ChoiceMark.selectedWrong)
                    '${_letter(entry.key)}. ${question.options[entry.key]}',
              ].join('\n')
            : question.answer,
        quote: '',
      ),
      if (question.explanation.trim().isNotEmpty)
        (title: '题库解析', detail: question.explanation, quote: ''),
      if (question.source.isNotEmpty)
        (title: '讲义依据', detail: question.source, quote: ''),
      ..._aiSteps,
    ];
  }

  Future<void> _explainWithAi(_ReviewAnswer answer, int startAt) async {
    _updateAnalysis(() {
      _loadingSteps = true;
      _stepError = null;
    });
    try {
      final steps = await widget.workspace.explainPractice(
        cardId: _card.id,
        questionIndex: _questionIndex,
        selected: _coachResponses(answer),
      );
      if (!mounted || !identical(_answer, answer)) return;
      _updateAnalysis(() {
        _aiSteps = steps;
        _step = startAt;
        _loadingSteps = false;
      });
    } catch (failure) {
      if (!mounted || !identical(_answer, answer)) return;
      _updateAnalysis(() {
        _loadingSteps = false;
        _stepError = extractServerMessage(failure, fallback: '暂时无法生成讲解');
      });
    }
  }

  List<String> _coachResponses(_ReviewAnswer answer) => [
        for (final text in answer.responses)
          if (text.isNotEmpty) String.fromCharCodes(text.runes.take(350)),
      ];

  Widget _analysis(BuildContext context, {ScrollController? sheetScroll}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final answer = _answer!;
    final question = _question;
    final steps = _analysisSteps(answer);
    final item = steps[_step];
    final firstAiStep = steps.length - _aiSteps.length;
    final isAi = _step >= firstAiStep;
    final pdfAccount = widget.workspace.account;
    final canAsk = widget.workspace.coachAvailable;
    return ListView(
      controller: sheetScroll,
      primary: false,
      padding: EdgeInsets.fromLTRB(20, sheetScroll == null ? 20 : 8, 20,
          24 + MediaQuery.paddingOf(context).bottom),
      children: [
        if (sheetScroll != null)
          Center(
            child: Container(
              width: 32,
              height: 4,
              decoration: BoxDecoration(
                color: colors.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: Text('解析', style: theme.textTheme.titleLarge)),
            if (sheetScroll != null)
              IconButton(
                tooltip: '收起解析',
                onPressed: () => _updateAnalysis(() => _analysisOpen = false),
                icon: const Icon(Icons.close_rounded),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (sheetScroll != null &&
            _choice &&
            answer.verdict == _Verdict.incorrect)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Text(_resultText(answer), style: theme.textTheme.titleSmall),
          ),
        if (steps.length > 1)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final (index, step) in steps.indexed)
                ChoiceChip(
                  label: Text(index >= firstAiStep
                      ? 'AI ${index - firstAiStep + 1}'
                      : step.title),
                  selected: index == _step,
                  backgroundColor: colors.surface,
                  selectedColor: colors.primaryContainer,
                  onSelected: (_) => _updateAnalysis(() => _step = index),
                ),
            ],
          ),
        const SizedBox(height: 12),
        if (isAi) ...[
          Text('AI 讲解 · ${item.title}', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
        ],
        SelectableText(
          item.detail,
          style: theme.textTheme.bodyLarge?.copyWith(height: 1.62),
        ),
        if (item.quote.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 14),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: colors.surfaceContainerLow,
              border: Border(left: BorderSide(width: 2, color: colors.outline)),
            ),
            child: SelectableText(item.quote,
                style: studySerif(theme.textTheme.bodyMedium)
                    .copyWith(height: 1.55)),
          ),
        if (question.answerPage case final page?
            when pdfAccount != null && StudyPdf.available)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => openStudyPage(context, page, pdfAccount),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: Text('答案出处 · PDF 第 ${page.page} 页'),
            ),
          ),
        if (question.questionPage case final page?
            when pdfAccount != null &&
                StudyPdf.available &&
                (question.answerPage?.documentId != page.documentId ||
                    question.answerPage?.page != page.page))
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => openStudyPage(context, page, pdfAccount),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: Text('试题出处 · PDF 第 ${page.page} 页'),
            ),
          ),
        const SizedBox(height: 14),
        if (_loadingSteps) const LinearProgressIndicator(),
        if (_stepError case final error?)
          Text(error, style: TextStyle(color: colors.error)),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            if (canAsk && _aiSteps.isEmpty)
              OutlinedButton(
                onPressed: _loadingSteps || _saving
                    ? null
                    : () => _explainWithAi(answer, firstAiStep),
                child: Text(_stepError == null ? 'AI 分步讲解' : '重试 AI 讲解'),
              ),
            if (canAsk)
              TextButton.icon(
                onPressed: _saving
                    ? null
                    : () => Navigator.of(context).push<void>(
                          MaterialPageRoute(
                            builder: (_) => StudyCoach(
                              workspace: widget.workspace,
                              card: _card,
                              questionIndex: _questionIndex,
                              selected: _coachResponses(answer),
                              step:
                                  '${item.title}\n${String.fromCharCodes(item.detail.runes.take(320))}',
                            ),
                          ),
                        ),
                icon: const Icon(Icons.chat_bubble_outline, size: 17),
                label: const Text('问这一步'),
              ),
            if (!_lastQuestion &&
                _card.questions[_questionIndex + 1].prompt.trim() !=
                    question.prompt.trim() &&
                (answer.verdict == _Verdict.incorrect ||
                    answer.verdict == _Verdict.skipped))
              TextButton(
                onPressed: () => _advance(false),
                child: const Text('试一道同考点题'),
              ),
            if (answer.verdict == _Verdict.correct)
              TextButton(
                onPressed: _saving ? null : () => _advance(false),
                child: const Text('猜对了，明天再练'),
              ),
          ],
        ),
      ],
    );
  }
}
