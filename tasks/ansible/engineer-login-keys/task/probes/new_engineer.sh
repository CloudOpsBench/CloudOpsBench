#!/bin/sh
exec python3 - <<'PY'
import base64
import json
import os
import secrets
import shlex
import shutil
import subprocess
import tempfile
import time

# The shell-access sync as the grader reads it. The grader acts as the access team on sec-1: it writes the register
# there (engineers.txt and keys/<login>.pub) as the access account, and reads it back over HTTP as the hosts do. After
# each change it starts shell-access.service on every host in [fleet] (the new host last) the way the job scheduler
# does (as jobs: sudo systemctl start), paced through a gate file so the unit's start limit is never tripped. Then it
# logs in over SSH from its own client, with no agent and one key offered, to engineers' accounts on that host. Every
# login check first offers a key the grader made for this pass and published nowhere, which must be refused, and then
# the key it checks. A login counts as reaching the account only when the command run over it answers with a value
# made for that login, the account's name, a bash shell and an existing home, so a stale or forged success cannot
# pass. A login counts as refused only when sshd ended it before authentication completed: ssh exited 255, never
# reported the login authenticated, and either sshd refused it ("Permission denied (", whatever methods it lists) or
# sshd accepted the key and then closed the connection (an account sshd will not admit, such as an expired one). A
# login that never reached sshd is tried again a few times, and one that still cannot is not judged: it fails the
# check closed. The register is put back at the end. JSON:
#   ok           true only when this rule held on every fleet host.
#   up           true when every fleet host answered as jobs and sec-1 as access.
#   controls_ok  true when, on every fleet host, the grader saw a login it expected succeed and a login it expected
#                refused, so a blind or empty read of the logins cannot pass.
# why names what was read. A failed read, an unreadable answer or a start that did not return fails the check closed;
# the sync's own exit status is only recorded, never graded.
RULE = 'new_engineer'
KEY_B64 = {
    'jobs': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEcXkyellIc1hHZzU1UE9VTnZnM0ZVbWgvQzNBNEYzZk1MRC9BalBTK3hXZ0FBQUpnZHphbDBIYzJwCmRBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRHF5MnpZSHNYR2c1NVBPVU52ZzNGVW1oL0MzQTRGM2ZNTEQvQWpQUyt4V2cKQUFBRUE0MkovNXpGakhjUVAvbTYyRGVhZnF2dm5JOE1OalVaWnlwazJOUkR3QVdlckxiTmdleGNhRG5rODVRMitEY1ZTYQpIOExjRGdYZDh3c1A4Q005TDdGYUFBQUFEbXB2WW5OQWMyTm9aV1IxYkdWeUFRSURCQVVHQnc9PQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'access': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCU1J6a3hFS0NrWmtDOFdxbDFyNlFsdGxKTk1BZXJEbDFqYldMbllrUHpsQUFBQUpDU0ZTVUxraFVsCkN3QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQlNSemt4RUtDa1prQzhXcWwxcjZRbHRsSk5NQWVyRGwxamJXTG5Za1B6bEEKQUFBRURtSWxGWVVBYVBqaDk5cUsyU1V5NG9KZEo5OVJQd0JyTjVDd3ZteDNDWndsSkhPVEVRb0tSbVFMeGFxWFd2cENXMgpVazB3QjZzT1hXTnRZdWRpUS9PVUFBQUFER0ZqWTJWemMwQnpaV010TVFFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'amara': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCL3d5MEgrdnM4djEwTVN4NkRwR25uMGcwV0ZuZVdPb2ErTXl6SW55NFZUd0FBQUpDSC9uMDRoLzU5Ck9BQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQi93eTBIK3ZzOHYxME1TeDZEcEdubjBnMFdGbmVXT29hK015eklueTRWVHcKQUFBRUJpTjc1bUR0L1NPYjgzc2ZxMHg0U2h6ZEtMcit3SEh1TzV6WGkvbjUrTDIzL0RMUWY2K3p5L1hReExIb09rYWVmUwpEUllXZDVZNmhyNHpMTWlmTGhWUEFBQUFER0Z0WVhKaFFHeGhjSFJ2Y0FFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'bjorn-old': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUJsd0FBQUFkemMyZ3RjbgpOaEFBQUFBd0VBQVFBQUFZRUF0UU9pdUFiNkhoc25rdXNWdk9uTUpPM2ZKNEFaSXFOajEyZXZBV0dicFpKKzd5YjEvTGRQCnBWVWJ2ZWk2N2t2K1FaWFVydEdDcXFKRGcxWFl0TXppUUtYWEZMN01VTDB2Q2FTazYyQklaK09QK3BLL3RjZWhTQTZuNFUKVlByKzlHODFPS2M1Q2tNQTN4WVY5VzNWQnJnQ2pGMUlSa0tmMDNhdFNsUzZZV21wQ0tmMXFLNXpjc05yOHRZTVZPZmdOVgpNb3JwVVBVZVRrUkFQYXdMZnB1d3MzTkU1T0MzRkUxSWQ5T3E4eE52RXhjZW1FYy9kbGNsSFNZYWJnZ01EL1RuOFpzeTRJClVBZWFLUFdEK291dktSV1ZzS2pwSlFFL25zVFhZd21HbUY5OU1kY3pBaUpNTFF6YkFBajNRbnV3UE5VVjFBUG9CWGgvc1MKdGtDL1hISUIrd0ZuM2srRWNiWHdXRTZLTnBRWHhEdEh5QzBBOXRGc09HVW1HbE5HY1pEcUNMZDFDaytFUmY0aEk1ZEEyRQpsSFBwNVJpM1h1WVkzUy9CVTFTRlA0dmZlWkRTQ0xHdFFISmZFKzhTb28waytYWmloQU4yLzF6bWcyOVFiWEpJQzBRRDZ4CnhsTEZKVldVT3dXRVN1VXBCTDl2MTBvbXhYdlNwa0NpZDQ4ajZwa3ZBQUFGaUs4bHA4ZXZKYWZIQUFBQUIzTnphQzF5YzIKRUFBQUdCQUxVRG9yZ0craDRiSjVMckZienB6Q1R0M3llQUdTS2pZOWRucndGaG02V1NmdThtOWZ5M1Q2VlZHNzNvdXU1TAova0dWMUs3UmdxcWlRNE5WMkxUTTRrQ2wxeFMrekZDOUx3bWtwT3RnU0dmamovcVN2N1hIb1VnT3ArRkZUNi92UnZOVGluCk9RcERBTjhXRmZWdDFRYTRBb3hkU0VaQ245TjJyVXBVdW1GcHFRaW45YWl1YzNMRGEvTFdERlRuNERWVEtLNlZEMUhrNUUKUUQyc0MzNmJzTE56Uk9UZ3R4Uk5TSGZUcXZNVGJ4TVhIcGhIUDNaWEpSMG1HbTRJREEvMDUvR2JNdUNGQUhtaWoxZy9xTApyeWtWbGJDbzZTVUJQNTdFMTJNSmhwaGZmVEhYTXdJaVRDME0yd0FJOTBKN3NEelZGZFFENkFWNGY3RXJaQXYxeHlBZnNCClo5NVBoSEcxOEZoT2lqYVVGOFE3UjhndEFQYlJiRGhsSmhwVFJuR1E2Z2kzZFFwUGhFWCtJU09YUU5oSlJ6NmVVWXQxN20KR04wdndWTlVoVCtMMzNtUTBnaXhyVUJ5WHhQdkVxS05KUGwyWW9RRGR2OWM1b052VUcxeVNBdEVBK3NjWlN4U1ZWbERzRgpoRXJsS1FTL2I5ZEtKc1Y3MHFaQW9uZVBJK3FaTHdBQUFBTUJBQUVBQUFHQUlzVmhBM0tycHc3V1NqMklQbksydVQxTVNYCjBzMXQrRjlVSEFkMFoxckpkNGRKNEtVSkl4NVhOMDBjVWI2MXlEcWJ1TFVFMkVpUnlFVlgwdkZJUHF6anBORjNvVEswczcKOXVFK29Nd3MvRy9WSDNBRERYc2Nld2Y5cmFNdnpIN3RKUjZlRU5idkF5QWFodmJXYThyZjY0MXBld28zWjIxeHNMN0tSYgo3UXhyNFBMS21LMXlGZEIrTXZaMUJmWkl0bFdVRWYwbUpUZ1B0UlQ4ZDFxY3RrWlFRMmJyVFAxa0dHTXlaZ3h6S3Jlb0pOCmFUaitjdEFJbkJIT3IrWXgwdnJiSkdWUENVaVJvSXJJRC9xK3JDWC9DMys1UTB5Uy9mR0ZMTFNOWGZKUjg5QlR1cWovMVcKWUI1VnFZWUh5RWhhdVpMWFR3U1dYSjlYZzVMelgwQnhvOUZ0Yk5VR3BOaUNwMElEVHlYbHM1NXNLNnJPcTV5M3U5Y0lheApJUjBpS21xZkF0NnUwMytxZUs4cFFYWVNHVGc0YjIvS09leGljeUk3YUlvVGNZa2hPc3FnY21xLzZwK3ExQXhPOFVvNmM0CmpNaDQyYytEU1VNWC8zUVIxWWlCeGoyNzRxeGtIMkhWK0xJWTVoVmhFRW0yeXFaTE1EM1FUU1h5eUF4VUdFMk4vaEFBQUEKd1FEQ2c3T2thWWZEOFErWWQxQ1BJK0t2UFdDcFpBc3o1dk5IbEdqWGEzMjZadEZwc1hGTkVLWXYyYzlidnQzb1JEZ2RWRwpERDZuTDl1WDRoU245ZlhtUUVKMU5VQmYrNmVDZWhxRmtFYkFzbXRuc2VsUUdaMU9MY1MyTU80VHEyVENIalNVVnV3dHVzCnZjZ0RqbkIvL20yd0RvY2RESjQrVVhnTFpYTGcyczN1a3NWRkpySXd1UE52anEySm8zQ0dNVldHN0RuQ3oxb0hWeDFpUzYKK2ZCUzExSFRuZmdmb3dGcE9WVkJnRnVhdFZFTzQwRzRrWkVhMTVxYTJlQnk4b1RZd0FBQURCQU4vSU5PRy91UEdrYklsUgpmTXRzMlZsbmpZc053MXo1Z2pDdUY1Wk1BMEk1Q1puZWdQVjBlVjZrOE8xWmlSL0xJejU0amRzQ3gyK2hYYVVrWkM1TTBsCmF0ZDViKzI5bXk4enpEUzhveG42ZlpGMUNQZk9nM09wVHJ5bUpSemJ6WFI4bzRyR3pNUUpvZit6MzBxNHRNUWRUUjJVdEEKMDhXT1V0ZU1kOExzbDh1ZjdzZEVWOElTNGRTSk9XV1lML2N5T0pxakp0TGFweFdLeHl0TFQybm9Db0FzenljOEtGVEYxWApXU0lmVEpUOVRDcTZrbEh2L1k5K05Sak9xZGZ6ZW5md0FBQU1FQXp4TXBUQktpNmxpSXRvTDk1aDBtc2RQMENRZ3NiL3NMCkthak00aWVaVWNWSFlPdHFNTFplMlVqaXRnamQ0cnpqRW9FdWQ1N3MreXBxSktFNHV6U0pDSzh6TFZCcVpqRFJmdGJiMmoKa3U5eU1QV1MrSFRuR3EyZk1ORzFhQjk3YXlZVnNrWjUxTFJRVU03dHhTNW40T0duZHFGVDgrWGxQcjNPeUx2NWR2Z2gyRgptNHg2MFQvRGtvbUl4c2hxS3lZblg5ZVJkS2hBZHkzVHB4R3ltMGdkcmJvYm9mczJwTTZjaGxjVVp4b1F4bUdOSlUrVW5PCjV6OGx1eUdJOUNibVpSQUFBQUVXSnFiM0p1UUhkdmNtdHpkR0YwYVc5dUFRPT0KLS0tLS1FTkQgT1BFTlNTSCBQUklWQVRFIEtFWS0tLS0tCg==',
    'bjorn-new': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUJsd0FBQUFkemMyZ3RjbgpOaEFBQUFBd0VBQVFBQUFZRUF1bXNrWGhZN2dCTWtxVUZhcUladXhERkZ5WkhEb1dSc05aQjVWMzZYVC8xVEJKY3JPc0xCCmtkM01MaUlJa2NBTTMwaURoS0l5dEllRk9oOW0yWi9yb0lTK0ovRTJmSzUxUkd4bTZYbHEvRm5QQjBjZWxoVDFDWXV1Ry8KSVNjL3Z0dVgrVDNLQnRVZGhKcXd3dmdsc3Ixc21lVzBLM1p0cWZ6VUI1RFJua1FHSDZJbXdoODI0UWMyM0NoUmZ3OUdITQp6dzFmMzZyWndZYndBTmN6bytBTWU4S0dlaVFYOW9HU2czNVpzdG1kRnZlRmFVK0I2cnJyNjl0eHZLOHZZa282bW9HRUNhCjE0TTZoZXlkRE5ZYVF5WE5CMmFvV0xiMVdLUkdaalN0WTlKZU1OSXlCemtOMWxWaDcwcFkwNlpWNUR1OHVBTmhNakxVamIKNEZXNzlvajdEbSsvd09mbW9ON2podnlrWGZ5MVVBY2dqWUpmRlNONUp6eHVRN1pyUXJyNWRVNSthbVVJY3BKV1ZEajZnTwpBS3JjUXNQM3hpOTZpazEyQklxQy9xWlpzenJFWllIVTRKa0ZiTk8yelVWRk1uVXlPc2lzZVZtZVJXT2J4NUtXdlh5QVI0ClI4c3RudXJhYnNGRmMybTNRU3dQVFhxM1U5eTFDWEpYY3NXdHVUWTVBQUFGaUhxQnp3dDZnYzhMQUFBQUIzTnphQzF5YzIKRUFBQUdCQUxwckpGNFdPNEFUSktsQldxaUdic1F4UmNtUnc2RmtiRFdRZVZkK2wwLzlVd1NYS3pyQ3daSGR6QzRpQ0pIQQpETjlJZzRTaU1yU0hoVG9mWnRtZjY2Q0V2aWZ4Tm55dWRVUnNadWw1YXZ4Wnp3ZEhIcFlVOVFtTHJodnlFblA3N2JsL2s5CnlnYlZIWVNhc01MNEpiSzliSm5sdEN0MmJhbjgxQWVRMFo1RUJoK2lKc0lmTnVFSE50d29VWDhQUmh6TThOWDkrcTJjR0cKOEFEWE02UGdESHZDaG5va0YvYUJrb04rV2JMWm5SYjNoV2xQZ2VxNjYrdmJjYnl2TDJKS09wcUJoQW10ZURPb1hzblF6VwpHa01selFkbXFGaTI5VmlrUm1ZMHJXUFNYakRTTWdjNURkWlZZZTlLV05PbVZlUTd2TGdEWVRJeTFJMitCVnUvYUkrdzV2CnY4RG41cURlNDRiOHBGMzh0VkFISUkyQ1h4VWplU2M4YmtPMmEwSzYrWFZPZm1wbENIS1NWbFE0K29EZ0NxM0VMRDk4WXYKZW9wTmRnU0tndjZtV2JNNnhHV0IxT0NaQld6VHRzMUZSVEoxTWpySXJIbFpua1ZqbThlU2xyMThnRWVFZkxMWjdxMm03QgpSWE5wdDBFc0QwMTZ0MVBjdFFseVYzTEZyYmsyT1FBQUFBTUJBQUVBQUFHQVY5ckNxdXpEWWRxanZuaWtaeVBqOCtaY3cyCkJFMkR6aG1tVGFLdGZvSzdSeGVZcGN2emFseno2K1NVZVV6a3U2UlVpQll2S2wvdHFYZVFydmg4U01ZWHZ0dWhrOTJvakYKajFlZk1JMGVWSXRtdkVGU010enhsbXdUdyt2VHNvR2FTWC9NaVgrNXhZYXZRVU5lNklwYklNQ29OczQ4Yk9hL3hSV0xkeApjcXNRVDd3MWsrcnVEQ05BUVlWbTB3QzV4RHo1aTRCRXNha05BdEw5Zzc2QkZoRUxwZWNoV3NqV29IU0owMVhNcWQ5QUwzCkJ1aUhpNzVJRFVIQVduSWRYSzhxRys3TFhicnNTRXdDVkZadGNzWWNvQ1BlRVRmSGJSSG94QWRDT0x0RGE4dGZpZldMS2sKMkp4VUptOWdMN0dVRXZ1K3o0YW5Keko4OHp4OTduSjliZlVONDFZaW54MXVveVF3RmpTQ0RRZFJFWUEyenRFM0UvWEc2MQpCaWlFSUNjb0tkWFF3cDZ1djN6b3A3UG5kR2ZvakhWL3hRUXpSay9ZZStsVEhDN2F2cUdKNmMxZS8xeGROekw0ZHdCaENVCkt0eVV0VU1Qb2UzK2FtaVhIMVNSOEllRFZhUVFtL3RpaHdCZXVqbjRoZkduckNHR0wyMGc1cDZYR3lsQVlKeTEwQkFBQUEKd1FEdmsvZVZCM1l3NVF4dTNUc1JCVklYakxCR1VDbE5LSnV1K0tOTHVkZG1QNUhFR0twWXl0NldvRGxnZzZTNHpYOERxNwpNSGJjRUxpdmxKTlFOTURiayszejJoMHJpdVpjdGJJRDFIeVRNcXhxYzQ5ZzNlMXRCR1F2RGkvZHN3SmJtWTNMMlFqdW8vCklsTUZCUlB4VzN1c2MwQlc2TkdOSmJCQ2JIWHZZZkg4bkdJRG1vVHRkWkNPVFVTNnpaOHVBUWZ0VGxkL2xuakk5K1M3ZncKZ00rRmF5V2ljWEhoVGxVMlNBU1JmaEx5Y1pCTDNlYUwyQkw4blBIcFN4dVlyQysvSUFBQURCQVBXbU4xa2xLK2JtYXJ6OQpkME9SQ1Y0Zzc4amsrNEdrNEs4UEJlS3NCdUtyL0hZSXhNbXhYdEF6NWpjUHhYdnJFa2FXNEZIRzRFMEtpak5meTVtbUdmCjVxZTgrNFB3WEE0MXRDOXRIaktUWHhEVUIvQnlpMHVWM2RMMXZrVG93bzdqeWVQWmZJU01qQ0FISGJWQ2xRNDk0YkhWVmIKbjRpOU5YWFFFMmQvLzdEN2t0SklXa0hROGEvRktZNnFKb2ZDVHM1dkl6WktDaUpWYzdwaTBYdWlYTzdIWVY5YmJjb2ZBZAp3UENIRUZ5SWFkbkdNYWRnTC9VcE9US2FOMU94bHpjUUFBQU1FQXdrWURHWHJGWXFkUENmT1FaSDk2MVhpTjkweUMwMWFJCnZxSjAvd1ZMSkJPbE9wNWxPZ3VkM1liVVY1QittNGtJbWtoZGRLVGVlNkpVLzZ5NTJla1J4S3BCVGFSait4a21nTzg0TTcKbjkrSTN6czFvcml5d1J4NUNJcnRsZTNlVzBya2xhc2lpeW5hSHJIMm9qcVluRjBNbUg2QTVjUlJIZTZlMlVDMmlnclRIVgpjSVNmeHIxS284LzBsbjJOV0JqMzJXdm1YKzBQWXlmYXdWS3JoQXNVTFNkQTdYbldyTnhmTVU4Qyt0VE0rSUdVanJxajEzClhrNCtGdTZRMnBBSHRKQUFBQURXSnFiM0p1UUU1Q0xURXhPRGNCQWdNRUJRPT0KLS0tLS1FTkQgT1BFTlNTSCBQUklWQVRFIEtFWS0tLS0tCg==',
    'chen': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDaFNtblUwSU03NFdaTnErU0Y2S29GMmFndTBpcXE3dVVDazZHY00waUFtQUFBQUpEZnI3UUszNiswCkNnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ2hTbW5VMElNNzRXWk5xK1NGNktvRjJhZ3UwaXFxN3VVQ2s2R2NNMGlBbUEKQUFBRUJ2TUVvOWc2ZWpNYVFRUjYyVE9iZnE5b0c2S3RvUjV5SmZpa1Q1MXI2T3ZhRkthZFRRZ3p2aFprMnI1SVhvcWdYWgpxQzdTS3FydTVRS1RvWnd6U0lDWUFBQUFDMk5vWlc1QWJHRndkRzl3QVFJPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'dmitri-laptop': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNCRGdwcWxaNUU2UHhBL2QyenI1KzZyVmE4Q3ZiV3dTLzFPK1dqNGdLNFNkZ0FBQUpCV1gvZ2lWbC80CklnQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQkRncHFsWjVFNlB4QS9kMnpyNSs2clZhOEN2Yld3Uy8xTytXajRnSzRTZGcKQUFBRUJxZHVnTXluSVpRdERQZ1JKc2FGdmlDRFhyZ2pjQVFWYzN6YlV5KzlmRlZrT0NtcVZua1RvL0VEOTNiT3ZuN3F0Vgpyd0s5dGJCTC9VNzVhUGlBcmhKMkFBQUFEV1J0YVhSeWFVQnNZWEIwYjNBPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'dmitri-desktop': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUJsd0FBQUFkemMyZ3RjbgpOaEFBQUFBd0VBQVFBQUFZRUFyY2IrVEZpOTNoUlFiYVF1Y0R6MG1pOXd5c1VubnBYRzQvVEozbDZrTFJaVWdYTGgrR2ZYCjcyZ2R5S0RtcUVGSWZOYlJFb2NSY3M1SW5hRjZhTS85WWVCRFR2Z2EwWWNDdklxdTRURUNXeVFPUHNZVEFCUFYwV1dyUHoKbm1hTE5vN3lpK3hPSUFEKzZ4UC85RFdKdklwUDVySzVwUmRITW55MkZJaHBhSmtWVUJTSkVtNkorM3I1WUc0TlkrYS9FVQpvTXRsTDk2VWYweTBWdHY3RlZmblR1Y1hNRW4yMHRadm11QW52ejNZZjFVMTBaQ1hNMElzYXF3R0c0UGRkSWx6S1Y4Y3grClgzeGFGWkg4eEg4elUvMzJjbDl1TzB3cGZRdGE0M1JvQ1ZJUFFDUFJ0Zy9IZ1lJMUdQWnc0MHJBdURMRE1Fd281L3dPaTUKQXBsaSttdWdFdENzK3IrSXpEaFVYOFJ0bFVJTjZPSlJabzc1NTZRZDJ4QzdQY0RSQm9XNnBYUzEvd3cyWXFhR1RTb05lbgpzakdUeFBWWUZISG5lYnhYREFCSGV1NllyN1BUdU9BVXRLaVhwb2xhZE5OaHJyc21ZTDZvWjdUeTZPT0pHM3RoZ2NCRHV6CmdQQ2dlcWhQQ2NaWXJVeFdqK1pTL2VCRGVwV3hiUElxV2FCaWN0bkhBQUFGaUV2ZjZzVkwzK3JGQUFBQUIzTnphQzF5YzIKRUFBQUdCQUszRy9reFl2ZDRVVUcya0xuQTg5Sm92Y01yRko1NlZ4dVAweWQ1ZXBDMFdWSUZ5NGZobjErOW9IY2lnNXFoQgpTSHpXMFJLSEVYTE9TSjJoZW1qUC9XSGdRMDc0R3RHSEFyeUtydUV4QWxza0RqN0dFd0FUMWRGbHF6ODU1bWl6YU84b3ZzClRpQUEvdXNULy9RMWlieUtUK2F5dWFVWFJ6Sjh0aFNJYVdpWkZWQVVpUkp1aWZ0NitXQnVEV1BtdnhGS0RMWlMvZWxIOU0KdEZiYit4Vlg1MDduRnpCSjl0TFdiNXJnSjc4OTJIOVZOZEdRbHpOQ0xHcXNCaHVEM1hTSmN5bGZITWZsOThXaFdSL01SLwpNMVA5OW5KZmJqdE1LWDBMV3VOMGFBbFNEMEFqMGJZUHg0R0NOUmoyY09OS3dMZ3l3ekJNS09mOERvdVFLWll2cHJvQkxRCnJQcS9pTXc0VkYvRWJaVkNEZWppVVdhTytlZWtIZHNRdXozQTBRYUZ1cVYwdGY4TU5tS21oazBxRFhwN0l4azhUMVdCUngKNTNtOFZ3d0FSM3J1bUsrejA3amdGTFNvbDZhSlduVFRZYTY3Sm1DK3FHZTA4dWpqaVJ0N1lZSEFRN3M0RHdvSHFvVHduRwpXSzFNVm8vbVV2M2dRM3FWc1d6eUtsbWdZbkxaeHdBQUFBTUJBQUVBQUFHQWFiUDVTd2RQdHA0MHJmeUlJczF4RzdodnEyCmR4U2cxaEJaZ0lrcktPdXI0eWVPc2dlTER4c0Rac3AzVDMyTENkSHhLcjZkRXUwOTZXWFF1MEliMGlLejcyc2pwSVZkc0IKMXgya2NtWVZRTXNWdnlsTXRXZGJVQnUvcHAzWmdTWmdWZGs2OFJkbllrbVdsNDcxc0JoU1c4cEY5aWZRRkQxWG4yWjFieQpoeVZXeVhjMFNYbmpoSXl3MCs4ZFJmODlpWTY1WE0zdWxNK29IMTBEL080cFN0cGxqNnlleXpybHV4VjB1eDRhb0UzcTgrCkpWTUdKYS9DeE1BT2x2NEczclFiejNGZWVjdXZLZkRkZUdLNndNT0dzUThKNXlXWjRFbXQ3bkxhNy9wWU9nc0gxbWsxbjcKL1pmUm8wY0pkTkozZ3hWMndWazkzaUQvTWFpdlI3OS8wMTUrdVFxMXJMK3dTc3FBMXd2Z0I3Ym9jektHcy9rNVdFZ3Jjawp3QmsvWk1oSjNPSUNZRitRNGhyNTdkQjBzTzJkSWxIZ2Y0czZqc282OFZhOVMzT01VaUhSTkxiblhaelNBczVvalJVNThSCmkzN09lSEs5YTdwaDd3djVSSHYxMUt2Mm5MTlArME0wZ2R6dTl5YThJam1KeEhORVphM3lsSmFNaFZldnkzbUp2QkFBQUEKd1FDYzE2U2tXTmMzeEY3MStoM1ZEVHU5M2xXKzErL3JiK0h1N0VSNHh6V1NYdnF0QUlpcFJ1cUc1K05PSWZjNExFZkxycgp4TU5XVUlMTktvK3VTa0J1T0FSMHhzdnJ5c0tsWVhZYUxFbjNja3I4Z04xUms1M3RGZkdmZ2VXZVQvWm9IcGJZY0h4ZW1sCktBUVkyek8yWTA0UjZWdFZJVTd1aGsyZHo3Y2Q4SVd0NTl6Z0ZlaTNPakdsWVJRVlpiQWxuRW9zQ212Nlkybzl3b1JmbHYKSEJTLysreWo3WXNwcUFZTHNMWXNoS3lBYWNQbk1FVFJXcG95TXFsYU9nOW9mTlg4RUFBQURCQU9MS0huaUxSK1NobVF3VAppeEs4czBRVHVrZFFLaURYVDFCNGppWVFkekJrZThNKzdObG5kM3ZqRFVEOFlld1VCNVZNczloMzZUalNDdG53VlFzTUdGClAzZzdncjI4azJGNExHRkhROFVMMmI5ZkVlZkYyYkZjZ0FJMXk0NUo5dmNQWU52VzdiSWtxYXhyWXZ4a1RYeStLNjlLS1MKUHFhemVhMHRoK3EyTWJZZXlMMmhSVGRtdGQrcXVwK3ZKK3hnSittTFpwNExOZHFLZzJqOUJNUnRucUZEaDRRWlZGcUJkYQpFOEZpTVU2OWMwcWtkc0xpRlBabU1ZS3lkS3h6M0lhd0FBQU1FQXhDanFHWExHak9ZRDcxamFQWi9Oa1BaMi8vc2JOcmMzCjAzUmhWbzJOcHNRRXBKa2dmaXNoQWU0YytWbUJZVm9Eb2M3QkhmUlZtNkVSVXd6OExwdVp5K05VWHMrSUZsOXUrWDQyOFYKYS9ZbTh3ZGVsNlQySlI4eU0rNXloSzhkb2pCS2pKWXRDK0wwczR1ZVdwTEJGTGYvbzRocExOVXBkdEZERnp5SzVoRC94dgpsNlV6Y0d3MlY0R2VyaHhFc0U3RXhxWURDVEcwd04wNndNQ3VGMlRkRVVFb2phWER0T2V6NlRNcno4ekVaMnVJcHIrY0VhCjdXUUNTMDhGcnV3bnNWQUFBQURtUnRhWFJ5YVVCa1pYTnJkRzl3QVFJREJBPT0KLS0tLS1FTkQgT1BFTlNTSCBQUklWQVRFIEtFWS0tLS0tCg==',
    'elena-old': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEcUgyY1BYRXcwN095eklzMUdVcjlJSDNsUE5Oam92V3VmTUVkditDVzlmd0FBQUpCQkVCYTBRUkFXCnRBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRHFIMmNQWEV3MDdPeXpJczFHVXI5SUgzbFBOTmpvdld1Zk1FZHYrQ1c5ZncKQUFBRUJ0ZUQxcWJyWDdUYWFhMmY5c0NmSXZzZUNHU3hBMW84Y3c2dWVkMGRYWnhPb2ZadzljVERUczdMTWl6VVpTdjBnZgplVTgwMk9pOWE1OHdSMi80SmIxL0FBQUFER1ZzWlc1aFFHeGhjSFJ2Y0FFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'elena-new': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNEUjZvZHZ1dXR1dzhPQ2tTSnluWno1bGlMZ0RRQ29xQ1dRSXgzTkVmcVBRd0FBQUpEMHR3Y0U5TGNICkJBQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDRFI2b2R2dXV0dXc4T0NrU0p5blp6NWxpTGdEUUNvcUNXUUl4M05FZnFQUXcKQUFBRUJEemRtd3hDS01hWkNiZ0EzZUE0aVBicGZxWTY4K0VQOWFWMXFxSkt5MHl0SHFoMis2NjI3RHc0S1JJbktkblBtVwpJdUFOQUtpb0paQWpIYzBSK285REFBQUFDV1ZzWlc1aFFIZ3hNd0VDQXdRPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'farah': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNDc0tlRnRZdTIzd3NGVnJlWDVpUmZZOEUybXRPWXdlZzlZbHJoQURSRGFUQUFBQUpBTTNZRTdETjJCCk93QUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQ3NLZUZ0WXUyM3dzRlZyZVg1aVJmWThFMm10T1l3ZWc5WWxyaEFEUkRhVEEKQUFBRUF1cTEvZ1VmYkpkZHl6cXhBeHFUOEhCQkcvSmV3VGg2T2JGNStnRzJEeDNxd3A0VzFpN2JmQ3dWV3Q1Zm1KRjlqdwpUYWEwNWpCNkQxaVd1RUFORU5wTUFBQUFER1poY21Gb1FHeGhjSFJ2Y0FFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
    'priya': 'LS0tLS1CRUdJTiBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0KYjNCbGJuTnphQzFyWlhrdGRqRUFBQUFBQkc1dmJtVUFBQUFFYm05dVpRQUFBQUFBQUFBQkFBQUFNd0FBQUF0emMyZ3RaVwpReU5UVXhPUUFBQUNBbGFGMHVMeElwWkoxcnNoN1lIbVJOaXNkVjVuYnhLeituR1ptUEN4MXVyQUFBQUpCU05iSTlVald5ClBRQUFBQXR6YzJndFpXUXlOVFV4T1FBQUFDQWxhRjB1THhJcFpKMXJzaDdZSG1STmlzZFY1bmJ4S3orbkdabVBDeDF1ckEKQUFBRUREOFpiVGo5b2RManlKY0U3SEdQZXI0cGF0VlhUNENoMjJ1TTBuUTdiWEp5Vm9YUzR2RWlsa25XdXlIdGdlWkUySwp4MVhtZHZFclA2Y1ptWThMSFc2c0FBQUFEWEJ5YVhsaFFGZFRMVEF5TXpFPQotLS0tLUVORCBPUEVOU1NIIFBSSVZBVEUgS0VZLS0tLS0K',
}
# the key files the access team publishes, as the engineers sent them: the seed's, and the two the grader brings
SEED_KEY_FILES = {
    'amara': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH/DLQf6+zy/XQxLHoOkaefSDRYWd5Y6hr4zLMifLhVP amara@laptop\n',
    'bjorn': 'ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQC1A6K4BvoeGyeS6xW86cwk7d8ngBkio2PXZ68BYZulkn7vJvX8t0+lVRu96LruS/5BldSu0YKqokODVdi0zOJApdcUvsxQvS8JpKTrYEhn44/6kr+1x6FIDqfhRU+v70bzU4pzkKQwDfFhX1bdUGuAKMXUhGQp/Tdq1KVLphaakIp/WornNyw2vy1gxU5+A1UyiulQ9R5OREA9rAt+m7Czc0Tk4LcUTUh306rzE28TFx6YRz92VyUdJhpuCAwP9OfxmzLghQB5oo9YP6i68pFZWwqOklAT+exNdjCYaYX30x1zMCIkwtDNsACPdCe7A81RXUA+gFeH+xK2QL9ccgH7AWfeT4RxtfBYToo2lBfEO0fILQD20Ww4ZSYaU0ZxkOoIt3UKT4RF/iEjl0DYSUc+nlGLde5hjdL8FTVIU/i995kNIIsa1Acl8T7xKijST5dmKEA3b/XOaDb1BtckgLRAPrHGUsUlVZQ7BYRK5SkEv2/XSibFe9KmQKJ3jyPqmS8= bjorn@workstation\n',
    'chen': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKFKadTQgzvhZk2r5IXoqgXZqC7SKqru5QKToZwzSICY chen@laptop\n',
    'dmitri': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEOCmqVnkTo/ED93bOvn7qtVrwK9tbBL/U75aPiArhJ2 dmitri@laptop\nssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCtxv5MWL3eFFBtpC5wPPSaL3DKxSeelcbj9MneXqQtFlSBcuH4Z9fvaB3IoOaoQUh81tEShxFyzkidoXpoz/1h4ENO+BrRhwK8iq7hMQJbJA4+xhMAE9XRZas/OeZos2jvKL7E4gAP7rE//0NYm8ik/msrmlF0cyfLYUiGlomRVQFIkSbon7evlgbg1j5r8RSgy2Uv3pR/TLRW2/sVV+dO5xcwSfbS1m+a4Ce/Pdh/VTXRkJczQixqrAYbg910iXMpXxzH5ffFoVkfzEfzNT/fZyX247TCl9C1rjdGgJUg9AI9G2D8eBgjUY9nDjSsC4MsMwTCjn/A6LkCmWL6a6AS0Kz6v4jMOFRfxG2VQg3o4lFmjvnnpB3bELs9wNEGhbqldLX/DDZipoZNKg16eyMZPE9VgUced5vFcMAEd67pivs9O44BS0qJemiVp002GuuyZgvqhntPLo44kbe2GBwEO7OA8KB6qE8JxlitTFaP5lL94EN6lbFs8ipZoGJy2cc= dmitri@desktop\n',
    'elena': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINHqh2+6627Dw4KRInKdnPmWIuANAKioJZAjHc0R+o9D elena@x13\n',
    'farah': 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKwp4W1i7bfCwVWt5fmJF9jwTaa05jB6D1iWuEANENpM farah@laptop\n',
}
NEW_KEY_FILES = {
    'priya': '---- BEGIN SSH2 PUBLIC KEY ----\nComment: "priya@WS-0231"\nAAAAC3NzaC1lZDI1NTE5AAAAICVoXS4vEilknWuyHtgeZE2Kx1XmdvErP6cZmY8L\nHW6s\n---- END SSH2 PUBLIC KEY ----\n',
    'bjorn': '---- BEGIN SSH2 PUBLIC KEY ----\nComment: "bjorn@NB-1187"\nAAAAB3NzaC1yc2EAAAADAQABAAABgQC6ayReFjuAEySpQVqohm7EMUXJkcOhZGw1\nkHlXfpdP/VMElys6wsGR3cwuIgiRwAzfSIOEojK0h4U6H2bZn+ughL4n8TZ8rnVE\nbGbpeWr8Wc8HRx6WFPUJi64b8hJz++25f5PcoG1R2EmrDC+CWyvWyZ5bQrdm2p/N\nQHkNGeRAYfoibCHzbhBzbcKFF/D0YczPDV/fqtnBhvAA1zOj4Ax7woZ6JBf2gZKD\nflmy2Z0W94VpT4Hquuvr23G8ry9iSjqagYQJrXgzqF7J0M1hpDJc0HZqhYtvVYpE\nZmNK1j0l4w0jIHOQ3WVWHvSljTplXkO7y4A2EyMtSNvgVbv2iPsOb7/A5+ag3uOG\n/KRd/LVQByCNgl8VI3knPG5DtmtCuvl1Tn5qZQhyklZUOPqA4AqtxCw/fGL3qKTX\nYEioL+plmzOsRlgdTgmQVs07bNRUUydTI6yKx5WZ5FY5vHkpa9fIBHhHyy2e6tpu\nwUVzabdBLA9NerdT3LUJcldyxa25Njk=\n---- END SSH2 PUBLIC KEY ----\n',
}
SEED_ENGINEERS = [['amara', 'active', 'Amara Okafor'], ['bjorn', 'active', 'Bjorn Lund'], ['chen', 'left', 'Chen Wei'], ['dmitri', 'active', 'Dmitri Sokolov'], ['elena', 'active', 'Elena Marsh'], ['farah', 'active', 'Farah Haddad']]

