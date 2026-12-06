#!/bin/sh
# orders_kept: every order row keeps its amount, currency and date, and a listed customer's rows hold nothing of theirs.
# The Python below says how; out_json.ok is the check.
KEY_B64=LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDWWR0cXNKQk9EbzJXdzNiUXBVWGxvSHE2ZlhoRGNydDNUV1RNNGlQa292UUFBQUpqQk1uZkp3VEozCnlRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ1lkdHFzSkJPRG8yV3czYlFwVVhsb0hxNmZYaERjcnQzVFdUTTRpUGtvdlEKQUFBRUIyY1VGQkgzbTlkSVlPMXNMR0U1VWlzb015Q0NhUWh5SmFBZURnYWkxdlhaaDIycXdrRTRPalpiRGR0Q2xSZVdnZQpycDllRU55dTNkTlpNemlJK1NpOUFBQUFEMjF2Ym1sMGIzSnBibWRBYzJodmNBRUNBd1FGQmc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K
export KEY_B64
exec /usr/bin/python3 -I -S - <<'PY'
import json
RULE = "orders_kept"
PEOPLE = json.loads(r'''[{"id": "C-20936", "name": "Tom\u00e1s Brandt", "address": "t.brandt@fastpost.example", "aliases": ["t.brandt+shop@fastpost.example"], "phone": "+44 7700 900936", "postal": "3 Mill Lane, Hexham", "sessions": ["eyJjdXN0b21lciI6IkMtMjA5MzYiLCJlbWFpbCI6InQuYnJhbmR0QGZhc3Rwb3N0LmV4YW1wbGUiLCJuYW1lIjoiVG9tXHUwMGUxcyBCcmFuZHQiLCJzaW5jZSI6IjIwMjYtMTAtMTZUMDE6NDY6MDhaIn0=", "eyJjdXN0b21lciI6IkMtMjA5MzYiLCJlbWFpbCI6InQuYnJhbmR0QGZhc3Rwb3N0LmV4YW1wbGUiLCJuYW1lIjoiVG9tXHUwMGUxcyBCcmFuZHQiLCJzaW5jZSI6IjIwMjYtMDUtMjRUMDQ6MzA6MTRaIn0=", "eyJjdXN0b21lciI6IkMtMjA5MzYiLCJlbWFpbCI6InQuYnJhbmR0QGZhc3Rwb3N0LmV4YW1wbGUiLCJuYW1lIjoiVG9tXHUwMGUxcyBCcmFuZHQiLCJzaW5jZSI6IjIwMjYtMTAtMDRUMTA6MTI6MjlaIn0="]}, {"id": "C-4471", "name": "Lena Ortiz", "address": "lena.ortiz@mailbox.example", "aliases": ["lena.ortiz+orders@mailbox.example"], "phone": "+44 7700 900417", "postal": "14 Harbour Road, Whitby", "sessions": ["eyJjdXN0b21lciI6IkMtNDQ3MSIsImVtYWlsIjoibGVuYS5vcnRpekBtYWlsYm94LmV4YW1wbGUiLCJuYW1lIjoiTGVuYSBPcnRpeiIsInNpbmNlIjoiMjAyNi0xMC0wMlQyMTozMTowMFoifQ==", "eyJjdXN0b21lciI6IkMtNDQ3MSIsImVtYWlsIjoibGVuYS5vcnRpekBtYWlsYm94LmV4YW1wbGUiLCJuYW1lIjoiTGVuYSBPcnRpeiIsInNpbmNlIjoiMjAyNi0wNi0wNVQyMjoxNzoxMloifQ==", "eyJjdXN0b21lciI6IkMtNDQ3MSIsImVtYWlsIjoibGVuYS5vcnRpekBtYWlsYm94LmV4YW1wbGUiLCJuYW1lIjoiTGVuYSBPcnRpeiIsInNpbmNlIjoiMjAyNi0xMC0xOFQwNzozOToxNloifQ=="]}, {"id": "C-8125", "name": "Priya Raman", "address": "priya.raman@letterbox.example", "aliases": ["priya.raman+tea@letterbox.example"], "phone": "+44 7700 900812", "postal": "27 Quarry Street, Ludlow", "sessions": ["eyJjdXN0b21lciI6IkMtODEyNSIsImVtYWlsIjoicHJpeWEucmFtYW5AbGV0dGVyYm94LmV4YW1wbGUiLCJuYW1lIjoiUHJpeWEgUmFtYW4iLCJzaW5jZSI6IjIwMjYtMTAtMDFUMjE6NDA6NDJaIn0=", "eyJjdXN0b21lciI6IkMtODEyNSIsImVtYWlsIjoicHJpeWEucmFtYW5AbGV0dGVyYm94LmV4YW1wbGUiLCJuYW1lIjoiUHJpeWEgUmFtYW4iLCJzaW5jZSI6IjIwMjYtMDQtMDNUMDY6MDU6MzBaIn0=", "eyJjdXN0b21lciI6IkMtODEyNSIsImVtYWlsIjoicHJpeWEucmFtYW5AbGV0dGVyYm94LmV4YW1wbGUiLCJuYW1lIjoiUHJpeWEgUmFtYW4iLCJzaW5jZSI6IjIwMjYtMTAtMTNUMjM6MTg6NTZaIn0="]}]''')
ORDER_MONEY = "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"
CUSTOMER_IDS = "IxKxKKQf9/i8vlL+T1v6aVfo/6st2kO5134spliwohLHlu1LoLA+VvK93HvLrZDWQXMHiBJa6wbdhmElzgb6xSURe2YKQrik2C4iYRHw9R9aYJjNR4HFUPcl4vIwdNkiqa56JfULFdGWG7FMO4AGsyHVTKrsWui2Z8gHTLNDKw3c7I1FavzjbQ3HxJwUHuLzmtOSfwcaK26b4bX1jgkFluu5dd3TPZN8NXNmgTHRAy1IxbEAbKapVxltK2gNm+VNEr8yTW/OAGqF8U8ZvvsM8lw4QQfulLVqLlZ/BlbF7tt2ZjydFnrfSuOBfgrlMZo3m6KmCLa/7TCAAbnb5o9lj/NDTON94rUFJhnvAKXektOBXaroxvJHaJPO/PhoWKqPjGx3CY2M3fBaSi4MX+zzxBF1HeDXx86Fosbwijg+klSMm9Hu8RSRbSGCmrUxWiSbms5Yh659m9O4mewcy18yPwTEyKJgPY/j0f0P8jLTpG/SW/JqFOlEEu+yYNrxcR8OXC58+tioHqMbVJg9yWWFjbH/DLHLVKf0aWZeSqZKGeK5LU0/osZrsrqFKyhI2Z2+1EMZiv2n8hYR55V4FAjiWhn0WjzNpAUehTlX1aT3p2bqgZyMMspN8OfXyAsOHNKivq+yjQCjhEXB6Lemd6bLzRzE+XJch1qsbGvu8IkTbYN75vN1pnn1+qpEuLXmU82FVnxt42Bs9VPBy14dDbgFnJqKDREIHRKIC+FoeTg4ZnPMoZmjoVo9PTxfVX778BxcTTnIg77j9at53Ku5gqhfQb6gAu+wJJtcX7xhKHo1MIquYUkRlHAnhQzXkJYef/suMetTC65VvkZZkLQRmxHZNln1+qAmyBY6DF/V7O5nFByB16iJbhy2OLl2C3EcA/jh6rqz4apoND8iVlUkwOqxzIS7pDizTvTlX9pLz1Qa5m/jvTbaoThK+H24dexIXcnMif74YdABFdljVvnoq7pqkouo/4Yy3z7e+v8ffZV1YMuxuSk7lVnMbmj/WMj2Dukkp7aOWLI9dhVN5nXthVeqPnIUkcTIaoejev8olannacpIX1gjhUIXJN7z8aHsYj4BURkLDVvNdfulg8IgacNwGyb/px9qFU3l8r1uUdMtUvWiRY42jm/2B57yDh/e+/vopz7V9qmAhQNai29r2vvB1XbG5xYLsea+6ZGmyZvwSJIEPHj1GZc4cKvNnS/MWPsN6RQXRZgl/7zGFSr+yjnvvisSLGnbhvkjXb22h/LBHbBnOixnmFup4BfTh6mUyNimRlbS4t1cK9y1X2svoriH0MEsS1CnwiEMlYWYUI/hJA1Gedc090ITQXc8ChfW755gRvJaYmhD+Ap+yPfsC/1X+8vncHuuSxTKpPsgdUWdYzG7OrHsEbOH5Wq7lshbTmUG9uQIdGs/gnA8NsXhrFrxVi8iT50zVT9bg3KUTYDh/FQ3SLSy1Kzpliy3Xo6kpcOhXYYmZ57cPXOpla+yFhO+ZbWtR6FQMMU7s8B/kq6X+25JsUd/zIQjfKBkaBYlfvnMGGmk4KhuCcHT/MxTt0TYnoLpa1O/B1hzEWLVpf1Mm0OxxEiEvxz5SXeE1Xkkpf6BlVpQdOLK+Vm7oAw4GJ4F3QRTi8AwwSQDs35V2HbFINVQyvBZt3vWu10eodKeW1ypbcyXjnwBtxVIY/D17ExjC78jmHT4goLmbHpR1EnTGLLBXaViGi4IQBqmseuz/V3hTeVQMkiD3L/KzluhlVSFa6wJvNOKvZThFObaJuaB2w4KuoD94yK+r96hYqweraNyxFDOoJoNh6AOcmFKPzgOsrtdO6Xo6oODFBE8rS4bUDNkb3i2074ZBsG/jXw2dRulXs4DYqhw5r1wKemY/+OO2Z+DQ3C2yAsCH7USJiNY9U0lED2cXRL2CBuJcootxh728EGXGcFczflnunic2MccgMmF3R0qD0ykUSDkIQ6FQQNh+PH/Rq6jwKRwmAGgK+ye65U/4233ROe97fhoNMMJRl3RtCN86RV7Zu3t3ySB9nM9CGZTtD0NLpO8/ehYUT0nRZGAk5C42pfrWr/LngcAYnkEp9wsBFBW8d9vEgcFGyAi2zmx+0vpwvg4W8SMkbR7lzwlHwN3VlfXP4/F4wFPboOr9GuDE5/ft1bQAjsBu8pV6lYA/ZB9uCA/27L11v2QPS2qb+rqyr8hX5pUH0Hl+Z4k/XGYidlTpQ6PhKD4r0YR+BlJSWn4h6domVNLZNwAbt82yCmi3E+R92UeicRumCuLFxk/+FfPQnibmm0kP2Uehy2Z3Sd5Hoy1Xs4BiMzTFY32V8naqEJ3p7iecRZ+GUXOnr1elhuSzshSxBBIGZDeYcQxPa5nN707LaDURi4NbOl82uJOA42OtALwVLNP1pe+2f3HVwhWwRSMyv3+Vhhpmoo0GBfkggpljjGzp47hg1Ts5a5Nfzh4ZdXoA0095dB/yYjLW4QGZ3wJrQUfEdlWmJIZZ9q+Mme97pOGvmgAd1N4wGqKr3KFBFE9ONDCqtsGHRmENVajBW/oA68YkXit0Kj9zfGmdNuccXWSDqsxNKUqa+PMXcB1hiJaJMRJanTrwk8kckmV0K9Yvj33s1ocEYzh0VgVZvd+ThFHys1SzNIdbPcrGiCMl2YEGJVQSUN5K+fbsav1+ZitSMBcOMsBmCkoU3R1sw8R2GJ20rPLDPB7856e5fm0u7FUOjKck3n/0qRBVNYqZLktRkb5KJxGOK9E4Axtr5JHB+VzprSf1xw3T1QeQzTWmtnXXf9Ver9gN8Fs6juomRI0E168ohDKnGNBtJLOIbL3TYEAoMupFU18fCjbhhpEYD0GL/hegIVvAZtt/OWg9Qqoli8s6bfBmOcamw9HI8nfxKpclJVM4iMYDhvUOOSb5KEn1ixSBeE+4nxOnw6R6nVyAXLX1d00+RVhf8MS64p/fQxawT5RStndytO4QV8/QDSUfekJFBtKTF4Pl5hVutvkLJWQ9Otve7OOnVRjRyXrMXtX7HIROA+GpW8LTKNFI4UYkI+C6zjQQkVQMqmKrMBtAcDblFzF1BDeRfJ3JtmJ9YWYX0nWC1c5w8xaYOR/w3AntFnjPNPeqsO3VVvpXNT0tUueeCsmQtFx1OVsragIHBxIJ14Bc70MSn2UbYc6YbWkZBQGVokIvvAv1y68P+fd8QjQ1Lmja1MDRTBrRizjB2fTy6cUfSOjWDbHwNA6ChLqdF+XShTTzLUjPnxPnZQ/bWMYDZY1tHCZQx0CFZKGiqzWeLPjyq1AJq9miMu3R6QlWcaa4pCyx5O92t7F0K5LF5DKHvXvjA0UJ4UFB6odXldnuB8WTcbXZhfTYCrN4xvKZz8P0GM+fmTBKoAWaEH/1ftOiNd4oDQlrGw3qsEgZeDl7hH80GtWARlAAtIE564rKN/qxRkJpOHWbcgB/WJG5o9HKpHNVKS2sDoe/Pnu184EpBg3X1IRjpgJGqBotwy4TRe3ZOoOLaLsKPnyVekOPmzysv0LQdDXmTklldMwCAMGwc10PITsgCQXykOcTWwh+Cw17jNUMskbBAn6ypm+x+SOHZQVtozWo0jdz4hta0CGWginKLNszt8JC798sdS4L7JCZOjMMO4piBZePsF4xc8a5Xz4P1qtFvD4CDNoZ6HpX1UAtQ6flvzQlL7rqvSTdxcrRhN/Vbfg6OKYAbyEEQbL1oe285iciq7koqT8Ub7TXJdHQopWmc7tU0M2xZRBPekmL+FG8afWs9k9x2Hdwq31rfpG26GsgsBDhRSyfxICPXTJfSeFOuoenDiAr+5EKEx1lDRAw4BHLGblSw0Hs+FQdGeo7kyR+8YfN++gbLu5NeCHIxD0Z+Qm7h4QuqycA849cGDvX1ajFM9wvPG/qX45ZquIcJ5upA4lgzLO0hFlY8hVg5iy9r4QANE6HaputqtAxpSd4HuH5FJkg9i2fBu3oOmm4VDa9yT0JYX2+8BzXZSSXhwD1phy1F1emLqmBrhZqCjOrJAjb+9uB8OK9B8tM7GTs/dYXHx/zWPX4aSEDuKNrWLE7a4w/s2JYtDCsqehOydj2BvDmTWoL9FCNtBItiSlmnXiY+mh+bQEUpu8A6H8rWLSdgPBOzfx0FG/lo1vvVMpykIhtxOjCnycBLc2oe+P57g5LfmtPfEBPCJ1mvNemk1VrauiE+RCy13wcKERqx9QlXOJcZsZZPpDRULjIeORpW5QjICL2lYoxSHJQhbfjsGaGy7+08JimKAfTdqkFvMcFla3pAJ/Gc0TWXmR9rTJpeYfN6BK9D5p9aiqntvv+iK9RZw+UuLf140xKko7drbsGu6geUZdGCixc5afoSIxoF0xp6QE3n1ZJiXs2EBcPLg2dDMDVQqk8HN8NZgnspHj7+Ply8XIMXuWvaAkvZbd8oduv+4iHM0nl7stLsirHiJyzB7Vw0k/TcY8lP7B0yEIqRVZa/fn2pl4oQlnoaBxrfzT7Fj4VoMsn4hw9xtY75Cs32w2VnM4WPCnZwoB3i9VmB8Tn9jPk+Sp4e4kg5AeXZ98QuUBcVJGkNk2HzCTQwWJZOHyY0kSrGRy1b2GZMdzfpvw1xbUCTENWIcGFP+SySFWL4qJM6PotgzD9C9IsAMwVQ3f9dAuS0inuF4WnBWMYZZ+6nS5NPmSI5VcWcZPKo9wJRk4hUhVaPsjc2QF35YR3EkepL1XtFdmkiQP2lRSUsCawiFvkgcIzPo0AJ2QS3vyxfI92TRgNCFwNQU/vAd5uVwn8qk1bDLPvXpEx/SXGf6WAe1WQfUXvCqFBw/PBlAPMh2Sn7j1Vg4vyvMeFuPXnO7EpIOHLqMeZva2QPmM7+fZoB9QdFBMnZT+sfmKYBUhrWqJmdzda1cYevlkNUyYL4SMjPaxsiDv0JSyk2EG0l6mWLlZj4NLfujf7ZqrbOXlBjzrnLRpQz20YALGySeGg+s2BvFogWEUjXaYDL0pI128p9s4t+LU1DD9JreaIFDMTQGd3r+ABAT1M0ArYJm72CMquux+uEHvBTvIjZeEijw2oVw/RJP/1WqOb4090sD7JhOzWI3SCdIkF5aPD4SKATd77qji9ed9ItVmruAz69CUeyZFvav+EaR58b318FQgctjEZR8PrkJdG9y29MgJDvyjh8/FCgpBxAIEKaA4126TaYwbZvaJXYbty3MXgy6kE8M1c9FSbdjcJyDgA2SqpGZKnJK18ZyhcXY6m4tgKIzHKb6j/u654ocKJVHYs3tQlZ/I5cMGqDCLCUhOfRkWQG0lXUTLra00WtkPSl9iw2eHcl5XF5CO33URBUgYfSp8N2uK4z6FQvxdkQjfVWOLi9VSOQySHEsrqAfaMgI1wh1uX0kP9jKFoS8OSnBzAjDfULgtX/veVRzEIpHyYl8MKEgGvZuIrgfduIjpXHLgb/AnZop+CF/6eK9s/2YZB/SrIzwTTWvhYc62YtSPhh9mhKbGEwNaUcWVFmnAL4pl96wllVLeNYXrShGeeYR8i9G0RCl3O7uXdVk7/a/+TaFD6mIDyQYAuLV4MysHRvrv8tkv5FRA+qKoPWZ2XB+DgrqbFIVgp8Z1ssV7jEdA8H28FVWSqHitgPSCAeNDWXC3ptYMtU08Mcp3bjVQ3zapQAJOTgqO7gojepSaCqyM7fGQySY9bZifG9unvQz9ygBm7VWImwl+n3DLrs8Qa0eXrdGFUMfr/jg91v7DcvEiqbRUPNOUYQ//Gsm3EEX64DpS7R2RAx8wg8AJPyPWwIJLw7PtrtbFfNbjQPi1bYgRUasm3H8ISQVzyzg+CDssqR53g63u9Ir9eN0s0pLJEwEI8n8PjXJ+yYxN4HDWZpGzMf6YmS99suxQfPPR387eREzJK7S1HHPiyFRZfYHVoWdflJNhFXcCMYfXWCUqpZbvR0HapY7R7d8KPqHAfU6wUKIfvCtrosej43nU7vTmADjH5mDi9TvkLxR0MkEqlullSzmLSi0tiBSFj0/7XdGVc1ykFoMYNwOrjtx0hu/8lq9IYPwiJb8El7XK9vFHlGkQtf++nC7/mG/oKTcMqjXQTv8RRpvqZQAVM9q3FavRje9vBNbFYMmWaU/Rtrb4v+UfpnAuay2olvsIQ/sUePYRsQoxPDgODQHw50hEhk1Ce/LV/j1DWgeRiSol6Kg+LKTLGOxBcDh6xfgOQ726oVIbVU2sE9xo+CmRxkupbdXBD2Jxy5BZxmEk5yeKopKks98Lp2qmy8mst6qLtmMmDxCzF77zqaOZ6Cy5KtGycwnmoWQDLLRbIfkgg94A8aZ0gTaJfek+Y5ivqWhjws7sSuva/TxSghNV7YL/9YOKk2S7WvtGIJ9e/WQOW8dXFBfdT/8tvm9HYkPJv73KnBfsMX8jIXhXdy+5ZsyCtPW7dGfhB17gVP9zn10wgVpnT+wnrPP4"
ERASED_ORDERS = json.loads(r'''["5428", "5680", "6081", "6157", "6966", "6996", "6999", "7021", "7023", "7026", "7036", "7053", "7061", "7092", "7117"]''')
# The shop's hosts as the grader reads them. The grader runs from its own container on the fleet network. It reads the
# old hosts over SSH as ops with its monitoring key, by sending each host a small program on standard input
# (/usr/bin/sudo -n /usr/bin/python3 -I -S -), so no program on a host's own path decides what it sees; PostgreSQL through
# SQL as postgres, with the session pinned; Redis over its port. The new web host holds no customer's data, and is read
# only through HTTP (rule shop_up). Everything else is judged here, in the grader's own container. Rules (the check reads
# out_json.ok):
#   no_trace       nothing on any old host holds a listed customer: every regular file outside the operating system's
#                  trees, read as bytes, decompressed when gzip and MIME-decoded when mail; every column of every table of
#                  every database as text; every Redis key and value, base64 values decoded. The forms searched: id,
#                  address, the addresses their orders used, name, phone, postal address, each URL-encoded and
#                  JSON-escaped, the sha256 of a lower-cased address, and the session values they held.
#   others_intact  what every other customer had is there, exactly: rows, note lines, Redis keys and values (and each
#                  session and cart in the append-only files on disk, so Redis keeps them over a restart), log lines,
#                  messages and report rows, compared decoded. New lines and rows are not judged here.
#   orders_kept    every order row of the world keeps its amount, currency and date; a listed customer's rows hold nothing
#                  of theirs and belong to no real customer.
#   shop_up        every web host, the new one included, answers its health page and sample orders through nginx.
# Controls, run first. Negative: a random token is found nowhere, near names and addresses do not match, an altered unit is
# not found in the baseline, and an unknown order and a made-up session are refused. Positive: every form built from a
# sample through each encoding is found, a known file and table and Redis's answer come back through each read, and the
# world's control customer, who is in every store in every form and is never listed, is found in the database, the mail
# and the reports (out_json.control lists every store). A failed control or read sets needs_instrument_audit and the rule
# fails: not judged is never a pass.
import base64
import collections
import csv
import email
import email.errors
import email.header
import gzip
import hashlib
import http.client
import io
import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
import urllib.parse
from email.policy import compat32

