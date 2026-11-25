from .create_etl import create_etl
from .log_create import log_create
from .params import PARAMS
from .run_etl import run_etl
from .summary_read import summary_read
from http import HTTPStatus
import sys
import time


def create_N_events(PARAMS, N, cluster, tags, data):
    # Create one event
    created = 0
    for _ in range(N):
        res = log_create(PARAMS, cluster, tags, data)
        if res.status_code == HTTPStatus.OK:
            created += 1
        else:
            print("create_N_events:", res.text)
            res.close()
            sys.exit(-1)
    return created


def test_sequential_event_logging(PARAMS, id):
    print(f"== test_sequential_event_logging: {id}")

    time.sleep(PARAMS.get("TIMEOUT"))
    create_N_events(PARAMS, 1, "", ["version"], {"count": 1})
    print(f"🟢 created 1 event")

    time.sleep(PARAMS.get("TIMEOUT"))

    # Create 100 events, pass values
    N = PARAMS.get("LESS_THAN_BUFFER")
    inserted = create_N_events(
        PARAMS, N, "", ["version", "centi"], {"count": 1})
    if N == inserted:
        print(f"🟢 created {N} events")
    else:
        print("🔴 FAILURE in test_sequential_event_logging")
        sys.exit(-1)

    # Create 5000 events, which will require 3 buffer flushes
    # Pass values and clusters
    N = PARAMS.get("MORE_THAN_BUFFER")
    inserted = create_N_events(
        PARAMS, N, "", ["version", "centi"], {"count": 1})
    if N == inserted:
        print(f"🟢 created {N} events")
    else:
        print("🔴 FAILURE in test_sequential_event_logging")
        sys.exit(-1)

    time.sleep(PARAMS.get("TIMEOUT"))
