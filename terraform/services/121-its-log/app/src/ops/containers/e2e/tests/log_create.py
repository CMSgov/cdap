from datetime import datetime


def log_create(params, cluster, tags, data, event_date=None):
    url = f'{params.base()}/v1/log/create'
    body = {}
    if len(str(cluster)) > 1:
        body["cluster"] = str(cluster)

    body["data"] = data
    body["tags"] = tags
    if event_date is not None:
        dt_local = event_date.strftime("%Y-%m-%dT%H:%M:%SZ")
        body["timestamp"] = str(dt_local)
    # print("POSTING: " + str(body))
    res = params.session().post(
        url, headers=params.headers("PUPPERLOG"), json=body)

    return res
