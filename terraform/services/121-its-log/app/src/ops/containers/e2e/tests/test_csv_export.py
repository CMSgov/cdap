from pathlib import Path

from .create_etl import create_etl
from .run_etl import run_etl


def test_csv_export(params, etl, body):
    create_etl(params, etl, body)
    run_etl(params, 'csv-sentinel', body)

    expected_filename = f'pupper_{body['consolidation_timeframe']}_{body['year']}-{body['month']}-{body['day']}_csv-sentinel.csv'

    found = list(Path('/export').glob(expected_filename))

    if len(found) == 1:
        print('🟢 found csv file')
    else:
        print(f'🔴 missing csv file {expected_filename=} {list(Path('/export').glob('*'))=}')
        return

    with open(found[0]) as f:
        contents = f.read()

    expected = "this,is,a,csv,file\n1,2,3,4,5\n6,7,8,9,10\n"

    if contents == expected:
        print('🟢 csv contents matched')
    else:
        print('🔴 csv contents did not match. actual:')
        print(contents)
        print('expected:')
        print(expected)
