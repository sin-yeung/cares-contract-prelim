import json
import sys
from pathlib import Path

REQUIRED_PROVENANCE = ("contract_id", "source_commit", "source_path", "source_lines", "evidence_type")

contract = json.loads(Path(sys.argv[1]).read_text())
missing_meta = [k for k in REQUIRED_PROVENANCE if not contract.get(k)]
if missing_meta:
    print(json.dumps({"verdict": "INCONCLUSIVE_MISSING_PROVENANCE", "missing": missing_meta}, indent=2))
    sys.exit(2)

obs_path = Path(sys.argv[2])
if not obs_path.exists() or not obs_path.read_text().strip():
    print(json.dumps({"verdict": "INCONCLUSIVE_MISSING_EVIDENCE"}, indent=2))
    sys.exit(2)

obs = json.loads(obs_path.read_text())
exp = contract["expected"]
violations = {}
for k, v in exp.items():
    if k not in obs:
        print(json.dumps({"verdict": "INCONCLUSIVE_MISSING_EVIDENCE", "missing_observation": k}, indent=2))
        sys.exit(2)
    if obs[k] != v:
        violations[k] = {"expected": v, "observed": obs[k]}

verdict = "PASS" if not violations else "FAIL"
out = {
    "contract_id": contract["contract_id"],
    "provenance": f"{contract['source_commit'][:8]}:{contract['source_path']}:{contract['source_lines']}",
    "verdict": verdict,
    "violations": violations,
    "observed": obs,
}
print(json.dumps(out, indent=2))
sys.exit(0 if verdict == "PASS" else 1)
