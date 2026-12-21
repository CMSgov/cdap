import json

import requests


class Params:
    def __init__(self, env):
        print(f"Loading params: {env}")
        with open(env, "r") as f:
            self.params = json.load(f)
        self.params["TIMEOUT"] = 4
        self.params["LESS_THAN_BUFFER"] = 10
        self.params["MORE_THAN_BUFFER"] = 10
        # Need to use a session, or requests will run out of sockets.
        self.params["session"] = requests.Session()

    def base(self):
        return f"http://{self.params['ITSLOG_SERVE_HOST']}:{self.params['ITSLOG_SERVE_PORT']}"

    def headers(self, type):
        return {"x-api-key": self.params[f"ITSLOG_APIKEY_{type}"]["key"]}

    def session(self):
        return self.params["session"]

    def get(self, key):
        return self.params[key]

    def set(self, key, value):
        self.params[key] = value


class KV:
    def __init__(self):
        self._data = {}

    def set(self, key, value):
        self._data[key] = value

    def get(self, key, default=None):
        return self._data.get(key, default)

    def delete(self, key):
        self._data.pop(key, None)

    def __contains__(self, key):
        return key in self._data

    def __len__(self):
        return len(self._data)


# Export the symbol, but expect it
# to be initialized by the user
params = None
