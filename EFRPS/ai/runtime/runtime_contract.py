"""Explicit, read-only loading with the original Step 3D validation."""
import json
from pathlib import Path

DEFAULT_CONTRACT_PATH = Path(__file__).resolve().parents[1] / 'models' / 'runtime' / 'EFRPS_runtime_signal_contract.json'

def load_runtime_contract(path=None):
    path = Path(path) if path is not None else DEFAULT_CONTRACT_PATH
    if not path.exists():
        raise FileNotFoundError(f'Unified runtime contract not found:\n{path}')
    with path.open(encoding='utf-8') as file:
        contract = json.load(file)
    if contract['fall_risk_scoring_v1']['maximum_score'] != 100:
        raise ValueError('Risk-contract maximum must be 100.')
    return contract
