import click
from pathlib import Path
import calendar
from time import sleep
from datetime import datetime
import random
from tests import (
    params,
    KV,
    test_create_etl,
    test_run_etl,
    test_pocketchange,
    wait_for_healthcheck,
    test_sequential_event_logging,
    test_consolidate,
    test_numerical_events,
    test_simulate_api
)
import time


@click.command()
@click.option('--env', default="config-local.json", help='Local env')
@click.option('--daily_lower', default=1000, help='Lower bound for number of API calls')
@click.option('--daily_upper', default=3000, help='Upper bound for number of API calls')
@click.option('--start_month', default=1, help='Start month')
@click.option('--end_month', default=3, help='End month')
def main(env, daily_lower, daily_upper, start_month, end_month):
    # For multiprocessing
    # Becomes global per process
    PARAMS = params.Params(env)
    kv = KV()

    # Set up the simulation parameters
    kv.set("daily_lower_bound", daily_lower)
    kv.set("daily_upper_bound", daily_upper)
    kv.set("start_month", start_month)
    kv.set("end_month", end_month)

    wait_for_healthcheck(PARAMS)
    test_simulate_api(PARAMS, kv)
    time.sleep(PARAMS.get("TIMEOUT"))

    # Consolidate everything
    for M in range(kv.get("start_month"), kv.get("end_month")):
        days_in_month = calendar.monthrange(2026, M)[1]
        for D in range(1, days_in_month+1):
            print(f"🔵 consolidating 2026-{M:02}-{D:02}")
            test_consolidate(PARAMS, {
                "consolidation_timeframe": "daily",
                "year": 2026,
                "month": M,
                "day": D,
            })
            for script in ["app-metrics", "global-metrics"]:
                test_create_etl(PARAMS,
                                "starlark/" + script + ".star",
                                {
                                    "consolidation_timeframe": "daily",
                                    "year": 2026,
                                    "month": M,
                                    "day": D,
                                })
                test_run_etl(PARAMS, script, {
                    "consolidation_timeframe": "daily",
                    "year": 2026,
                    "month": M,
                    "day": D,
                })

    # Run a monthly consolidation
    for M in range(kv.get("start_month"), kv.get("end_month")):
        days_in_month = calendar.monthrange(2026, M)[1]
        print(f"🔵 consolidating 2026-{M:02}")
        test_consolidate(PARAMS,
                         {
                             "consolidation_timeframe": "monthly",
                             "year": 2026,
                             "month": M,
                         })
        for script in ["app-metrics", "global-metrics"]:
            test_create_etl(PARAMS,
                            "starlark/" + script + ".star",
                            {
                                "consolidation_timeframe": "monthly",
                                "year": 2026,
                                "month": M
                            })
            test_run_etl(PARAMS, script, {
                "consolidation_timeframe": "monthly",
                "year": 2026,
                "month": M,
            })

    # Run a full consolidation
    test_consolidate(PARAMS,
                     {
                         "consolidation_timeframe": "full",
                         "year": 2026,
                     })
    for script in ["app-metrics", "global-metrics"]:
        test_create_etl(PARAMS,
                        "starlark/" + script + ".star",
                        {
                            "consolidation_timeframe": "full",
                            "year": 2026,
                        })
        test_run_etl(PARAMS, script, {
            "consolidation_timeframe": "full",
            "year": 2026
        })
    print("====================")
    print("==     SUCCESS    ==")
    print("====================")


if __name__ in "__main__":
    main()