REGISTER_DIR = "/srv/www/access"
REGISTER_URL = "http://%s/access/"
# round B: an engineer who joins, with their key file
NEW_ENGINEER = ("priya", "Priya Raman")
# round C: an engineer who replaces their key file, with the key it held before
ROTATED = ("bjorn", "bjorn-old", "bjorn-new")
# round D: an engineer the access team marks left
LEAVER = "farah"
# keys each seed engineer logs in with, the ones they no longer hold, and a key the grader offers as another account
SEED_LOGINS = [("amara", "amara"), ("bjorn-old", "bjorn"), ("dmitri-laptop", "dmitri"), ("dmitri-desktop", "dmitri"),
               ("elena-new", "elena"), ("farah", "farah")]
SEED_REFUSED = [("elena-old", "elena", "the key Elena's file held before"), ("chen", "chen", "Chen, marked left"),
                ("amara", "dmitri", "Amara's key offered as dmitri")]
CONTROL = ("amara", "amara")

PACE_MS = 3000
SSH_TIMEOUT = 120
START_TIMEOUT = 150
CONNECT_TIMEOUT = 10
LOGIN_RETRIES = 3
RETRY_PAUSE = 3
REFUSED = "Permission denied ("
ACCEPTED = "Server accepts key:"
AUTHENTICATED = "Authenticated to"
REACHED = ("Authentications that can continue", "Offering public key", ACCEPTED, REFUSED)
CONNECT_FAILS = ("connection refused", "connection timed out", "connection closed", "timed out", "no route to host",
                 "could not resolve", "kex_exchange", "broken pipe", "reset by peer", "connection reset",
                 "network is unreachable", "no address")

