#!/bin/bash

python3.12 -m venv /tmp/venv
source /tmp/venv/bin/activate
python3.12 -m pip install pip-tools
pip-compile --generate-hashes /reqs/requirements.in
pip3.12 install --require-hashes --only-binary :all: -r /reqs/requirements.txt