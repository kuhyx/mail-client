# CLAUDE.md

mail-client: Gmail and Proton Mail for Linux and Android, one Flutter app and
one JSON command line over the same core. `README.md` says what it can do.

## Commands

- run: `MAIL_CLIENT_PROFILE=demo flutter run -d linux` (demo accounts: keep `dart run tool/demo.dart` running)
- test: `flutter test --reporter=failures-only`
- nightly: `tool/check.sh`
- test-changed: `scripts/test_changed.sh`
- lint: `flutter analyze`
- coverage: `flutter test --coverage --reporter=failures-only`
- coverage-gaps: `coverage-gaps coverage/lcov.info`
- check: `tool/check.sh` (what the night run does: format, lint, tests, 100 % coverage)
- deploy: `git -C ~/src/mail-client pull --ff-only && bash ~/src/mail-client/scripts/deploy.sh` (installs the app and the command on this PC and starts them, then puts the phone app on the app store; the phone gets updates from there)

## Layout

- `lib/core/`: models, the `MailBackend` interface, account storage, text
  handling. No Flutter imports, so the command line can use it. Offline:
  `mail_store.dart` keeps lists, messages, files and waiting changes on disk
  (Linux: `~/.local/share/mail-client/mail/<profile>`), `saved_mail.dart` reads
  from there first and downloads the rest, `changes.dart` are the things a user
  can do, `outbox.dart` brings them to the servers in order. Only an
  `OfflineException` makes a change wait; throw it only when the server surely
  did nothing.
- Whole mailboxes come to the device in the background: `collector.dart` goes
  through all lists (one folder's list: `feed.dart`) and has `saved_mail.dart`
  download the messages, their files and web pictures (`web_picture.dart`). New
  mail comes on any network, old mail only when `Services.bulk` says there is
  room (`pc_room.dart`, `MailEngine.kt`) and up to a limit per day. The open app
  and `mail-client sync` (`sync_command.dart`, run by
  `linux/mail-client-sync.timer`) share the folder: `app_lock.dart` makes `sync`
  stop when the app opens, so that nothing is sent twice.
- `lib/imap/`: Gmail (IMAP and SMTP, package `enough_mail`).
  `background_mail.dart` runs a mailbox in an isolate, for long downloads.
  `attachments.dart`
  finds and adds the files of a message, also for Proton.
- `lib/proton/`: Proton's own API. `srp.dart` is the login proof,
  `proton_login.dart` the sign-in steps, `proton_crypto.dart` the PGP work
  (in isolates; `file_cipher.dart` does attached files, because dart_pg takes
  minutes for a photo), `proton_api.dart` the HTTP client that renews tokens,
  `proton_backend.dart` the mailbox.
- `lib/cli/` and `bin/mail.dart`: the command line. `setup_command.dart` and
  `files.dart` (`--attach`, `save`) are parts of it. `setup --phone` pipes
  accounts through adb (`phone.dart`) into `HandoverProvider.kt`; the app takes
  them on start and resume (`lib/core/handover.dart`). The phone gets a Proton
  session of its own, because Proton's refresh tokens work once.
- `scripts/mail_setup.py`: `setup` with less typing, then one real test mail per
  account (tests: `test/scripts/`).
- `lib/app/` and `lib/main.dart`: the screens. `mailbox_model.dart` holds the
  state, `waiting_page.dart` lists what waits for a connection,
  `waiting_job.dart` with `WaitingJob.kt` finishes it and downloads mail on
  Android while the app is closed. All of Android shares one Flutter engine
  (`MailEngine.kt`), because two outboxes could send a mail twice.
  `folders.dart` says how each folder looks and where its mail can go,
  `home_page.dart` shows one or two panes, `file_dialogs.dart` picks and
  saves files. `reader.dart` shows a message: `message_files.dart` fetches its
  files and pictures once each, `message_body.dart` is the text with pictures in
  it (laid out by `lib/core/body_text.dart`), `file_view.dart` shows a photo, PDF
  or text file (which one: `lib/core/file_kind.dart`).
- A mail with a `<table>` goes through `lib/app/designed_mail.dart` instead of
  the text. `lib/core/mail_design.dart` first puts style sheets, media rules and
  table attributes on the elements. `flutter_widget_from_html_core` then draws
  them with the changes in `mail_widgets.dart`. Its own tables ignore the widths
  of columns, so `mail_table.dart` lays them out (`lib/core/table_columns.dart`
  shares out the width).
  Last, `lib/core/mail_contrast.dart` gives all its words 7:1 on what is behind
  them (WCAG 2.2 AAA): the sender's hue stays, the lightness moves.
- Claude reads a mail: `lib/core/analysis.dart` has the question and the answer,
  `readable_files.dart` turns files into kinds Claude can read (`office_text.dart`
  for office files), `lib/app/analyst.dart` does the work and keeps the answers,
  `analysis_card.dart` shows them. `Services.claude` is `claude_cli.dart` on Linux
  and `phone_claude.dart` on Android (package `phone_claude` in utils, which asks
  the app claude-phone); null on the site. Claude gets no tool but Read, only in
  the folder with the files of the mail: mails can contain orders to it.
- `lib/main_site.dart` and `lib/site/`: the browser version, a made-up mailbox
  without any server (`scripts/build_site_app.sh`, `repo-contract.toml`).
- `tool/mailsim/` (Go): IMAP, SMTP and Proton servers for tests and the demo.
- `test/support/`: `sim.dart` starts mailsim, `meddler.dart` changes single
  answers of it, `fakes.dart` has in-memory accounts for screen tests,
  `mailbox_app.dart` opens the app on them, `scripted.dart` answers as told,
  `fake_picker.dart` stands in for the file dialogs, `fake_pdf.dart` for the
  system's PDF drawing.

## Rules

- Write the failing check first, then the code. Commit with a `Todo: 4bab53c5` trailer.
- Line coverage stays at 100 %. No ignore comments to get there.
- Tests never talk to real mail servers. Use mailsim.
- `MAIL_CLIENT_PROFILE=<name>` picks another set of accounts in the keyring.
  Always set it when you run the app or the command yourself: without it you
  are in the owner's real mail, and `send`, `archive` and `delete` act at once.
- Material widgets come from `package:material_ui`, not `flutter/material.dart`.
- Never log or print passwords, tokens or key passphrases.

## Build time

- The release APK holds a build slot 48 s (was 66 s; the board's limit is 60 s): `android/flutter_worker.gradle` compiles
  the Dart code beside Kotlin and R8, and Gradle's build cache (`org.gradle.caching`) keeps the plugins' outputs.
