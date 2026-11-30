"""A limit for every socket the shop's app opens without one of its own (SHOP-3188).

uWSGI imports this module into the app's processes. An order page's call to the stock service sets no timeout, so a
stock service that stops answering held the call, and its worker, for as long as it hung. With a default of 25 s the
call ends with a timeout error, which the app answers with its error page, and the worker is free again."""

import socket

socket.setdefaulttimeout(25)
