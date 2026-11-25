from pathlib import Path
from .params import PARAMS
import requests
import sys
from .dates import yyyymmdd
from datetime import datetime


def consolidate(PARAMS, body={}):
    now = datetime.now()

    try:
        url = f'{PARAMS.base()}/v1/consolidate'
        res: requests.Response = PARAMS.session().post(url,
                                                       headers=PARAMS.headers(
                                                           "PUPPERADMIN"),
                                                       json=body,
                                                       timeout=PARAMS.get("TIMEOUT"))
        if res.status_code > 399:
            print("consolidate:", res.status_code)
            print(res.text)
            print(body)
            res.close()
            sys.exit(-1)
        if res.status_code >= 200 and res.status_code < 300:
            res.close()
            return res.status_code
        res.close()
    except requests.exceptions.Timeout as e:
        print("🔴 consolidate timed out")
        return 408


def test_consolidate(PARAMS, body):
    print(f"== test_consolidate: {body}")
    code = consolidate(PARAMS, body)
    print(f"🟢 test_consolidate {code}")
