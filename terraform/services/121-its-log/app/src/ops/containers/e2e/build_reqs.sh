#!/bin/bash

python3 -m venv /tmp/venv
source /tmp/venv/bin/activate
python -m pip install pip-tools
pip-compile --generate-hashes /reqs/requirements.in
pip3 install --require-hashes -r /reqs/requirements.txt