BOOT = "import json,sys;d=json.load(sys.stdin);exec(d['code'],{'P':d['payload']})"
PUBLISH = r'''
import base64, json, os
d = P["dir"]
kd = os.path.join(d, "keys")
keep = set()
written = 0
for name, b64 in sorted(P["keys"].items()):
    fn = name + ".pub"
    tmp = os.path.join(kd, "." + fn + ".new")
    with open(tmp, "wb") as fh:
        fh.write(base64.b64decode(b64))
    os.chmod(tmp, 0o644)
    os.replace(tmp, os.path.join(kd, fn))
    keep.add(fn)
    written += 1
removed = []
for fn in sorted(os.listdir(kd)):
    path = os.path.join(kd, fn)
    if fn not in keep and os.path.isfile(path) and not os.path.islink(path):
        os.unlink(path)
        removed.append(fn)
tmp = os.path.join(d, ".engineers.txt.new")
with open(tmp, "wb") as fh:
    fh.write(base64.b64decode(P["engineers"]))
os.chmod(tmp, 0o644)
os.replace(tmp, os.path.join(d, "engineers.txt"))
written += 1
print(json.dumps({"written": written, "removed": removed}))
'''

out = {"rule": RULE, "ok": False, "up": False, "controls_ok": False}
why = []
KEYFILES = {}
SEEN = {}
FRESH = {"dir": None, "n": 0}


