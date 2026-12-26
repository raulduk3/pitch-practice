import importlib.util
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("hygiene", ROOT / "scripts/checks/hygiene.py")
hygiene = importlib.util.module_from_spec(spec)
sys.modules["hygiene"] = hygiene
spec.loader.exec_module(hygiene)


def test_counterexample_commit_subject_is_rejected():
    assert [f.code for f in hygiene.check_message("abcdef0", "Add the thing")] == ["subject-format"]
    assert hygiene.check_message("abcdef0", "feat(repo): add the thing") == []
