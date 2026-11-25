from pathlib import Path
from .params import PARAMS
import base64
import requests
import sys

from .dates import yyyymmdd
from datetime import datetime


def get_contents(filename):
    contents = open(filename, 'r').read()
    encoded = base64.b64encode(contents.encode("utf-8")).decode("ascii")
    if len(encoded) % 4 != 0:
        the_length = len(encoded)
        mod = the_length % 4
        encoded = encoded + "="*mod
    return encoded


def create_etl(PARAMS, filename, body):
    now = datetime.now()

    # if kind == "daily":
    #     ymd = yyyymmdd()
    #     if Y and M and D:
    #         ymd = f"{Y}-{M:02}-{D:02}"
    #     body = {
    #         "consolidation_timeframe": kind,
    #         "ymd": ymd,
    #     }
    # elif kind == "monthly":
    #     body = {
    #         "consolidation_timeframe": kind,
    #         "month": M if M else now.month,
    #         "year": Y if Y else now.year,
    #     }
    # elif kind == "yearly":
    #     body = {
    #         "consolidation_timeframe": kind,
    #         "year": Y if Y else now.year,
    #     }
    # elif kind == "full":
    #     body = {
    #         "consolidation_timeframe": kind,
    #     }
    # else:
    #     print("🔴 failed to find consolidation kind")
    #     sys.exit(-1)

    encoded = get_contents(filename)
    language = "INVALID_DEFAULT"
    if ".sql" in filename:
        language = "sql"
    elif ".star" in filename:
        language = "starlark"
    else:
        print("Bad ETL type")
        sys.exit(-1)

    body = {
        # Sending a superset of values to
        # cover all the possible `kind` values.
        "name": Path(filename).stem,
        "language": language,
        "b64": encoded,
    } | body

    try:
        url = f'{PARAMS.base()}/v1/etl/create'
        res: requests.Response = PARAMS.session().post(url,
                                                       headers=PARAMS.headers(
                                                           "PUPPERADMIN"),
                                                       json=body,
                                                       timeout=PARAMS.get("TIMEOUT"))
        if res.status_code > 399:
            print("create_etl:", res.status_code)
            print(res.text)
            res.close()
            sys.exit(-1)
        if res.status_code >= 200 and res.status_code <= 299:
            return res.status_code
        res.close()
    except requests.exceptions.Timeout as e:
        print(e)


def test_create_etl(PARAMS, filename, kind):
    print(f"== test_create_etl {filename}")
    code = create_etl(PARAMS, filename, kind)
    print(f"🟢 test_create_etl {code}")
