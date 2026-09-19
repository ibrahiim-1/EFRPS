"""JSON persistence using the unchanged Step 3D state schema."""
import json
from pathlib import Path
from .patient_decision_engine import EFRPSPatientDecisionEngine

def save_patient_state(engine, path):
    with Path(path).open('w', encoding='utf-8') as file:
        json.dump(engine.export_state(), file, indent=4)

def load_patient_state(path):
    with Path(path).open(encoding='utf-8') as file:
        return EFRPSPatientDecisionEngine.from_state(json.load(file))
