# mail-client

A small mail client for Gmail and Proton Mail, on Linux and Android. All
accounts share one inbox. You can read mail, reply, write new mail, send and
save files, archive and delete mail, in the app or from the command line.

## What it does and does not do

- Gmail works over IMAP and SMTP with an app password.
- Proton Mail works directly, without Proton Bridge: the app signs in to
  Proton's servers and decrypts your mail on your device.
- A mail with a layout, such as a ticket or a newsletter, looks the way its
  sender designed it, on a white sheet. Any other HTML mail is shown as text
  with links and pictures. A link shows its real address before it opens.
- Hold a picture to see it as large as the screen, for example the QR code of a
  ticket.
- Pictures that lie on a web server are loaded when you open the message, so the
  sender can find out that you opened it. Pictures of 1 or 2 pixels, which
  only serve that purpose, are not shown; they are not loaded either when the
  mail states their size.
- A mail you read fills most of the screen.
  One row at the top holds the name, the time and the keys.
  You tap the name to see the "From" and "To" lines.
- Photos, PDF and text files are shown below the message; tap one to see all of
  it and zoom in. Large ones wait until you press "Open". Any file can be saved.
- Without a connection you can read all mail that is in your lists, with its
  files. The app downloads it as soon as a list is loaded, also over mobile
  data. Pictures on a web server are only there if you opened the mail before.
- You can also archive, delete, undo and send without a connection. These
  changes wait, and the app makes them in the same order once you are online.
  Press "Show" above the list to see or cancel them. On Android this also works
  while the app is closed; on Linux the app has to be open.
- Swipe a message right to archive it, left to delete it. To do this with many
  at once, tick their boxes or "Select all" (all messages loaded so far).
  "Undo" shows for 8 seconds.
- Deleted mail goes to the trash of your mail provider, archived mail to "All
  Mail" (Gmail) or "Archive" (Proton). The app shows neither; use webmail to
  get something back later.
- Mail is plain text when sent. There are no drafts, search or notifications.
- Passwords and tokens are kept in the system keyring on Linux and in the
  Android keystore. Downloaded mail is not encrypted: it lies in
  `~/.local/share/mail-client` on Linux, readable only for you, and in the
  app's private folder on Android. Removing an account deletes its mail there.
  The app talks only to your mail provider and to the web
  servers that hold the pictures of a message.

This is not an official Proton or Google app. Proton has no public API for
mail clients, so a change on their side can break the Proton part.

## Try it

<https://kuhy.duckdns.org/apps/mail-client/> runs the app on a made-up mailbox in
your browser. A web page cannot talk to mail servers, so real accounts need the
Linux or Android app.

## Install

You need [Flutter](https://docs.flutter.dev/get-started/install) 3.50.3, and
on Linux `secret-tool` (package `libsecret` or `libsecret-tools`). The first
Linux build downloads PDFium, which draws PDF files.

```bash
flutter build linux --release   # build/linux/x64/release/bundle/mail_client
flutter build apk --release     # build/app/outputs/flutter-apk/app-release.apk
dart build cli -t bin/mail.dart -o build/cli   # build/cli/bundle/bin/mail
```

## Add an account

Press "Add account" and pick the kind.

- **Gmail:** turn on 2-step verification, make an app password at
  <https://myaccount.google.com/apppasswords>, and paste it. Your normal
  password does not work.
- **Proton:** use your normal address and password. The app asks for the code
  from your authenticator app when you have one. Security keys are not
  supported.

To set up several accounts at once, on the PC and on the phone, connect the
phone by USB with USB debugging on, install the app there, and run:

```bash
mail-client setup --phone me@gmail.com me@proton.me
```

It opens the pages it needs in your browser, asks for each password, and asks
again after a typo. Leave out `--phone` to set up only the PC. This is also the
way to add a Proton account to a phone without a browser, because Proton may
want you to solve a puzzle on a web page. The accounts reach the phone through
`adb`, and other apps cannot send any or read them.

If your address is at your own domain, say who runs it: `gmail:me@firm.com` or
`proton:me@firm.com`.

There is also a script that does more of it for you:

```bash
scripts/mail_setup.py --phone me@gmail.com me@proton.me
```

It takes each Gmail app password as soon as you mark it on Google's page (on X11
with `xclip`; otherwise you paste it). At the end every account sends one mail to
itself and reads it, so you know that it works. `--help` lists the rest.

## Command line

The command prints JSON, so scripts and language models can use it. Errors go
to stderr, and the exit code is 0 only when it worked. It shares its accounts
with the Linux app.

```bash
mail-client setup me@gmail.com me@proton.me   # asks for the passwords
mail-client list --unread
mail-client read --account me@gmail.com inbox:123
echo "See you there." | mail-client send --account me@gmail.com \
    --to ann@example.com --subject Lunch
echo "Yes!" | mail-client send --account me@gmail.com --reply-to inbox:123
echo "Here." | mail-client send --account me@gmail.com \
    --to ann@example.com --subject Photos --attach a.jpg --attach b.jpg
mail-client save --account me@gmail.com --dir ~/Downloads inbox:123
mail-client archive --account me@gmail.com inbox:123 inbox:124
mail-client delete --account me@gmail.com inbox:125
mail-client restore --account me@gmail.com trash:7
```

`send`, `archive` and `delete` act at once, without asking. The last two print
the new ids of the messages; `restore` puts those back in the inbox.
Proton ids can start with a dash. Put `--` before the id then:
`mail-client read --account me@proton.me -- -aB3=`.

## Development

`tool/check.sh` runs everything a change has to pass: format, analysis, tests
and 100 % line coverage. The tests also need `coverage` (Python) and Go. Go is
for `tool/mailsim`, a local mail server that speaks IMAP, SMTP and Proton's
API. Its `go.sum` is not in the repository because it is large and generated.

To try the app without a real account, build the simulator, start
`dart run tool/demo.dart`, and in another terminal run
`MAIL_CLIENT_PROFILE=demo flutter run -d linux`.

```bash
(cd tool/mailsim && GOFLAGS=-mod=mod go build -o ../../build/mailsim .)
```

`CLAUDE.md` describes how the code is laid out.

## License

MIT, see [LICENSE](LICENSE).
