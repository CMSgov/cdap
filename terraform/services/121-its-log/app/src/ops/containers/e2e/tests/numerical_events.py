import random

import requests

from .log_create import log_create


def test_numerical_events(parameters, num):
    for _ in range(num):
        res: requests.Response = log_create(
            parameters, None, ["numerical"], random.randint(0, num)
        )