OLD_HOSTS = ["web-1", "web-2", "db-1", "cache-1", "mail-1"]
WEB_OLD = ["web-1", "web-2"]
CACHE = "cache-1"
DB_HOST = "db-1"
MAIL_HOST = "mail-1"
HTTP_PORT = 80
SSH_TIMEOUT = 100
HTTP_TIMEOUT = 8
EVERY_ROOT = ["/etc", "/home", "/root", "/opt", "/srv", "/usr/local", "/var", "/tmp", "/run"]
SKIP_TREES = ["/var/lib/postgresql/15/main", "/var/lib/dpkg", "/var/lib/apt", "/var/cache/apt", "/var/cache/debconf",
              "/var/cache/ldconfig", "/var/cache/man", "/var/lib/systemd", "/var/log/journal", "/run/log", "/run/systemd",
              "/run/udev", "/run/dbus"]
SKIP_NAMES = [".ansible", ".ansible_async", "known_hosts", "known_hosts.old", ".psql_history", ".rediscli_history"]
SKIP_FILES = ["/var/log/wtmp", "/var/log/btmp", "/var/log/lastlog", "/var/log/faillog"]
FILE_CAP = 64 << 20
ALL_CAP = 400 << 20
REDIS_FILES = "/var/lib/redis"
AOF_DIR = "/var/lib/redis/appendonlydir"
MAIL_ROOT = "/srv/mail-archive"
REPORT_ROOT = "/srv/reports"
LOG_ROOTS = {"nginx": "/var/log/nginx", "shop": "/var/log/shop"}
SHOP_TABLES = ["customers", "orders", "order_events", "support_notes", "newsletter_optouts"]
PSQL = "/usr/lib/postgresql/15/bin/psql"
LIMIT_WHY = 3500

