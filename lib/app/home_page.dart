import 'dart:async';

import 'package:mail_client/app/add_account_page.dart';
import 'package:mail_client/app/compose_page.dart';
import 'package:mail_client/app/mailbox_model.dart';
import 'package:mail_client/app/menu.dart';
import 'package:mail_client/app/message_list.dart';
import 'package:mail_client/app/reader.dart';
import 'package:mail_client/core/models.dart';
import 'package:mail_client/core/services.dart';
import 'package:material_ui/material_ui.dart';

/// The width from which a message opens beside the list.
const double twoPaneWidth = 840;

/// How often new mail is fetched while the app is open.
const refreshEvery = Duration(minutes: 2);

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
  MailSummary? _selected;

  @override
  void initState() {
    super.initState();
    unawaited(_model.start());
    _lifecycle = AppLifecycleListener(onResume: _model.refresh);
    _timer = Timer.periodic(refreshEvery, (_) => _model.refresh());
  }

  @override
  void dispose() {
    _timer.cancel();
    _lifecycle.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final account = await Navigator.of(context).push(
      MaterialPageRoute<Account>(
        builder: (_) => AddAccountPage(
          services: widget.services,
          openLink: widget.openLink,
        ),
      ),
    );
    if (account != null) await _model.added(account);
  }

  void _push(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  void _compose(String from, Draft start) =>
      _push(ComposePage(model: _model, from: from, start: start));

  Reader _reader(MailSummary line) => Reader(
    key: ValueKey((line.account, line.id)),
    model: _model,
    line: line,
    openLink: widget.openLink,
    onReply: (draft) => _compose(line.account, draft),
  );

  void _open(MailSummary line, {required bool beside}) {
    setState(() => _selected = beside ? line : null);
    if (!beside) _push(Scaffold(appBar: AppBar(), body: _reader(line)));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _model,
    builder: (context, _) {
      final folder = _model.folder == Folder.inbox ? 'Inbox' : 'Sent';
      final hasAccounts = _model.accounts.isNotEmpty;
      return Scaffold(
        appBar: AppBar(
          title: Text(
            _model.only == null ? folder : '$folder · ${_model.only}',
          ),
          actions: [
            if (hasAccounts)
              IconButton(
                onPressed: _model.refresh,
                tooltip: 'Fetch new mail',
                icon: const Icon(Icons.refresh),
              ),
          ],
        ),
        drawer: hasAccounts
            ? Menu(
                model: _model,
                onAdd: _add,
                onShow: () => setState(() => _selected = null),
              )
            : null,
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
      );
      if (!wide) return list;
      return Row(
        children: [
          SizedBox(width: 380, child: list),
          const VerticalDivider(width: 1),
          Expanded(
            child: selected == null
                ? const Center(child: Text('Pick a message.'))
                : _reader(selected),
          ),
        ],
      );
    },
  );

  Widget _welcome() {
    if (!_model.ready) return const Center(child: CircularProgressIndicator());
    final problem = _model.storeProblem;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          Text(
            problem ?? 'Add your Gmail or Proton account to start.',
            textAlign: TextAlign.center,
          ),
          FilledButton(
            onPressed: problem == null ? _add : _model.start,
            child: Text(problem == null ? 'Add account' : 'Try again'),
          ),
        ],
      ),
    );
  }
}
