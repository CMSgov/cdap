import calendar
import itertools
import json
import random
import sys
import time
import uuid
from datetime import datetime
from http import HTTPStatus

from faker import Faker

from . import KV
from .consolidate import test_consolidate
from .create_etl import test_create_etl
from .log_create import log_create
from .run_etl import test_run_etl

fake = Faker()

# Number of benes in population
BENE_POPULATION_SIZE = 100
APP_COUNT = 10


benes = [
    {
        "fhir_id_v2": f"-100000{random.randint(1, BENE_POPULATION_SIZE):04}",
        "fhir_id_v3": f"-2000{random.randint(1, BENE_POPULATION_SIZE):04}",
    }
    for _ in range(BENE_POPULATION_SIZE)
]
app_id = itertools.count(1)
apps = [
    {
        "app_name": fake.company(),
        "app_id": str(next(app_id)),
    }
    for _ in range(APP_COUNT)
]
rrm_urls = [
    "/v3/o/authorize/",
    "/mymedicare/login",
    "/v2/o/authorize/",
    "/sso/session",
    "/v1/users/" + str(uuid.uuid4()),
    "v2/mymedicare/sls-callback",
]

generators = {
    "request_response_middleware": lambda: (
        {
            "type": "request_response_middleware",
            "auth_require_demographic_scopes": "True",
            "path": random.choice(rrm_urls),
            "request_method": "GET",
            "response_code": random.choice([200, 302, 403]),
        }
        | random.choice(apps)
    ),
    "SLSx_token": lambda: (
        {
            "auth_require_demographic_scopes": "True",
            "type": "SLSx_token",
            "path": "/sso/session",
            "response_code": random.choice([200, 403]),
        }
        | random.choice(apps)
    ),
    "SLSx_userinfo": lambda: (
        {
            "auth_require_demographic_scopes": "True",
            "type": "SLSx_userinfo",
            "path": f"/v{random.choice([1, 2, 3])}/users/" + str(uuid.uuid4()),
            "response_code": random.choice([200, 403]),
        }
        | random.choice(apps)
    ),
    "Authentication:start": lambda: (
        {
            "auth_require_demographic_scopes": "True",
            "type": "Authentication:start",
            "path": f"v{random.choice([1, 2, 3])}/mymedicare/sls-callback",
            "sls_userinfo_status_code": random.choice([200, 403]),
        }
        | random.choice(apps)
    ),
    "fhir_auth_pre_fetch": lambda: (
        {
            "auth_require_demographic_scopes": "True",
            "type": "fhir_auth_pre_fetch",
            "path": "patient search",
        }
        | random.choice(apps)
    ),
    "fhir.server.authentication.match_fhir_id": lambda: (
        {
            "auth_require_demographic_scopes": "True",
            "type": "fhir.server.authentication.match_fhir_id",
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "mymedicare_cb:get_and_update_user_initial_auth": lambda: (
        {
            "auth_require_demographic_scopes": "True",
            "type": "mymedicare_cb:get_and_update_user_initial_auth",
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "Authentication:success": lambda: (
        {
            "auth_crosswalk_action": "R",
            "auth_require_demographic_scopes": "True",
            "type": "Authentication:success",
            "path": f"v{random.choice([1, 2, 3])}/mymedicare/sls-callback",
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "auth_require_demographic_scopes": lambda: (
        {
            "type": "request_response_middleware",
            "auth_crosswalk_action": "R",
            "auth_require_demographic_scopes": "True",
            "path": "/mymedicare/sls-callback",
            "request_method": "GET",
            "response_code": random.choice([200, 302, 403]),
            "auth_path": f"/v2/o/authorize/{uuid.uuid4()}/",
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "Authorization": lambda: (
        {
            "auth_crosswalk_action": "R",
            "auth_share_samhsa_data": "",
            "auth_require_demographic_scopes": "True",
            "type": "Authorization",
            "path": f"/v{random.choice([1, 2, 3])}/o/authorize/{uuid.uuid4()}/",
            "auth_status": "OK",
            "share_demographic_scopes": "True",
            "allow": "True",
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "AccessToken": lambda: (
        {
            "type": "AccessToken",
            "action": "revoked",
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
}

fhir_generators = {
    "ExplanationOfBenefit": lambda: (
        {
            "type": "request_response_middleware",
            "path": f"/v{random.choice([1, 2, 3])}/fhir/ExplanationOfBenefit/",
            "request_method": "GET",
            "response_code": 200,
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "Patient": lambda: (
        {
            "type": "request_response_middleware",
            "path": f"/v{random.choice([1, 2, 3])}/fhir/Patient/{random.choice(benes)['fhir_id_v2']}",
            "request_method": "GET",
            "response_code": 200,
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "Coverage": lambda: (
        {
            "type": "request_response_middleware",
            "path": f"/v{random.choice([1, 2, 3])}/fhir/Coverage/",
            "request_method": "GET",
            "response_code": 200,
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
    "userinfo": lambda: (
        {
            "type": "userinfo",
            "path": f"/v{random.choice([1, 2, 3])}/connect/userinfo",
            "request_method": "GET",
            "response_code": 200,
        }
        | random.choice(apps)
        | random.choice(benes)
    ),
}


def test_simulate_api(params, kv: KV):
    print("== test_simulate_api")
    time.sleep(params.get("TIMEOUT"))
    created = 0
    for month in range(kv.get("start_month"), kv.get("end_month")):
        days_in_month = calendar.monthrange(2026, month)[1]
        for day in range(1, days_in_month + 1):
            print(f"{month:02}-{day:02}")
            the_day = datetime(2026, month, day, 0, 0, 0, 0, None)
            # Start daily inserts
            for _ in range(
                random.randint(kv.get("daily_lower_bound"),
                               kv.get("daily_upper_bound"))
            ):
                key = random.choice(list(generators.keys()))
                event = generators[key]()
                tags = [event["type"].lower()]

                if "path" in event:
                    if "/v1" in event["path"]:
                        tags.append("v1")
                    if "/v2" in event["path"]:
                        tags.append("v2")
                    if "/v3" in event["path"]:
                        tags.append("v3")
                res = log_create(params, None, tags, event, the_day)
                if res.status_code == HTTPStatus.OK:
                    created += 1
                else:
                    print("🔴 test_simulate_api:", res.text)
                    res.close()
                    sys.exit(-1)
                # 50/50 add a FHIR event, so we have more of them.
                if random.randint(0, 100) > 50:
                    key = random.choice(list(fhir_generators.keys()))
                    fhir_event = fhir_generators[key]()
                    fhir_tags = [fhir_event["type"].lower()]
                    if "path" in fhir_event:
                        if "/v1" in fhir_event["path"]:
                            fhir_tags.append("v1")
                        if "/v2" in fhir_event["path"]:
                            fhir_tags.append("v2")
                        if "/v3" in fhir_event["path"]:
                            fhir_tags.append("v3")
                    res = log_create(params, None, fhir_tags,
                                     fhir_event, the_day)
                    if res.status_code == HTTPStatus.OK:
                        created += 1
                    else:
                        print("🔴 test_simulate_api:", res.text)
                        res.close()
                        sys.exit(-1)
            # end of daily inserts
            # Sleep so buffers flush
            time.sleep(1.5)
            test_consolidate(
                params,
                {
                    "consolidation_timeframe": "daily",
                    "year": 2026,
                    "month": month,
                    "day": day,
                },
            )
            for script in ["app-metrics", "global-metrics"]:
                test_create_etl(
                    params,
                    "starlark/" + script + ".star",
                    {
                        "consolidation_timeframe": "daily",
                        "year": 2026,
                        "month": month,
                        "day": day,
                    },
                )
            for script in ["app-metrics", "global-metrics"]:
                params.set("TIMEOUT", 20)
                test_run_etl(
                    params,
                    script,
                    {
                        "consolidation_timeframe": "daily",
                        "year": 2026,
                        "month": month,
                        "day": day,
                    },
                )
                params.set("TIMEOUT", 4)
    return created
