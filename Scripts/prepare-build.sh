# Shared environment for both the standalone developer build and the split release.
mkdir -p .setup .local dist
if [[ ! -x .venv/bin/python ]]; then
    uv venv --python 3.13 --managed-python .venv
fi
uv pip sync --python .venv/bin/python Scripts/requirements.lock
if [[ ! -f .local/Model/.complete ]]; then
    .venv/bin/python Scripts/fetch-model.py
    mkdir -p .local/Model
    .venv/bin/python ThirdParty/Decider/convert.py .setup/flash .local/Model --bits 4 --keep in_proj_a,in_proj_b
    touch .local/Model/.complete
fi