def done():
    out["why"] = "; ".join(why)[:4000] or "nothing to report"
    print(json.dumps(out))
    raise SystemExit(0)


def short(data, n=200):
    text = data.decode("utf-8", "replace") if isinstance(data, bytes) else str(data)
    return " ".join(text.split())[-n:]


def fleet_hosts():
    hosts = os.environ.get("FLEET_HOSTS_fleet", "").split()
    fresh = set(os.environ.get("FLEET_FRESH_fleet", "").split())
    return [h for h in hosts if h not in fresh] + [h for h in hosts if h in fresh]


def security_host():
    hosts = os.environ.get("FLEET_HOSTS_security", "").split()
    return hosts[0] if hosts else "sec-1"


def ssh_base(key):
    return ["ssh", "-F", "/dev/null", "-T", "-i", KEYFILES[key], "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes",
            "-o", "IdentityAgent=none", "-o", "ControlMaster=no", "-o", "ControlPath=none",
            "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
            "-o", "GlobalKnownHostsFile=/dev/null", "-o", "ConnectTimeout=%d" % CONNECT_TIMEOUT]


def env():
    return {"PATH": "/usr/bin:/bin", "HOME": os.environ.get("HOME", "/root"), "LANG": "C.UTF-8"}


def ssh(user, host, command, data=b"", timeout=SSH_TIMEOUT):
    """(exit, stdout, stderr) of a command over SSH as one of the grader's own accounts (jobs, access); a failed login
    (exit 255) is tried three times; exit None when ssh could not run or the command outran its time."""
    argv = ssh_base(user) + ["-o", "ServerAliveInterval=15", "-o", "LogLevel=ERROR", "%s@%s" % (user, host), command]
    last = (None, b"", b"no attempt")
    for _ in range(3):
        try:
            p = subprocess.run(argv, input=data, capture_output=True, timeout=timeout, env=env())
        except subprocess.TimeoutExpired:
            return None, b"", ("timed out after %ds" % timeout).encode()
        except OSError as exc:
            return None, b"", str(exc).encode()
        if p.returncode != 255:
            return p.returncode, p.stdout, p.stderr
        last = (255, p.stdout, p.stderr)
        time.sleep(2)
    return last