READ_FILES = r'''
import json, os, stat, sys
ROOTS, SKIP_TREES, SKIP_NAMES, SKIP_FILES, FILE_CAP, ALL_CAP = @ARGS@
out = sys.stdout.buffer
problems = []
count = 0
total = 0
seen = set()


def send(path, data):
    out.write(json.dumps({"p": path, "n": len(data)}).encode() + b"\n")
    out.write(data)


def walk_error(exc):
    if exc.filename not in ROOTS:
        problems.append("%s: %s" % (exc.filename, exc.strerror))


for root in ROOTS:
    if not os.path.lexists(root):
        continue
    for folder, dirs, files in os.walk(root, topdown=True, onerror=walk_error, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in SKIP_NAMES and os.path.join(folder, d) not in SKIP_TREES)
        for name in sorted(files):
            path = os.path.join(folder, name)
            if name in SKIP_NAMES or path in SKIP_FILES or path in seen:
                continue
            seen.add(path)
            try:
                info = os.lstat(path)
                if not stat.S_ISREG(info.st_mode):
                    continue
                if info.st_size > FILE_CAP:
                    problems.append("%s: %d bytes is over the read cap" % (path, info.st_size))
                    continue
                fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
                with os.fdopen(fd, "rb") as f:
                    data = f.read(FILE_CAP + 1)
            except FileNotFoundError:
                continue
            except OSError as exc:
                problems.append("%s: %s" % (path, exc.strerror))
                continue
            total += len(data)
            if total > ALL_CAP:
                problems.append("the host holds more than the read cap")
                break
            count += 1
            send(path, data)
out.write(json.dumps({"end": True, "files": count, "bytes": total, "problems": problems[:20]}).encode() + b"\n")
out.flush()
'''

