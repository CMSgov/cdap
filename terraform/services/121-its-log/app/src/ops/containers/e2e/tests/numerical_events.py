from .log_create import log_create
import requests
import random


def test_numerical_events(PARAMS, N):
    for _ in range(N):
        res: requests.Response = log_create(
            PARAMS, None, ["numerical"], random.randint(0, N))
