#!/usr/bin/python3
PASSWORDS = {'finance': 'ac9e746022174172959ca2bd', 'warehouse': 'b91529eb9f9e0d2b0e5aca88', 'support': '56ae67e49a36223b4dd0990e'}
import imaplib
import secrets
import smtplib
import sys
import time

# Seed check, run on mail-1: it takes mail for each team's address over SMTP and the team reads it over IMAP with its own
# password. Prints "ok", or what failed.
MAIL_HOST = "127.0.0.1"


def main():
    tokens = {box: "seed" + secrets.token_hex(6) for box in PASSWORDS}
    conn = smtplib.SMTP(MAIL_HOST, 25, timeout=30)
    for box, token in tokens.items():
        msg = "From: seed@storefront.example.net\r\nTo: %s@shop.test\r\nSubject: Welcome %s\r\n\r\n%s\r\n" % (box, box, token)
        conn.sendmail("seed@storefront.example.net", ["%s@shop.test" % box], msg.encode())
    conn.quit()
    left = dict(tokens)
    until = time.time() + 60
    while left and time.time() < until:
        for box in list(left):
            imap = imaplib.IMAP4(MAIL_HOST, 143, timeout=15)
            imap.login(box, PASSWORDS[box])
            imap.select("INBOX", readonly=True)
            typ, data = imap.search(None, "BODY", left[box])
            imap.logout()
            if typ == "OK" and data and data[0].split():
                del left[box]
        time.sleep(2)
    if left:
        print("not delivered to " + ",".join(sorted(left)))
        return 1
    imap = imaplib.IMAP4(MAIL_HOST, 143, timeout=15)
    try:
        imap.login("finance", "not-the-password")
        print("a wrong password logs in")
        return 1
    except imaplib.IMAP4.error:
        pass
    print("ok")
    return 0


sys.exit(main())