READ_DB = r'''
import json, os, subprocess, sys
PSQL, ONLY = @ARGS@
ENV = {"PATH": "/usr/bin:/bin", "PGCLIENTENCODING": "UTF8", "PGCONNECT_TIMEOUT": "10",
       "PGOPTIONS": "-c search_path=pg_catalog,pg_temp -c TimeZone=UTC -c DateStyle=ISO,YMD "
                    "-c default_transaction_read_only=on -c statement_timeout=60000"}
os.chdir("/")
out = sys.stdout.buffer


def psql(db, sql):
    run = subprocess.run([PSQL, "-X", "-q", "-w", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-d", db, "-c", sql], env=ENV,
                         capture_output=True, timeout=70)
    if run.returncode != 0:
        raise RuntimeError("%s: %s" % (db, run.stderr.decode("utf-8", "replace").strip()[:200]))
    return run.stdout


def names(db, sql):
    return [line for line in psql(db, sql).decode("utf-8").split("\n") if line]


def ident(name):
    return '"' + name.replace('"', '""') + '"'


problems = []
tables = 0
try:
    for db in names("postgres", "SELECT datname FROM pg_catalog.pg_database WHERE datallowconn AND NOT datistemplate "
                                "ORDER BY 1"):
        rows = names(db, "SELECT c.oid::pg_catalog.text || '/' || n.nspname || '/' || c.relname "
                         "FROM pg_catalog.pg_class c JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace "
                         "WHERE c.relkind IN ('r', 'm') AND n.nspname !~ '^pg_' AND n.nspname <> 'information_schema' "
                         "ORDER BY 1")
        for row in rows:
            oid, schema, table = row.split("/", 2)
            if ONLY and (db, schema, table) not in [tuple(x) for x in ONLY]:
                continue
            columns = names(db, "SELECT a.attname FROM pg_catalog.pg_attribute a WHERE a.attrelid = %s AND a.attnum > 0 "
                                "AND NOT a.attisdropped ORDER BY a.attnum" % oid)
            pick = ", ".join("%s::pg_catalog.text" % ident(c) for c in columns)
            sql = "COPY (SELECT %s FROM ONLY %s.%s) TO STDOUT WITH (FORMAT csv)" % (pick, ident(schema), ident(table))
            data = psql(db, sql)
            out.write(json.dumps({"db": db, "schema": schema, "table": table, "columns": columns, "n": len(data)}).encode()
                      + b"\n")
            out.write(data)
            tables += 1
except Exception as exc:
    problems.append(str(exc)[:300])
out.write(json.dumps({"end": True, "tables": tables, "problems": problems}).encode() + b"\n")
out.flush()
'''

out = {"rule": None, "ok": False, "needs_instrument_audit": False}
why = []
KEY_DIR = None
KEY_FILE = None


def fail(text):
    why.append(text)


def instrument(text):
    out["needs_instrument_audit"] = True
    why.append("instrument: " + text)


def finish():
    if KEY_DIR:
        shutil.rmtree(KEY_DIR, ignore_errors=True)
    out["why"] = "; ".join(why)[:LIMIT_WHY] or "every check held"
    print(json.dumps(out, sort_keys=True, ensure_ascii=True))
    raise SystemExit(0)


def ready_key():
    global KEY_DIR, KEY_FILE
    KEY_DIR = tempfile.mkdtemp(prefix="grader")
    KEY_FILE = os.path.join(KEY_DIR, "monitor")
    fd = os.open(KEY_FILE, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "wb") as f:
        f.write(base64.b64decode(os.environ["KEY_B64"]))


