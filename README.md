# mail-client

A small mail client for Gmail and Proton Mail, on Linux and Android. All
accounts share one inbox. You can read mail, reply, write new mail, send and
save files, star, archive and delete mail. The command line can do most of this
too.

## What it does and does not do

- Gmail works over IMAP and SMTP with an app password.
- Proton Mail works directly, without Proton Bridge: the app signs in to
  Proton's servers and decrypts your mail on your device.
- A mail with a layout, such as a ticket or a newsletter, looks the way its
  sender designed it, on a white sheet. Any other HTML mail is shown as text
  with links and pictures. A link shows its real address before it opens.
- Hold a picture to see it as large as the screen, for example the QR code of a
  ticket.
- Pictures that lie on a web server are downloaded with the message, whether you
  open it or not. So the sender can find out that your address is in use, and
  your IP address, but not whether you read the mail. Pictures of 1 or 2 pixels,
  which only serve to watch you, are not shown; they are not loaded either when
  the mail states their size.
- A mail you read fills most of the screen.
  One row at the top holds the name, the time and the keys.
  You tap the name to see the "From" and "To" lines.
- Photos, PDF and text files are shown below the message; tap one to see all of
  it and zoom in. Large ones wait until you press "Open". Any file can be saved.
- All mail in your inbox and in "Sent" is downloaded in the background, with its
  files and pictures. So it opens at once, also without a connection. The newest
  60 messages of each account come over any network. Older ones need a network
  that is not metered and 2 GB of free space, and at most 1 GB of them comes per
  account and day, because Gmail locks accounts that download too much. A big
  mailbox can take some days.
- This goes on while the app is closed: about every 30 minutes on Android, and
  on Linux whenever `mail-client sync` runs (see "Command line").
- You can also archive, delete, undo and send without a connection. These
  changes wait, and the app makes them in the same order once you are online.
  Press "Show" above the list to see or cancel them. This also works while the
  app is closed, on Linux with `mail-client sync`.
- Swipe a message right to archive it, left to delete it. To do this with many
  at once, tick their boxes or "Select all" (all messages loaded so far).
  "Undo" shows for 8 seconds.
- The menu shows "Inbox", "Starred", "Sent", "Archive", "Spam" and "Trash", for
  all accounts together or for one. Other labels and folders are not shown.
- Press the star of a message to find it under "Starred", also in webmail. Mail
  in "Spam" and "Trash" has no star here.
- Deleted mail goes to the trash of your mail provider, archived mail to "All
  Mail" (Gmail) or "Archive" (Proton). From "Archive", "Spam" and "Trash" you
  can move it back to the inbox. "Spam" shows no pictures from the web.
- Mail is plain text when sent. There are no drafts, search or notifications.
- Press the sparkles beside the subject to have Claude read the mail, its files
  and its pictures. It says whether you have to do something, what, and until
  when, in English. It can take a minute, and you can read other mail meanwhile.
  See "Claude" below.
- Passwords and tokens are kept in the system keyring on Linux and in the
  Android keystore. Downloaded mail is not encrypted: it lies in
  `~/.local/share/mail-client` on Linux, readable only for you, and in the
  app's private folder on Android. Removing an account deletes its mail there.
  The app talks only to your mail provider and to the web
  servers that hold the pictures of a message. Only when you press the sparkles,
  that one mail also goes to Anthropic, through your own Claude.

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

## Claude

The app uses the Claude you already have, with your Claude plan and without an
API key:

- On Linux it runs Claude Code (`claude`). Install it and sign in once.
- On Android it asks the app "Claude" of the same author (claude-phone, not
  public yet; Anthropic's own app does not work for this). Without it the
  button only says that it is missing.

Claude reads PDF, pictures, text, and the words in Word, Excel, PowerPoint and
OpenDocument files. The answer names what it could not read, such as ZIP files.
It can open only the files of that mail and nothing else on your device, and it
cannot use the web, because a stranger's mail could try to give it orders. It
never changes or sends anything. The answer is not saved: it is gone when you
close it or the app.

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
mail-client sync
```

`send`, `archive` and `delete` act at once, without asking. The last two print
the new ids of the messages; `restore` puts those back in the inbox.
Proton ids can start with a dash. Put `--` before the id then:
`mail-client read --account me@proton.me -- -aB3=`.

`sync` makes the changes that wait for a connection and downloads new and old
mail for the app. It prints how many messages each account has and how many of
them are on this PC. It stops when you open the app, which does the same.
`scripts/deploy.sh pc` installs the app, the command and a systemd timer that
runs `sync` every 15 minutes, unless your keyring is locked. To stop that:
`systemctl --user disable --now mail-client-sync.timer`.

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
