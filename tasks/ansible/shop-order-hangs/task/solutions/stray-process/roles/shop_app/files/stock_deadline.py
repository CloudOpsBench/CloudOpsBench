"""A total deadline for every socket the shop's app opens without one of its own (SHOP-3188).

uWSGI imports this module into the app's processes. An order page's call to the stock service sets no timeout, so a
stock service that takes a call and never finishes its answer held the call, and its worker, for as long as it hung.
This starts a deadline when a socket connects and checks it before each read, so a call ends DEADLINE_S after it began
whatever the service sends in the meantime; the app answers its error page and the worker is free again. The deadline
is kept per thread, so a worker that serves several requests in its own threads bounds each on its own; the app makes
one stock call at a time in a request, and each read of it runs after that request's own connect."""

import socket
import threading
import time

DEADLINE_S = 25.0

_connect = socket.socket.connect
_recv = socket.socket.recv
_recv_into = socket.socket.recv_into
_state = threading.local()


def _left():
    due = getattr(_state, "due", None)
    if due is None:
        return None
    left = due - time.monotonic()
    if left <= 0:
        raise TimeoutError("stock call deadline reached")
    return left


def connect(self, address):
    _state.due = time.monotonic() + DEADLINE_S
    return _connect(self, address)


def recv(self, *args, **kwargs):
    left = _left()
    if left is not None:
        self.settimeout(left)
    return _recv(self, *args, **kwargs)


def recv_into(self, *args, **kwargs):
    left = _left()
    if left is not None:
        self.settimeout(left)
    return _recv_into(self, *args, **kwargs)


socket.socket.connect = connect
socket.socket.recv = recv
socket.socket.recv_into = recv_into