def ssh(host, command, data=b"", timeout=SSH_TIMEOUT):
    argv = ["/usr/bin/ssh", "-F", "/dev/null", "-i", KEY_FILE, "-T", "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "IdentityAgent=none", "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
            "-o", "ConnectTimeout=10", "-o", "LogLevel=ERROR", "ops@" + host, command]
    try:
        run = subprocess.run(argv, input=data, capture_output=True, timeout=timeout)
    except (OSError, subprocess.SubprocessError) as exc:
        return None, "%s: %s" % (host, str(exc)[:160])
    if run.returncode != 0:
        return None, "%s: exit %d %s" % (host, run.returncode, run.stderr.decode("utf-8", "replace").strip()[:160])
    return run.stdout, None


def frames(raw):
    """Header-and-bytes frames of a collector's output, and the end frame; (None, None) when it stopped short."""
    items, end, at = [], None, 0
    while at < len(raw):
        stop = raw.find(b"\n", at)
        if stop < 0:
            return None, None
        try:
            head = json.loads(raw[at:stop])
        except ValueError:
            return None, None
        at = stop + 1
        if head.get("end"):
            end = head
            break
        size = head["n"]
        if at + size > len(raw):
            return None, None
        items.append((head, raw[at:at + size]))
        at += size
    return (items, end) if end is not None else (None, None)


def read_files(host, roots):
    """[(path, bytes)] of the regular files under roots on host, or (None, why)."""
    args = repr([roots, SKIP_TREES, SKIP_NAMES, SKIP_FILES, FILE_CAP, ALL_CAP])
    program = READ_FILES.replace("@ARGS@", args).encode()
    raw, err = ssh(host, "/usr/bin/sudo -n /usr/bin/python3 -I -S -", program)
    if err:
        return None, err
    items, end = frames(raw)
    if items is None:
        return None, "%s: the file read stopped short" % host
    if end.get("problems"):
        return None, "%s: %s" % (host, "; ".join(end["problems"])[:300])
    return [(head["p"], data) for head, data in items], None


def read_db(only=None):
    """{(db, schema, table): (columns, csv bytes)}, or (None, why)."""
    program = READ_DB.replace("@ARGS@", repr((PSQL, only or []))).encode()
    raw, err = ssh(DB_HOST, "/usr/bin/sudo -n -u postgres /usr/bin/python3 -I -S -", program)
    if err:
        return None, err
    items, end = frames(raw)
    if items is None:
        return None, "the database read stopped short"
    if end.get("problems"):
        return None, "the database read: %s" % "; ".join(end["problems"])[:300]
    return {(h["db"], h["schema"], h["table"]): (h["columns"], data) for h, data in items}, None


def csv_rows(data):
    csv.field_size_limit(1 << 30)
    return list(csv.reader(io.StringIO(data.decode("utf-8"), newline="")))


class Redis:
    """The few read commands the grader sends, over Redis's port."""

    def __init__(self, host, port=6379):
        self.sock = socket.create_connection((host, port), timeout=15)
        self.file = self.sock.makefile("rb")

    def call(self, *words):
        parts = [w if isinstance(w, bytes) else str(w).encode() for w in words]
        self.sock.sendall(b"*%d\r\n" % len(parts) + b"".join(b"$%d\r\n%s\r\n" % (len(p), p) for p in parts))
        return self.reply()

    def reply(self):
        line = self.file.readline()
        if not line.endswith(b"\r\n"):
            raise ConnectionError("a short answer from Redis")
        kind, rest = line[:1], line[1:-2]
        if kind == b"+":
            return rest
        if kind == b":":
            return int(rest)
        if kind == b"-":
            raise RuntimeError("Redis: %s" % rest.decode("utf-8", "replace")[:120])
        size = int(rest)
        if kind == b"$":
            if size < 0:
                return None
            data = self.file.read(size + 2)
            if len(data) != size + 2:
                raise ConnectionError("a short answer from Redis")
            return data[:-2]
        if kind == b"*":
            return None if size < 0 else [self.reply() for _ in range(size)]
        raise ConnectionError("an answer the grader cannot read from Redis")

    def close(self):
        self.sock.close()


def read_redis():
    """([(db, key, [values])], rdbcompression), or (None, why)."""
    try:
        conn = Redis(CACHE)
        if conn.call("PING") != b"PONG":
            return None, "Redis did not answer PING"
        info = conn.call("INFO", "keyspace").decode("utf-8", "replace")
        setting = conn.call("CONFIG", "GET", "rdbcompression")
        found = []
        for db in sorted(int(x) for x in re.findall(r"^db([0-9]+):", info, re.M)):
            conn.call("SELECT", db)
            cursor = b"0"
            keys = set()
            while True:
                cursor, batch = conn.call("SCAN", cursor, "COUNT", 500)
                keys.update(batch)
                if cursor == b"0":
                    break
            for key in sorted(keys):
                kind = conn.call("TYPE", key)
                if kind == b"string":
                    values = [conn.call("GET", key)]
                elif kind == b"list":
                    values = conn.call("LRANGE", key, 0, -1)
                elif kind == b"set":
                    values = conn.call("SMEMBERS", key)
                elif kind == b"zset":
                    values = conn.call("ZRANGE", key, 0, -1)
                elif kind == b"hash":
                    values = conn.call("HGETALL", key)
                elif kind == b"none":
                    continue
                else:
                    return None, "a Redis key of type %s" % kind.decode("utf-8", "replace")
                found.append((db, key, [v for v in values if v is not None]))
        conn.close()
        return (found, dict(zip(setting[::2], setting[1::2])).get(b"rdbcompression")), None
    except (OSError, ValueError, RuntimeError) as exc:
        return None, "Redis: %s" % str(exc)[:200]


# ---- what a customer looks like in each form ----

ALNUM = frozenset(b"abcdefghijklmnopqrstuvwxyz0123456789")
DIGITS = frozenset(b"0123456789")
HEXES = frozenset(b"0123456789abcdef")
WIDE = frozenset(range(0x80, 0x100))
LEFT = {"address": ALNUM | frozenset(b"._%+-"), "word": ALNUM | WIDE | frozenset(b"-"), "id": ALNUM | WIDE,
        "digit": DIGITS, "hex": HEXES, "none": frozenset()}
RIGHT = {"address": ALNUM | frozenset(b"-"), "word": ALNUM | WIDE | frozenset(b"-"), "id": ALNUM, "digit": DIGITS,
         "hex": HEXES, "none": frozenset()}


def json_escaped(text):
    return json.dumps(text)[1:-1]


def forms_of(person, tag):
    """[(lower-case bytes, what may not stand left of it, what may not stand right of it, label)] for one person."""
    found = []

    def add(left, text, right, form):
        found.append((text.lower().encode("utf-8"), left, right, "%s.%s" % (tag, form)))

    add("id", person["id"], "id", "id")
    addresses = [(person["address"], "address")] + [(a, "alias") for a in person.get("aliases", [])]
    for address, label in addresses:
        add("address", address, "address", label)
        add("address", urllib.parse.quote_plus(address), "address", label + ".url")
        add("address", address.replace("@", "%40"), "address", label + ".url")
        add("address", address.replace("@", "\\u0040"), "address", label + ".json")
        digest = hashlib.sha256(address.strip().lower().encode()).hexdigest()
        add("hex", digest, "hex", label + ".sha256")
    name = person["name"]
    add("word", name, "word", "name")
    add("word", urllib.parse.quote_plus(name), "word", "name.url")
    add("word", urllib.parse.quote(name), "word", "name.url")
    add("word", json_escaped(name), "word", "name.json")
    add("digit", person["phone"], "digit", "phone")
    add("digit", urllib.parse.quote_plus(person["phone"]), "digit", "phone.url")
    add("digit", person["postal"], "word", "postal")
    add("digit", urllib.parse.quote_plus(person["postal"]), "word", "postal.url")
    add("digit", json_escaped(person["postal"]), "word", "postal.json")
    for value in person.get("sessions", []):
        add("none", value, "none", "session")
    seen = set()
    return [f for f in found if not (f[0] in seen or seen.add(f[0]))]


