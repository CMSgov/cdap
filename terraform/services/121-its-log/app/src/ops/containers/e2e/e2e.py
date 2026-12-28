from datetime import datetime

import click
from tests import (
    Params,
    test_consolidate,
    test_create_etl,
    test_csv_export,
    test_numerical_events,
    test_pocketchange,
    test_run_etl,
    test_sequential_event_logging,
    wait_for_healthcheck,
)

# Waits until the its-log healthcheck returns a good value.
# Useful for debugging


@click.command()
@click.option('--env', default="config-local.json", help='Local env')
def main(env):
    # For multiprocessing
    # Becomes global per process
    params = Params(env)
    now = datetime.now()

    wait_for_healthcheck(params)
    # Log some events
    test_sequential_event_logging(params, 1)
    test_numerical_events(params, 100)

    # Consolidate them into a daily, monthly, yearly, and full archive
    params.set("TIMEOUT", 45)
    test_consolidate(params, {
        "consolidation_timeframe": "daily",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })
    test_consolidate(params, {
        "consolidation_timeframe": "monthly",
        "year": now.year,
        "month": now.month,
    })
    test_consolidate(params, {
        "consolidation_timeframe": "yearly",
        "year": now.year
    })
    test_consolidate(params, {
        "consolidation_timeframe": "full",
    })
    params.set("TIMEOUT", 4)

    test_create_etl(params, 'sql/sentinel.sql', {
        "consolidation_timeframe": "daily",
        "destination": "summary",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })
    test_run_etl(params, "sentinel", {
        "consolidation_timeframe": "daily",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })
    test_create_etl(params, 'sql/sentinel.sql', {
        "consolidation_timeframe": "monthly",
        "destination": "summary",
        "year": now.year,
        "month": now.month,
    })
    test_run_etl(params, "sentinel", {
        "consolidation_timeframe": "monthly",
    })
    test_create_etl(params, 'sql/count-total.sql', {
        "consolidation_timeframe": "full",
        "destination": "summary",
    })
    test_run_etl(params, "count-total", {
        "consolidation_timeframe": "full",
    })

    test_create_etl(params, 'starlark/total-summary-count.star', {
        "consolidation_timeframe": "daily",
        "destination": "summary",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })
    test_run_etl(params, "total-summary-count", {
        "consolidation_timeframe": "daily",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })

    # pocketchange inserts data, runs a Starlark ETL,
    # and then fetches the result to check if it is right.
    test_pocketchange(params, {
        "consolidation_timeframe": "daily",
        "destination": "summary",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })

    test_csv_export(params, 'sql/csv-sentinel.sql', {
        "consolidation_timeframe": "daily",
        "destination": "csv",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })

    test_csv_export(params, 'starlark/csv-sentinel.star', {
        "consolidation_timeframe": "daily",
        "destination": "csv",
        "year": now.year,
        "month": now.month,
        "day": now.day,
    })

    # insert_summary tests if we can insert a summary and then
    # read back the value we stored
    # test_insert_summary(params)

    wait_for_healthcheck(params)

    print("====================")
    print("==     SUCCESS    ==")
    print("====================")


if __name__ in "__main__":
    main()
