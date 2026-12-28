#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
uv venv --allow-existing --python 3.11 .venv
uv pip install --python .venv/bin/python numpy==1.26.4 scipy==1.13.1 onnxruntime==1.20.1
uv pip install --python .venv/bin/python --no-deps basic-pitch==0.4.0
find .venv -name '*.onnx'
