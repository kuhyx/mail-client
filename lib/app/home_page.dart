import 'dart:async';

import 'package:design_system/design_system.dart';
import 'package:mail_client/app/add_account_page.dart';
import 'package:mail_client/app/compose_page.dart';
import 'package:mail_client/app/folders.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/app/menu.dart';
import 'package:mail_client/app/message_body.dart';
import 'package:mail_client/app/message_list.dart';
import 'package:mail_client/app/reader.dart';
import 'package:mail_client/app/waiting_job.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';
import 'package:material_ui/material_ui.dart';

/// The width from which a message opens beside the list.
const double twoPaneWidth = 840;

/// How often new mail is fetched while the app is open.
const refreshEvery = Duration(minutes: 2);

/// How often a server that could not be reached is asked again.
const retryEvery = Duration(seconds: 15);

/// The list of messages, with the open one beside it on wide windows.
class HomePage extends StatefulWidget {
  /// Works on the accounts of [services].
  const new({required this.services, required this.openLink, super.key});

  /// Accounts and ways to open them.
  final Services services;

  /// Opens links.
  final OpenLink openLink;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final _model = MailboxModel(widget.services);
  late final AppLifecycleListener _lifecycle;
  late final Timer _timer;
  late final Timer _retry;
  MailSummary? _selected;
  final _picked = <(String, String)>{};

  @override
  void initState() {
    super.initState();
    workInBackground(_model);
    unawaited(_model.start());
    _lifecycle = AppLifecycleListener(onResume: _model.start);
    _timer = Timer.periodic(refreshEvery, (_) => _model.refresh());
    _retry = Timer.periodic(retryEvery, (_) => _model.retry());
  }