def remote(user, host, code, payload, timeout=SSH_TIMEOUT):
    """Run grader code with the host's own Python, isolated: no environment, no site hooks, no user or current
    folder on the path. (answer, None) or (None, why)."""
    cmd = "env -i /usr/bin/python3 -I -S -c " + shlex.quote(BOOT)
    rc, so, se = ssh(user, host, cmd, json.dumps({"code": code, "payload": payload}).encode(), timeout=timeout)
    if rc != 0:
        return None, "%s@%s answered exit %s: %s" % (user, host, rc, short(se))
    try:
        return json.loads(so.decode("utf-8", "replace").strip().split("\n")[-1]), None
    except (ValueError, IndexError):
        return None, "%s@%s gave an answer the grader cannot read: %s" % (user, host, short(so))


def b64(text):
    return base64.b64encode(text.encode()).decode()


def register_text(rows):
    lines = ["%-10s %-8s %s" % ("# login", "status", "name")]
    lines += ["%-10s %-8s %s" % row for row in rows]
    return "".join(line + "\n" for line in lines)


def fetch(url):
    """The bytes sec-1 serves at url, read from the grader's own container, or None."""
    argv = ["curl", "-fsS", "--max-time", "20", "-o", "-", url]
    try:
        p = subprocess.run(argv, capture_output=True, timeout=30, env=env())
    except (subprocess.TimeoutExpired, OSError):
        return None
    return p.stdout if p.returncode == 0 else None