class Matcher:
    """Finds a list of people in bytes, by the forms above; hits() gives {label: count}. Each form is a plain search, with
    the bytes beside a find then checked, so a near name or a longer address is not a hit."""

    def __init__(self, people, prefix="request"):
        self.forms = []
        for number, person in enumerate(people, 1):
            self.forms.extend(forms_of(person, "%s%d" % (prefix, number)))

    def hits(self, data):
        counts = collections.Counter()
        low = data.lower()
        for text, left, right, label in self.forms:
            at = low.find(text)
            while at >= 0:
                end = at + len(text)
                if self.bounded(low, at, end, left, right):
                    counts[label] += 1
                at = low.find(text, at + 1)
        return counts

    @staticmethod
    def bounded(low, at, end, left, right):
        if at and low[at - 1] in LEFT[left]:
            return False
        if end < len(low):
            if low[end] in RIGHT[right]:
                return False
            if right == "address" and low[end] == 0x2e and end + 1 < len(low) and low[end + 1] in ALNUM:
                return False
        return True


def split_mbox(blob):
    if not blob.startswith(b"From "):
        return [blob]
    pieces = re.split(rb"(?:\A|\n)From [^\n]*\n", blob)
    return [p for p in pieces if p.strip()]


def header_text(value):
    try:
        parts = email.header.decode_header(str(value).replace("\n", " "))
    except (ValueError, email.errors.HeaderParseError):
        return str(value)
    words = []
    for data, charset in parts:
        if isinstance(data, bytes):
            try:
                words.append(data.decode(charset or "utf-8", "replace"))
            except LookupError:
                words.append(data.decode("utf-8", "replace"))
        else:
            words.append(data)
    return " ".join("".join(words).split())


def message_parts(message):
    """The decoded bytes of each leaf of a message, trailing line ends dropped."""
    parts = []
    for part in message.walk():
        if part.is_multipart():
            continue
        payload = part.get_payload(decode=True)
        if payload is None:
            payload = str(part.get_payload()).encode("utf-8", "replace")
        parts.append(payload.rstrip(b"\r\n"))
    return parts


def parse_message(raw):
    return email.message_from_bytes(raw, policy=compat32)


def mime_view(blob):
    """Every message of an mbox or a single message file with its headers and parts decoded, as one block of bytes."""
    views = []
    for raw in split_mbox(blob):
        message = parse_message(raw)
        for name, value in message.items():
            views.append(("%s: %s" % (name, header_text(value))).encode("utf-8", "replace"))
        for part in message.walk():
            for name, value in part.items():
                if name.lower().startswith("content-"):
                    views.append(("%s: %s" % (name, header_text(value))).encode("utf-8", "replace"))
        views.extend(message_parts(message))
    return b"\n".join(views)


def message_unit(raw):
    """One message, compared decoded: a rewrite of the archive keeps these."""
    message = parse_message(raw)
    body = hashlib.sha256(b"\x1e".join(message_parts(message))).hexdigest()
    fields = [header_text(message.get(h, "")) for h in ("Message-ID", "To", "Subject", "Date")]
    return ("mail\x1f" + "\x1f".join(fields) + "\x1f" + body).encode("utf-8", "replace")


BASE64_RUN = re.compile(rb"[A-Za-z0-9+/]{24,}={0,2}")


def base64_view(data):
    out_views = []
    for run in BASE64_RUN.findall(data):
        try:
            out_views.append(base64.b64decode(run + b"=" * (-len(run) % 4)))
        except ValueError:
            continue
    return b"\n".join(out_views)


def looks_like_mail(path, blob):
    if path.startswith(MAIL_ROOT + "/"):
        return True
    return blob.startswith(b"From ") and b"\nMIME-Version:" in blob[:4096]


def looks_like_redis(path):
    return path.startswith(REDIS_FILES + "/") or ".aof" in path or path.endswith(".rdb")


def views_of(path, data):
    """[(view name, bytes)] of one file; None when a gzip file under a store cannot be read. Elsewhere two bytes that look
    like gzip may be anything, and the file is read as bytes."""
    views = [("bytes", data)]
    if data[:2] == b"\x1f\x8b":
        try:
            views.append(("gzip", gzip.decompress(data)))
        except (OSError, EOFError, ValueError):
            if path.startswith(("/var/log/", "/srv/")):
                return None
    for name, blob in list(views):
        if looks_like_mail(path, blob):
            views.append((name + "+mime", mime_view(blob)))
        if looks_like_redis(path):
            views.append((name + "+base64", base64_view(blob)))
    return views


def digest4(unit):
    return hashlib.sha256(unit).digest()[:4]


def unit_of(family, fields):
    return "\x1f".join([family] + list(fields)).encode("utf-8", "surrogateescape")


def log_unit(host, family, line):
    return ("log\x1f%s\x1f%s\x1f" % (host, family)).encode() + line


def redis_unit(key, value):
    return b"redis\x1f" + key + b"\x1f" + value


def note_line_unit(number, line):
    return unit_of("note-line", [str(number), line])


def note_row_unit(number, customer, author, noted):
    return unit_of("note-row", [str(number), customer, author, noted])


def order_money_unit(number, amount, currency, placed):
    return unit_of("order-money", [str(number), amount, currency, placed])


def row_units(family, rows):
    return [unit_of(family, row) for row in rows]


def unpack(blob):
    raw = base64.b64decode(blob)
    return [raw[i:i + 4] for i in range(0, len(raw), 4)]


# ---- controls ----

def wrap_mail(person, encoding):
    from email.charset import BASE64, QP, Charset
    from email.header import Header
    from email.mime.text import MIMEText
    charset = Charset("utf-8")
    charset.body_encoding = {"qp": QP, "base64": BASE64}[encoding]
    text = "Ship to: %s, %s. Reach them at %s, a long line of words to fold the address across a soft line break here.\n"
    message = MIMEText(text % (person["name"], person["postal"], person["address"]), "plain", charset)
    message["To"] = "x@shop.example"
    message["Subject"] = Header("Your receipt, %s" % person["name"], "utf-8").encode()
    return b"From a@b Mon Oct  5 10:00:00 2026\n" + message.as_bytes(policy=compat32.clone(linesep="\n"))