  @override
  void dispose() {
    _timer.cancel();
    _retry.cancel();
    _lifecycle.dispose();
    _model.dispose();
    super.dispose();
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _pick(MailSummary line) => setState(() {
    if (!_picked.remove(line.key)) _picked.add(line.key);
  });

  Future<void> _move(List<MailSummary> lines, Place place) async {
    final keys = {for (final line in lines) line.key};
    setState(() {
      _picked.removeAll(keys);
      if (keys.contains(_selected?.key)) _selected = null;
    });
    final (:count, :waiting, :problem, :undo) = await _model.move(lines, place);
    String tally(String word, int count) => count == 1 ? word : '$word: $count';
    if (!mounted) return;
    final news = [
      if (count > 0) tally(place.done, count),
      if (waiting > 0) tally('Queued', waiting),
      ?problem,
    ].join(' · ');
    final action = undo == null
        ? null
        : (label: 'Undo', onPressed: () => unawaited(_undo(undo)));
    if (problem == null) {
      showToast(context, news, action: action);
    } else {
      showError(context, news, action: action);
    }
  }

  Future<void> _undo(Future<bool> Function() undo) async {
    try {
      final back = await undo();
      if (back || !mounted) return;
      showToast(context, 'Queued');
    } on Object catch (error) {
      if (mounted) showError(context, problemText(error));
    }
  }

  Future<void> _star(List<MailSummary> lines, {required bool on}) async {
    final problem = await _model.star(lines, on: on);
    if (problem != null && mounted) showError(context, problem);
  }

  void _add() => _push(
    AddAccountPage(
      services: widget.services,
      openLink: widget.openLink,
      onAdded: _model.added,
    ),
  );

  void _compose(String from, Draft start) =>
      _push(ComposePage(model: _model, from: from, start: start));

  Reader _reader(MailSummary line, {required bool beside}) => Reader(
    key: ValueKey((line.account, line.id)),
    model: _model,
    line: line,
    openLink: widget.openLink,
    beside: beside,
    onReply: (draft) => _compose(line.account, draft),
    onMove: (place) {
      if (!beside) Navigator.of(context).pop();
      unawaited(_move([line], place));
    },
  );

  void _open(MailSummary line, {required bool beside}) {
    setState(() => _selected = beside ? line : null);
    if (beside) return;
    _push(Scaffold(body: _reader(line, beside: false)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final Folder(:title, :moves, :hasStars) = _model.folder;
      final hasAccounts = _model.accounts.isNotEmpty;
      final lines = _model.messages;
      final picked = [
        for (final line in lines)
          if (_picked.contains(line.key)) line,
      ];
      final unstarred = picked.any((line) => !line.starred);
      IconButton mover(Place place) => IconButton(
        onPressed: () => _move(picked, place),
        tooltip: place.action,
        icon: Icon(place.icon),
      );
      final selectAll = AppTip(
        word: 'All',
        demo: AppDemo.select,
        child: IconButton(
          onPressed: () => setState(
            () => _picked.addAll([for (final line in lines) line.key]),
          ),
          icon: const Icon(Icons.select_all),
        ),
      );
      final page = Scaffold(
        appBar: picked.isNotEmpty
            ? AppBar(
                leading: IconButton(
                  onPressed: () => setState(_picked.clear),
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close),
                ),
                // More would not fit beside the buttons on a phone.
                title: Text(
                  '${picked.length}',
                  semanticsLabel: '${picked.length} selected',
                ),
                actions: [
                  ...moves.take(moves.length - 1).map(mover),
                  if (hasStars)
                    IconButton(
                      onPressed: () {
                        setState(_picked.clear);
                        unawaited(_star(picked, on: unstarred));
                      },
                      tooltip: unstarred ? 'Star' : 'Unstar',
                      icon: Icon(unstarred ? Icons.star_outline : Icons.star),
                    ),
                  // Where it is in the other bar: a second tap there
                  // must not move anything.
                  selectAll,
                  mover(moves.last),
                ],
              )
            : AppBar(
                leading: hasAccounts
                    ? Menu(
                        model: _model,
                        onAdd: widget.services.canChangeAccounts ? _add : null,
                        onShow: () => setState(() {
                          _selected = null;
                          _picked.clear();
                        }),
                      )
                    : null,
                title: Text(
                  _model.only == null ? title : '$title · ${_model.only}',
                ),
                actions: [
                  if (lines.isNotEmpty) selectAll,
                  if (hasAccounts)
                    IconButton(
                      onPressed: _model.refresh,
                      tooltip: 'Refresh',
                      icon: const Icon(Icons.refresh),
                    ),
                ],
              ),
        floatingActionButton: hasAccounts
            ? FloatingActionButton.extended(
                onPressed: () => _compose(
                  _model.only ?? _model.accounts.first.email,
                  const Draft(to: [], subject: '', body: ''),
                ),
                icon: const Icon(Icons.edit),
                label: const Text('Write'),
              )
            : null,
        body: hasAccounts ? _mail() : _welcome(),
      );
      return PopScope(
        canPop: picked.isEmpty,
        onPopInvokedWithResult: (left, _) {
          if (!left) setState(_picked.clear);
        },
        child: page,
      );
    },
  );

  Widget _mail() => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= twoPaneWidth;
      final selected = wide ? _selected : null;
      final list = MessageList(
        model: _model,
        selected: selected,
        onOpen: (line) => _open(line, beside: wide),
        picked: _picked,
        onPick: _pick,
        onMove: (line, place) => _move([line], place),
        onStar: (line) => _star([line], on: !line.starred),
      );
      if (!wide) return list;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: 380, child: list),
          const VerticalDivider(width: 1),
          Expanded(
            child: selected == null
                ? const Center(
                    child: Icon(
                      Icons.mark_email_unread_outlined,
                      size: 64,
                      semanticLabel: 'Pick a message.',
                    ),
                  )
                : _reader(selected, beside: true),
          ),
        ],
      );
    },
  );

  Widget _welcome() {
    if (!_model.ready) return const Center(child: AppProgress());
    final problem = _model.storeProblem;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          if (problem == null)
            const Icon(Icons.alternate_email, size: 64)
          else
            Text(problem, textAlign: TextAlign.center),
          FilledButton.icon(
            onPressed: problem == null ? _add : _model.start,
            icon: Icon(problem == null ? Icons.person_add : Icons.refresh),
            label: Text(problem == null ? 'Add' : 'Retry'),
          ),
        ],
      ),
    );
  }
}