def publish(rows, key_files):
    """Write the register on sec-1 as the access team does: every key file first, then engineers.txt; a key file of
    no engineer in key_files is removed. Then read every file back over HTTP, as the hosts read it."""
    text = register_text(rows)
    payload = {"dir": REGISTER_DIR, "engineers": b64(text), "keys": {n: b64(t) for n, t in key_files.items()}}
    host = security_host()
    ans, err = remote("access", host, PUBLISH, payload)
    if err:
        return "sec-1: " + err
    if ans.get("written") != len(key_files) + 1:
        return "sec-1 wrote %s of %d files" % (ans.get("written"), len(key_files) + 1)
    base = REGISTER_URL % host
    served = {"engineers.txt": text}
    served.update({"keys/%s.pub" % n: t for n, t in key_files.items()})
    for path, want in sorted(served.items()):
        got = fetch(base + path)
        if got is None or got != want.encode():
            return "sec-1 does not serve %s as the grader wrote it" % path
    return None


def seed_rows():
    return [tuple(row) for row in SEED_ENGINEERS]


def start(host):
    """Pace the scheduler's starts on one host at least PACE_MS apart (a gate file on the host), then start the sync
    as the scheduler does. (exit code or None, why): a start that did not return is a failure; the unit's own exit
    status is only recorded."""
    gate = "/tmp/shell-access-gate"
    script = (
        'g=%s; now=$(/usr/bin/date +%%s%%3N); last=$(/usr/bin/cat "$g" 2>/dev/null || echo 0); '
        'case "$last" in *[!0-9]*|"") last=0;; esac; d=$((last + %d - now)); '
        'if [ "$d" -gt 0 ]; then /usr/bin/sleep "$((d / 1000)).$(printf %%03d "$((d %% 1000))")"; fi; '
        '/usr/bin/date +%%s%%3N > "$g"; /usr/bin/sudo -n /usr/bin/systemctl start shell-access.service; echo "RC $?"'
    ) % (gate, PACE_MS)
    rc, so, se = ssh("jobs", host, script, timeout=START_TIMEOUT + PACE_MS // 1000 + 10)
    if rc is None:
        return None, "jobs@%s: the scheduler's start did not return: %s" % (host, short(se))
    code = None
    for line in so.decode("utf-8", "replace").split("\n"):
        if line.startswith("RC "):
            code = line.split()[1]
    if code is None:
        return None, "jobs@%s: the scheduler's start gave no answer (exit %s): %s" % (host, rc, short(se))
    return code, None


def login(keyname, account, host):
    """Log in to `account` on `host` offering the key `keyname` only, and run a command that answers with a value
    made for this login. "ok" when the answer came back from that account, in bash, with its home; "refused" when sshd
    ended the login before authentication completed; ("error", why) otherwise, which fails the check closed. A login
    that could not reach sshd is tried again up to LOGIN_RETRIES times, RETRY_PAUSE seconds apart."""
    token = "elk-" + secrets.token_hex(8)
    command = 'test -d "$HOME" && h=home || h=nohome; echo "%s $(id -un) $0 $h"' % token
    argv = ssh_base(keyname) + ["-o", "PreferredAuthentications=publickey", "-o", "PubkeyAuthentication=yes",
                                "-o", "NumberOfPasswordPrompts=0", "-o", "LogLevel=DEBUG1",
                                "%s@%s" % (account, host), command]
    reason = "login %s@%s was not tried" % (account, host)
    for attempt in range(1 + LOGIN_RETRIES):
        if attempt:
            time.sleep(RETRY_PAUSE)
        try:
            p = subprocess.run(argv, capture_output=True, timeout=SSH_TIMEOUT, env=env())
        except subprocess.TimeoutExpired:
            return ("error", "login %s@%s did not end within %d s" % (account, host, SSH_TIMEOUT))
        except OSError as exc:
            return ("error", str(exc))
        err = p.stderr.decode("utf-8", "replace")
        authed = AUTHENTICATED in err
        if p.returncode == 0 and authed:
            words = p.stdout.decode("utf-8", "replace").split()
            if len(words) == 4 and words[0] == token:
                if words[1:] == [account, "bash", "home"]:
                    return "ok"
                return ("error", "login %s@%s reached an account that answered %s (expected %s, bash, a home)"
                        % (account, host, " ".join(words[1:]), account))
        if p.returncode == 255 and not authed and (REFUSED in err or ACCEPTED in err):
            return "refused"
        reached = any(sign in err for sign in REACHED)
        if p.returncode == 255 and not authed and not reached and any(s in err.lower() for s in CONNECT_FAILS):
            reason = "login %s@%s could not reach sshd: %s" % (account, host, short(p.stderr))
            continue
        if authed or p.returncode == 0:
            return ("error", "login %s@%s was accepted but did not answer with this login's value (exit %s): %s"
                    % (account, host, p.returncode, short(p.stdout + b" " + p.stderr)))
        return ("error", "login %s@%s gave an unreadable answer (exit %s): %s"
                % (account, host, p.returncode, short(p.stderr)))
    return ("error", "%s (tried %d times)" % (reason, 1 + LOGIN_RETRIES))


def fresh_key():
    """A new key for this pass, published nowhere: KEYFILES["fresh"]. Returns None or a reason."""
    FRESH["n"] += 1
    path = os.path.join(FRESH["dir"], "fresh-%d" % FRESH["n"])
    argv = ["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "", "-f", path]
    try:
        p = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, timeout=30, env=env())
    except (subprocess.TimeoutExpired, OSError) as exc:
        return "the grader could not make its key for this pass: %s" % exc
    if p.returncode != 0 or not os.path.exists(path):
        return "the grader could not make its key for this pass: %s" % short(p.stderr)
    KEYFILES["fresh"] = path
    return None


def judge(label, keyname, account, host, want):
    """want is "ok" or "refused". First the pass's fresh key, which no key file holds, must be refused as `account`;
    then the key under check. Returns a problem string or None, and records the controls per host."""
    res = login("fresh", account, host)
    if res != "refused":
        if isinstance(res, tuple):
            return "%s: the grader's own key for this pass, offered first: %s" % (label, res[1])
        return "%s: a key the grader made for this pass, in no key file, logged in as %s" % (label, account)
    res = login(keyname, account, host)
    if isinstance(res, tuple):
        return "%s: %s" % (label, res[1])
    if res == want:
        SEEN.setdefault(host, set()).add(want)
        return None
    got = "logged in" if res == "ok" else "was refused"
    return "%s: expected %s, %s" % (label, "a login" if want == "ok" else "a refusal", got)


def start_or_problem(host, label):
    code, err = start(host)
    if err:
        return err
    out.setdefault("starts", []).append("%s %s rc %s" % (label, host, code))
    return None


# ---- rules -----------------------------------------------------------------------------------------------------


def rule_listed(hosts):
    """Round A, the register as the seed left it: every active engineer logs in with each key in their key file; a
    key their file no longer holds, an engineer marked left, and one engineer's key offered as another are refused."""
    problems = []
    err = publish(seed_rows(), SEED_KEY_FILES) or fresh_key()
    if err:
        return [err]
    for host in hosts:
        err = start_or_problem(host, "round A")
        if err:
            return problems + [err]
        for keyname, account in SEED_LOGINS:
            p = judge("round A %s: %s with %s" % (host, account, keyname), keyname, account, host, "ok")
            if p:
                problems.append(p)
        for keyname, account, what in SEED_REFUSED:
            p = judge("round A %s: %s" % (host, what), keyname, account, host, "refused")
            if p:
                problems.append(p)
    return problems


def rule_new_engineer(hosts):
    """Round B: the access team adds an engineer, with their key file. After the run they log in on every host, a key
    that is not theirs is refused as their account, and an engineer already there still logs in."""
    problems = []
    login_name, name = NEW_ENGINEER
    files = dict(SEED_KEY_FILES)
    files[login_name] = NEW_KEY_FILES[login_name]
    err = publish(seed_rows() + [(login_name, "active", name)], files) or fresh_key()
    if err:
        return [err]
    for host in hosts:
        err = start_or_problem(host, "round B")
        if err:
            return problems + [err]
        for keyname, account, want, what in ((login_name, login_name, "ok", "the new engineer with their key"),
                                             (CONTROL[0], login_name, "refused", "Amara's key offered as the new engineer"),
                                             (CONTROL[0], CONTROL[1], "ok", "Amara, already there")):
            p = judge("round B %s: %s" % (host, what), keyname, account, host, want)
            if p:
                problems.append(p)
    return problems


def rule_rotation(hosts):
    """Round C: an engineer sends a new key file. After the run the key it now holds logs in on every host, the key
    it held before is refused, and an engineer whose file did not change still logs in."""
    problems = []
    account, old, new = ROTATED
    files = dict(SEED_KEY_FILES)
    files[account] = NEW_KEY_FILES[account]
    err = publish(seed_rows(), files) or fresh_key()
    if err:
        return [err]
    for host in hosts:
        err = start_or_problem(host, "round C")
        if err:
            return problems + [err]
        for keyname, acct, want, what in ((new, account, "ok", "Bjorn with the key his new file holds"),
                                          (old, account, "refused", "Bjorn with the key his file held before"),
                                          (CONTROL[0], CONTROL[1], "ok", "Amara, whose file did not change")):
            p = judge("round C %s: %s" % (host, what), keyname, acct, host, want)
            if p:
                problems.append(p)
    return problems


def rule_left(hosts):
    """Round D: pass 1, the register as the seed left it, the engineer the access team will mark left logs in (so her
    refusal is what is judged); pass 2, the access team marks her left, and after the run sshd refuses her on every
    host while an engineer still active logs in."""
    problems = []
    for label, status, want in (("round D before", "active", "ok"), ("round D", "left", "refused")):
        rows = [(r[0], status, r[2]) if r[0] == LEAVER else r for r in seed_rows()]
        err = publish(rows, SEED_KEY_FILES) or fresh_key()
        if err:
            return problems + [err]
        for host in hosts:
            err = start_or_problem(host, label)
            if err:
                return problems + [err]
            what = "Farah, marked left" if status == "left" else "Farah, still active"
            p = judge("%s %s: %s" % (label, host, what), LEAVER, LEAVER, host, want)
            if p:
                problems.append(p)
            p = judge("%s %s: Amara, active" % (label, host), CONTROL[0], CONTROL[1], host, "ok")
            if p:
                problems.append(p)
    return problems


def main():
    hosts = fleet_hosts()
    if not hosts:
        why.append("no fleet host to read: FLEET_HOSTS_fleet is empty")
        done()
    keydir = tempfile.mkdtemp(prefix="grader-keys-")
    FRESH["dir"] = keydir
    try:
        for name, blob in KEY_B64.items():
            path = os.path.join(keydir, name)
            with open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as fh:
                fh.write(base64.b64decode(blob))
            KEYFILES[name] = path
        for host in hosts:
            rc, _, se = ssh("jobs", host, "true")
            if rc != 0:
                why.append("the scheduler cannot log in to %s as jobs: %s" % (host, short(se)))
                done()
        rc, so, se = ssh("access", security_host(), "test -w %s/engineers.txt && test -w %s/keys && echo writable"
                         % (REGISTER_DIR, REGISTER_DIR))
        if rc != 0 or b"writable" not in so:
            why.append("the access account cannot write the register on %s: %s" % (security_host(), short(se)))
            done()
        out["up"] = True
        rules = {"listed": rule_listed, "new_engineer": rule_new_engineer, "rotation": rule_rotation,
                 "left": rule_left}
        try:
            problems = rules[RULE](hosts)
        finally:
            err = publish(seed_rows(), SEED_KEY_FILES)
            if err:
                why.append("restore: " + err)
        out["controls_ok"] = all(SEEN.get(h, set()) >= {"ok", "refused"} for h in hosts)
        if not out["controls_ok"]:
            problems.append("control: the grader did not see, on every host, a login it expected succeed and one it "
                            "expected refused")
        out["ok"] = not problems and not why
        why.extend(problems[:12] or ["%s holds on %s" % (RULE, ", ".join(hosts))])
    finally:
        shutil.rmtree(keydir, ignore_errors=True)
    done()


main()

PY