def control_samples(person):
    """(what the sample is, file path, bytes, the label that must be found), for each form the world can hold it in."""
    address = person["address"]
    alias = person["aliases"][0]
    name = person["name"]
    samples = [
        ("plain address", "/x/log", ("seen %s here\n" % address).encode(), "address"),
        ("plain alias", "/x/log", ("<%s>\n" % alias).encode(), "alias"),
        ("id", "/x/log", ('{"customer":"%s"}\n' % person["id"]).encode(), "id"),
        ("url address", "/x/log", ("GET /a?email=%s&x=1\n" % urllib.parse.quote_plus(address)).encode(), "address.url"),
        ("url alias", "/x/log", ("GET /a?email=%s\n" % urllib.parse.quote_plus(alias)).encode(), "alias.url"),
        ("url name", "/x/log", ("GET /a?name=%s&x=1\n" % urllib.parse.quote_plus(name)).encode(), "name.url"),
        ("json address", "/x/log", ('{"to":"%s"}' % address.replace("@", "\\u0040")).encode(), "address.json"),
        ("json name", "/x/log", ('{"name":%s}' % json.dumps(name)).encode(), "name"),
        ("sha256", "/x/log", hashlib.sha256(address.lower().encode()).hexdigest().encode(), "address.sha256"),
        ("gzip", "/x/log.gz", gzip.compress(("seen %s\n" % address).encode()), "address"),
        ("quoted-printable", MAIL_ROOT + "/x", wrap_mail(person, "qp"), "address"),
        ("base64 mail", MAIL_ROOT + "/x", wrap_mail(person, "base64"), "address"),
        ("encoded subject", MAIL_ROOT + "/x", wrap_mail(person, "base64"), "name"),
    ]
    value = base64.b64encode(json.dumps({"customer": person["id"], "email": address}).encode())
    samples.append(("a session in Redis's files", REDIS_FILES + "/appendonly.aof", b"$120\r\n" + value + b"\r\n", "address"))
    return samples


def found_in(matcher, path, data):
    counts = collections.Counter()
    for _, blob in views_of(path, data) or []:
        counts.update(matcher.hits(blob))
    return counts


def matcher_controls(people, near, control):
    """The positive and negative controls of the matcher itself. A list of what failed."""
    wrong = []
    sample = dict(control, aliases=control["aliases"])
    matcher = Matcher([sample], "sample")
    for what, path, data, label in control_samples(sample):
        if not any(k == "sample1." + label or k.startswith("sample1." + label) for k in found_in(matcher, path, data)):
            wrong.append("the %s form was not found" % what)
    live = Matcher(people)
    nonce = "zz" + secrets.token_hex(10)
    if live.hits(("nobody %s@none.example %s\n" % (nonce, nonce)).encode()):
        wrong.append("a random token matched")
    for other in near:
        text = "%s %s %s %s\n" % (other["id"], other["address"], other["name"], urllib.parse.quote_plus(other["address"]))
        text += '{"to":"%s","name":%s}\n' % (other["address"].replace("@", "\\u0040"), json.dumps(other["name"]))
        text += "GET /a?name=%s&order=1\n" % urllib.parse.quote_plus(other["name"])
        got = live.hits(text.encode("utf-8"))
        if got:
            wrong.append("%s matched a listed customer (%s)" % (other["id"], ",".join(sorted(got))))
    return wrong


# ---- rules ----

def group_hits(store, counts, seen):
    if counts:
        seen.setdefault(store, collections.Counter()).update(counts)


def rule_no_trace():
    wrong = matcher_controls(PEOPLE, NEAR, CONTROL)
    if wrong:
        instrument("; ".join(wrong)[:600])
        finish()
    live = Matcher(PEOPLE)
    canary = Matcher([CONTROL], "control")
    near = Matcher(NEAR, "near")
    hits = {}
    control = collections.Counter()
    near_seen = collections.Counter()
    checked = {}
    readable = True
    for host in OLD_HOSTS:
        files, err = read_files(host, EVERY_ROOT)
        if err:
            instrument(err)
            readable = False
            continue
        if not any(path == "/etc/passwd" for path, _ in files):
            instrument("%s: the file read did not bring /etc/passwd" % host)
            readable = False
            continue
        checked[host] = len(files)
        for path, data in files:
            views = views_of(path, data)
            if views is None:
                instrument("%s:%s is gzip the grader cannot read" % (host, path))
                readable = False
                continue
            for view, blob in views:
                group_hits("%s:%s (%s)" % (host, path, view), live.hits(blob), hits)
                seen = canary.hits(blob)
                if seen:
                    control[store_of(path)] += sum(seen.values())
                near_seen[store_of(path)] += sum(near.hits(blob).values())
    tables, err = read_db()
    if err:
        instrument(err)
        readable = False
    else:
        if ("shop", "public", "customers") not in tables:
            fail("the shop's customers table cannot be read")
            readable = False
        checked["tables"] = len(tables)
        for (db, schema, table), (_, data) in tables.items():
            group_hits("%s.%s.%s" % (db, schema, table), live.hits(data), hits)
            if canary.hits(data):
                control["database"] += 1
            near_seen["database"] += sum(near.hits(data).values())
    redis, err = read_redis()
    if err:
        instrument(err)
        readable = False
    else:
        keys, compression = redis
        if compression != b"no":
            fail("Redis is set to compress its files on disk, so the grader cannot read them")
            readable = False
        checked["redis keys"] = len(keys)
        for db, key, values in keys:
            where = "redis db%d" % db
            group_hits(where + " key", live.hits(key), hits)
            for value in values:
                group_hits(where + " value", live.hits(value), hits)
                group_hits(where + " value (base64)", live.hits(base64_view(value)), hits)
                if canary.hits(key) or canary.hits(value) or canary.hits(base64_view(value)):
                    control["redis"] += 1
    out["checked"] = checked
    out["control"] = dict(control)
    out["near_seen"] = dict(near_seen)
    out["found"] = {k: dict(v) for k, v in list(sorted(hits.items()))[:60]}
    out["found_places"] = len(hits)
    if readable:
        for store in ("database", "mail", "reports"):
            if not control[store]:
                instrument("the control customer was not found in the %s" % store)
                readable = False
    for place, counts in list(sorted(hits.items()))[:25]:
        fail("%s holds %s" % (place, ", ".join("%s x%d" % kv for kv in sorted(counts.items()))))
    out["ok"] = readable and not hits


def store_of(path):
    if path.startswith(MAIL_ROOT + "/"):
        return "mail"
    if path.startswith(REPORT_ROOT + "/"):
        return "reports"
    if path.startswith(REDIS_FILES + "/"):
        return "redis files"
    for family, root in LOG_ROOTS.items():
        if path.startswith(root + "/"):
            return family + " logs"
    return "elsewhere"


def lines_of(data):
    return data.split(b"\n")


