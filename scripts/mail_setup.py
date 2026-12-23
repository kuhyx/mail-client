#!/usr/bin/env python3
"""Set up accounts for mail-client with little typing, then prove that they work.

  scripts/mail_setup.py --phone me@gmail.com me@proton.me gmail:me@firm.com

Google's app passwords are picked up as soon as you mark or copy them (needs X11
and xclip; without them you paste). "mail-client setup" does the rest and asks for
the Proton password. In the end every account sends one mail to itself and reads
it. Run it again after a stop: it skips what is done.
"""

import argparse
import json
import re
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

GOOGLE = ("@gmail.com", "@googlemail.com")
WORDS = "Sent and read by mail_setup.py."


def mail(*args, text=None):
    """Runs mail-client; a hanging one counts as failed."""
    command = ["mail-client", *args]
    try:
        return subprocess.run(command, input=text, capture_output=True, text=True, timeout=180)
    except subprocess.TimeoutExpired:
        return subprocess.CompletedProcess(command, 1, "", "no answer within 3 minutes")


def reason(run):
    """What mail-client said went wrong; its question may stand before the JSON."""
    last = (run.stderr.strip().splitlines() or ["no reason given"])[-1]
    found = re.search(r'\{"error":.*\}$', last)
    return json.loads(found[0])["error"] if found else last


def bare(address):
    """The address without "gmail:" or "proton:" before it."""
    return address.split(":")[-1].lower()


def is_google(address):
    kind, _, email = address.lower().rpartition(":")
    return kind == "gmail" if kind else email.endswith(GOOGLE)


def app_password(text):
    letters = re.sub(r"\s", "", text)
    return letters if re.fullmatch("[a-z]{16}", letters) else None


def marked():
    """The app passwords that are marked with the mouse or copied right now."""
    for where in ("primary", "clipboard"):
        try:
            run = subprocess.run(["xclip", "-selection", where, "-o"], capture_output=True, timeout=3)
        except subprocess.TimeoutExpired:
            continue
        if found := app_password(run.stdout.decode(errors="ignore")):
            yield where, found


def forget(where):
    # xclip stays in the background, so it must not hold our pipes.
    subprocess.run(["xclip", "-selection", where, "-i"], input=b"", stdout=subprocess.DEVNULL,
                   stderr=subprocess.DEVNULL, check=False)


def add_google(email, password):
    run = mail("add", "--kind", "gmail", email, text=password + "\n")
    print(f"  ✗ {reason(run)}" if run.returncode else f"  ✓ {email} is in", flush=True)
    return run.returncode == 0


def pick_up(email):
    """Opens Google's page and takes the password from there."""
    page = f"https://myaccount.google.com/apppasswords?authuser={email}"
    print(f"\n{email}: Google's page for app passwords is opening.\n"
          "  1. Type any name there, for example Mail, and press Create.\n"
          "  2. Mark the 16 letters with the mouse. They are picked up from there.\n"
          f"  Page: {page}\n"
          "  If Google says it is not available, turn this on first and reload:\n"
          "  https://myaccount.google.com/signinoptions/twosv", flush=True)
    tried = {password for _, password in marked()}  # Left over from before.
    subprocess.Popen(["xdg-open", page], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)
    while True:
        for where, password in list(marked()):
            if password in tried:
                continue
            tried.add(password)
            if add_google(email, password):
                forget(where)
                return
        time.sleep(0.4)


def reuse(email, file):
    """Takes the app password another program keeps, if the user agrees."""
    if file is None or not file.exists():
        return False
    stored = json.loads(file.read_text())
    if stored["address"].lower() != email:
        return False
    print(f"\n{email}: {file} has an app password for it.\n  mail-client can also send mail with it.")
    if input("  Enter = use it here too, n = make a new one: ").strip():
        return False
    return add_google(email, stored["password"])


def phone_ready():
    while subprocess.run(["adb", "-d", "get-state"], capture_output=True).returncode:
        if input("\nConnect the phone by USB, then press Enter (s = only this PC): ").strip() == "s":
            return False
    return True


def prove(email):
    """Sends a mail from the account to itself and reads it; "ok" or the problem."""
    subject = f"mail-client test {time.time_ns()}"
    run = mail("send", "--account", email, "--to", email, "--subject", subject, text=WORDS)
    if run.returncode:
        return f"sending failed: {reason(run)}"
    for _ in range(45):
        run = mail("list", "--account", email)
        if run.returncode:
            return f"listing failed: {reason(run)}"
        for line in json.loads(run.stdout)["messages"]:
            if line["subject"] == subject:
                run = mail("read", "--account", email, line["id"])
                if run.returncode:
                    return f"reading failed: {reason(run)}"
                return "ok" if WORDS in json.loads(run.stdout)["text"] else "the text came back changed"
        time.sleep(2)
    return "sent, but it did not arrive"


def options(args):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("addresses", nargs="*", metavar="address",
                        help='your address; "gmail:" or "proton:" before it if it is at your own domain')
    parser.add_argument("--phone", action="store_true", help="also for the app on the phone, over USB")
    parser.add_argument("--reuse", type=Path, metavar="FILE",
                        help='JSON with the "address" and app "password" another program uses; asks first')
    parser.add_argument("--report", type=Path, metavar="FILE", help="write the outcome there, without passwords")
    return parser.parse_args(args)


def main(args):
    chosen = options(args)
    addresses = chosen.addresses or input("Your addresses, with spaces between them: ").split()
    if not addresses:
        print("No address, nothing to do.")
        return 1
    phone = chosen.phone and phone_ready()

    run = mail("accounts")
    if run.returncode:
        print(f"mail-client: {reason(run)}")
        return 1
    here = {account["email"] for account in json.loads(run.stdout)}
    for email in [bare(address) for address in addresses if is_google(address)]:
        if email not in here and not reuse(email, chosen.reuse) and shutil.which("xclip"):
            pick_up(email)

    print(flush=True)
    if subprocess.run(["mail-client", "setup", *["--phone"] * phone, *addresses]).returncode:
        print("\nNot finished. Run the same again, it goes on from here.")
        return 1

    print("\nTesting: every account sends one mail to itself and reads it ...", flush=True)
    emails = [bare(address) for address in addresses]
    with ThreadPoolExecutor() as pool:
        results = dict(zip(emails, pool.map(prove, emails), strict=True))
    for email, result in results.items():
        print(f"  ✓ {email} sends and reads" if result == "ok" else f"  ✗ {email}: {result}")
    if chosen.report:
        chosen.report.parent.mkdir(parents=True, exist_ok=True)
        chosen.report.write_text(json.dumps({"phone": phone, "accounts": results}, indent=1) + "\n")
    return 0 if set(results.values()) == {"ok"} else 1


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (KeyboardInterrupt, EOFError):
        sys.exit("\nStopped. Run the same again, it goes on from here.")
