import 'package:design_system/design_system.dart';
import 'package:mail_client/app/analyst.dart';
import 'package:mail_client/core/analysis.dart';
import 'package:material_ui/material_ui.dart';

/// Above a mail: what Claude says about it, or that it is still reading.
class AnalysisCard extends StatelessWidget {
  /// Shows [reading].
  const new({
    required this.reading,
    required this.onRetry,
    required this.onClose,
    super.key,
  });

  /// Claude's work on the mail.
  final Reading reading;

  /// Asks once more after a failure.
  final VoidCallback onRetry;

  /// Stops Claude, or removes what it said.
  final VoidCallback onClose;

  static const Map<Verdict, (String, IconData, AppPillTone)> _looks = {
    Verdict.act: ('Act', Icons.assignment_late_outlined, AppPillTone.warning),
    Verdict.maybe: ('Maybe', Icons.help_outline, AppPillTone.info),
    Verdict.nothing: (
      'Nothing',
      Icons.check_circle_outline,
      AppPillTone.success,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final Reading(:analysis, :problem) = reading;
    final running = analysis == null && problem == null;
    final (title, icon, tone) = switch (analysis) {
      final analysis? => _looks[analysis.verdict]!,
      _ when running => ('Reading…', Icons.auto_awesome, AppPillTone.neutral),
      _ => ('Failed', Icons.error_outline, AppPillTone.danger),
    };
    return AppCard(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacing.sm,
        children: [
          Row(
            spacing: AppSpacing.sm,
            children: [
              Icon(icon, color: tone.iconColor(Theme.of(context).colorScheme)),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: onClose,
                tooltip: running ? 'Stop' : 'Close',
                icon: Icon(running ? Icons.stop : Icons.close),
              ),
            ],
          ),
          if (running) const LinearProgressIndicator(),
          if (problem != null) ...[
            Text(problem),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ),
          ],
          if (analysis != null) _answer(context, analysis),
        ],
      ),
    );
  }

  // One text, so that all of it can be marked and copied.
  Widget _answer(BuildContext context, Analysis analysis) =>
      SelectableText.rich(
        TextSpan(
          children: [
            TextSpan(text: analysis.answer),
            for (final (index, step) in analysis.steps.indexed)
              TextSpan(text: '${index == 0 ? '\n' : ''}\n${index + 1}. $step'),
            if (analysis.summary.isNotEmpty)
              TextSpan(text: '\n\n${analysis.summary}'),
            TextSpan(
              text: [
                '\n',
                if (analysis.notRead.isNotEmpty)
                  'Skipped: ${analysis.notRead.join(', ')}',
                '⚠ Unverified',
              ].join('\n'),
              style: TextStyle(
                fontSize: AppTextSize.caption,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      );
}