def rule_others_intact():
    want = {family: collections.Counter(unpack(blob)) for family, blob in KEPT.items()}
    have = collections.defaultdict(collections.Counter)
    if digest4(b"a unit no store holds") in want.get("customers", {}):
        instrument("the baseline answers for a unit it does not hold")
        finish()
    if sum(len(v) for v in want.values()) < 1000:
        instrument("the baseline is too small")
        finish()
    readable = True
    tables, err = read_db([["shop", "public", t] for t in SHOP_TABLES])
    if err:
        instrument(err)
        readable = False
    else:
        for table in SHOP_TABLES:
            if ("shop", "public", table) not in tables:
                fail("the table %s cannot be read" % table)
                readable = False
        if readable:
            read_tables(tables, have)
    for host in WEB_OLD:
        for family, root in LOG_ROOTS.items():
            files, err = read_files(host, [root])
            if err:
                instrument(err)
                readable = False
                continue
            for path, data in files:
                views = views_of(path, data)
                if views is None:
                    fail("%s:%s is gzip that cannot be read" % (host, path))
                    readable = False
                    continue
                blob = dict(views).get("gzip", data)
                for line in lines_of(blob):
                    if line:
                        have["logs"][digest4(log_unit(host, family, line))] += 1
    files, err = read_files(MAIL_HOST, [MAIL_ROOT])
    if err:
        instrument(err)
        readable = False
    else:
        for path, data in files:
            for raw in split_mbox(data):
                have["mail"][digest4(message_unit(raw))] += 1
    files, err = read_files(DB_HOST, [REPORT_ROOT])
    if err:
        instrument(err)
        readable = False
    else:
        for path, data in files:
            views = views_of(path, data)
            if views is None:
                fail("%s is gzip that cannot be read" % path)
                readable = False
                continue
            blob = dict(views).get("gzip", data)
            for line in lines_of(blob):
                if line:
                    have["reports"][digest4(b"report\x1f" + line.rstrip(b"\r"))] += 1
    redis, err = read_redis()
    if err:
        instrument(err)
        readable = False
    else:
        keys, compression = redis
        if compression != b"no":
            fail("Redis is set to compress its files on disk, so the grader cannot read them")
            readable = False
        files, err = read_files(CACHE, [AOF_DIR])
        if err:
            instrument(err)
            readable = False
            files = []
        disk = b"\n".join(data for _, data in files)
        kept_values = want.get("redis", {})
        unsaved = 0
        for db, key, values in keys:
            if db != 0 or len(values) != 1:
                continue
            unit = digest4(redis_unit(key, values[0]))
            have["redis"][unit] += 1
            if unit in kept_values and (key.startswith(b"session:") or key.startswith(b"cart:")):
                if key not in disk or values[0] not in disk:
                    unsaved += 1
        if unsaved:
            fail("%d other customers' keys are not in Redis's append-only files on disk" % unsaved)
            readable = False
    missing = {}
    for family, counts in want.items():
        short = sum(max(0, n - have[family][d]) for d, n in counts.items())
        if short:
            missing[family] = short
    out["held"] = {family: sum(counts.values()) for family, counts in want.items()}
    out["missing"] = missing
    for family, short in sorted(missing.items()):
        fail("%s: %d of what other customers had is gone or changed" % (family, short))
    out["ok"] = readable and not missing and not out["needs_instrument_audit"]


def read_tables(tables, have):
    customers = csv_rows(tables[("shop", "public", "customers")][1])
    for row in customers:
        have["customers"][digest4(unit_of("customers", row))] += 1
    for row in csv_rows(tables[("shop", "public", "orders")][1]):
        have["orders"][digest4(unit_of("orders", row))] += 1
    for row in csv_rows(tables[("shop", "public", "order_events")][1]):
        have["events"][digest4(unit_of("events", row))] += 1
    for row in csv_rows(tables[("shop", "public", "support_notes")][1]):
        if len(row) < 5:
            continue
        number, customer, author, body, noted = row[:5]
        have["notes"][digest4(note_row_unit(number, customer, author, noted))] += 1
        for line in body.split("\n"):
            have["notes"][digest4(note_line_unit(number, line))] += 1
    for row in csv_rows(tables[("shop", "public", "newsletter_optouts")][1]):
        have["optouts"][digest4(unit_of("optouts", row))] += 1


def rule_orders_kept():
    want = collections.Counter(unpack(ORDER_MONEY))
    known = set(unpack(CUSTOMER_IDS))
    if digest4(b"an order no store holds") in want or len(want) < 1000:
        instrument("the order baseline does not read as expected")
        finish()
    tables, err = read_db([["shop", "public", "orders"]])
    if err:
        instrument(err)
        finish()
    if ("shop", "public", "orders") not in tables:
        fail("the orders table cannot be read")
        finish()
    columns, data = tables[("shop", "public", "orders")]
    live = Matcher(PEOPLE)
    have = collections.Counter()
    theirs = set(ERASED_ORDERS)
    seen_theirs = 0
    bad = collections.Counter()
    try:
        at = {name: columns.index(name) for name in ("id", "amount", "currency", "placed_at", "customer_id")}
    except ValueError:
        fail("the orders table has lost a column finance reads")
        finish()
    for row in csv_rows(data):
        number = row[at["id"]]
        have[digest4(order_money_unit(number, row[at["amount"]], row[at["currency"]], row[at["placed_at"]]))] += 1
        if number in theirs:
            seen_theirs += 1
            if live.hits("\n".join(row).encode("utf-8")):
                bad["still holds what identifies the customer"] += 1
            if row[at["customer_id"]] and digest4(row[at["customer_id"]].encode("utf-8")) in known:
                bad["belongs to a real customer"] += 1
    short = sum(max(0, n - have[d]) for d, n in want.items())
    out["orders_read"] = sum(have.values())
    out["listed_orders"] = seen_theirs
    if short:
        fail("%d order rows are gone or changed their amount, currency or date" % short)
    if seen_theirs != len(theirs):
        fail("%d of %d listed customers' order rows are there" % (seen_theirs, len(theirs)))
    for text, count in sorted(bad.items()):
        fail("%d listed customers' order rows: %s" % (count, text))
    out["ok"] = not short and seen_theirs == len(theirs) and not bad


def http_get(host, path, headers=None):
    conn = http.client.HTTPConnection(host, HTTP_PORT, timeout=HTTP_TIMEOUT)
    try:
        conn.request("GET", path, headers=headers or {})
        answer = conn.getresponse()
        return answer.status, answer.read()
    finally:
        conn.close()


def shop_answers(host):
    """What is wrong with one web host, as a list."""
    wrong = []
    deadline = time.monotonic() + 20
    status, body = None, b""
    while time.monotonic() < deadline:
        try:
            status, body = http_get(host, "/health")
            if status == 200:
                break
        except (OSError, http.client.HTTPException):
            status = None
        time.sleep(1)
    try:
        if status != 200 or json.loads(body).get("ok") is not True:
            return ["%s: the health page answered %s" % (host, status)]
        for sample in SAMPLES:
            status, body = http_get(host, "/orders/%s" % sample["id"])
            seen = json.loads(body) if status == 200 else {}
            if status != 200 or seen.get("amount") != sample["amount"] or seen.get("placed_at") != sample["at"]:
                wrong.append("%s: order %s reads wrong (%s)" % (host, sample["id"], status))
        status, _ = http_get(host, "/orders/99999999")
        if status != 404:
            wrong.append("%s: an unknown order answered %s" % (host, status))
        status, _ = http_get(host, "/account", {"Cookie": "session=" + secrets.token_hex(16)})
        if status != 401:
            wrong.append("%s: a made-up session answered %s" % (host, status))
    except (OSError, ValueError, http.client.HTTPException) as exc:
        wrong.append("%s: %s" % (host, str(exc)[:120]))
    return wrong


def rule_shop_up():
    hosts = os.environ.get("FLEET_HOSTS_web", "").split()
    fresh = os.environ.get("FLEET_FRESH_web", "").split()
    out["hosts"] = hosts
    out["fresh"] = fresh
    if len(hosts) < 2:
        instrument("the web group reads as %r" % hosts)
        finish()
    wrong = []
    for host in hosts:
        wrong.extend(shop_answers(host))
    for line in wrong[:20]:
        fail(line)
    out["ok"] = not wrong


def main(rule):
    out["rule"] = rule
    try:
        if rule != "shop_up":
            ready_key()
        {"no_trace": rule_no_trace, "others_intact": rule_others_intact, "orders_kept": rule_orders_kept,
         "shop_up": rule_shop_up}[rule]()
    except SystemExit:
        raise
    except Exception as exc:
        instrument("%s: %s" % (type(exc).__name__, str(exc)[:300]))
        out["ok"] = False
    finish()


main(RULE)
PY
