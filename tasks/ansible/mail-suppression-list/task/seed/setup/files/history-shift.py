#!/usr/bin/python3
"""Moves each day of the seeded history back to its date. The seed sends the days one after another and marks, before
each, the sizes of the mail log and the bounces mailbox; every time stamp written in a day's part of either file moves
back by that day's distance, so the files read as a few weeks of mail. Run as root on relay-1 with Postfix stopped."""

import calendar
import datetime as dt
import json
import os
import re
import sys

MARKS = "/root/history-marks"
HISTORY = "/root/history.json"
FILES = ("/var/log/mail.log", "/var/mail/bounces")
MONTHS = [calendar.month_abbr[n] for n in range(1, 13)]
DAYS = list(calendar.day_abbr)
UTC = dt.timezone.utc

SYSLOG = re.compile(r"(?m)^(%s) ([ 0-3]\d) (\d\d):(\d\d):(\d\d)" % "|".join(MONTHS))
ISO = re.compile(r"(?m)^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)")
FROM_LINE = re.compile(
    r"(?m)^(From \S+ +)(%s) (%s) ([ \d]\d) (\d\d):(\d\d):(\d\d) (\d{4})$" % ("|".join(DAYS), "|".join(MONTHS))
)
RFC = re.compile(
    r"\b(%s), ( ?\d{1,2}) (%s) (\d{4}) (\d\d):(\d\d):(\d\d) ([+-]\d{4})" % ("|".join(DAYS), "|".join(MONTHS))
)
STAMP_ID = re.compile(r"<(\d{14})\.([0-9A-Za-z]+@)")


def day_field(day, like):
    """The day of the month written the way the original wrote it: space-padded, zero-padded or bare."""
    if like.startswith(" "):
        return "%2d" % day
    if len(like) == 2:
        return "%02d" % day
    return str(day)


def shift_text(text, back, year):
    def syslog(m):
        when = dt.datetime(year, MONTHS.index(m[1]) + 1, int(m[2]), int(m[3]), int(m[4]), int(m[5])) - back
        return "%s %s %s" % (MONTHS[when.month - 1], day_field(when.day, m[2]), when.strftime("%H:%M:%S"))

    def iso(m):
        when = dt.datetime(*(int(m[i]) for i in range(1, 7))) - back
        return when.strftime("%Y-%m-%dT%H:%M:%S")

    def from_line(m):
        when = dt.datetime(int(m[8]), MONTHS.index(m[3]) + 1, int(m[4]), int(m[5]), int(m[6]), int(m[7])) - back
        return "%s%s %s %s %s %d" % (
            m[1],
            DAYS[when.weekday()],
            MONTHS[when.month - 1],
            day_field(when.day, m[4]),
            when.strftime("%H:%M:%S"),
            when.year,
        )

    def rfc(m):
        when = dt.datetime(int(m[4]), MONTHS.index(m[3]) + 1, int(m[2]), int(m[5]), int(m[6]), int(m[7])) - back
        return "%s, %s %s %d %s %s" % (
            DAYS[when.weekday()],
            day_field(when.day, m[2]),
            MONTHS[when.month - 1],
            when.year,
            when.strftime("%H:%M:%S"),
            m[8],
        )

    def stamp_id(m):
        when = dt.datetime.strptime(m[1], "%Y%m%d%H%M%S") - back
        return "<%s.%s" % (when.strftime("%Y%m%d%H%M%S"), m[2])

    for pattern, fix in ((SYSLOG, syslog), (ISO, iso), (FROM_LINE, from_line), (RFC, rfc), (STAMP_ID, stamp_id)):
        text = pattern.sub(fix, text)
    return text


def main():
    with open(HISTORY, encoding="utf-8") as fh:
        batches = json.load(fh)["batches"]
    marks = []
    with open(MARKS, encoding="utf-8") as fh:
        for line in fh:
            label, epoch, *sizes = line.split()
            marks.append((label, int(epoch), [int(s) for s in sizes]))
    if len(marks) != len(batches) + 1 or marks[-1][0] != "end":
        sys.exit("history-shift: %d marks for %d days" % (len(marks), len(batches)))
    today = dt.datetime.fromtimestamp(marks[-1][1], UTC).replace(hour=0, minute=0, second=0, microsecond=0, tzinfo=None)
    backs = []
    for (label, epoch, _), day in zip(marks, batches):
        hour, minute = (int(x) for x in day["at"].split(":"))
        target = today - dt.timedelta(days=day["days"]) + dt.timedelta(hours=hour, minutes=minute)
        started = dt.datetime.fromtimestamp(epoch, UTC).replace(tzinfo=None)
        backs.append(dt.timedelta(seconds=int((started - target).total_seconds())))
    year = today.year
    for n, path in enumerate(FILES):
        with open(path, "rb") as fh:
            data = fh.read()
        cuts = [m[2][n] for m in marks]
        if cuts != sorted(cuts) or cuts[-1] > len(data):
            sys.exit("history-shift: the marks of %s are out of order" % path)
        # What Postfix wrote before the first day (its install and first start) goes with the first day.
        parts = [
            shift_text(data[: cuts[0]].decode("utf-8", "surrogateescape"), backs[0], year).encode(
                "utf-8", "surrogateescape"
            )
        ]
        for k, back in enumerate(backs):
            piece = data[cuts[k] : cuts[k + 1]].decode("utf-8", "surrogateescape")
            parts.append(shift_text(piece, back, year).encode("utf-8", "surrogateescape"))
        parts.append(data[cuts[-1] :])
        st = os.stat(path)
        tmp = path + ".shift"
        with open(tmp, "wb") as fh:
            fh.write(b"".join(parts))
        os.chown(tmp, st.st_uid, st.st_gid)
        os.chmod(tmp, st.st_mode & 0o7777)
        os.utime(tmp, ns=(st.st_atime_ns, st.st_mtime_ns))
        os.replace(tmp, path)
    print(" ".join(str(int(b.total_seconds())) for b in backs))


if __name__ == "__main__":
    main()
