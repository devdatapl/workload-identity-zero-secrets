import json
from datetime import UTC, datetime
from pathlib import Path

from inventory.identity_inventory import assess, main, to_markdown

FIXTURE = Path(__file__).parent / "fixtures" / "applications.json"
NOW = datetime(2026, 11, 24, tzinfo=UTC)


def rules_by_app():
    apps = json.loads(FIXTURE.read_text())
    return {s.app_name: sorted(f.rule for f in s.findings) for s in assess(apps, NOW)}


def test_long_lived_secret_without_owner_is_high_risk():
    assert rules_by_app()["legacy-batch-job"] == ["long-lived-secret", "no-owner"]


def test_secret_next_to_federation_and_expiring_soon():
    assert rules_by_app()["reporting-service"] == [
        "expiring-credential",
        "secret-alongside-federation",
    ]


def test_federated_only_app_is_clean():
    assert rules_by_app()["ci-deployer"] == []


def test_expired_secret_is_hygiene_not_risk():
    apps = json.loads(FIXTURE.read_text())
    leftover = next(s for s in assess(apps, NOW) if s.app_name == "old-prototype")
    assert [(f.rule, f.severity) for f in leftover.findings] == [("expired-credential", "low")]


def test_markdown_summary_counts():
    md = to_markdown(assess(json.loads(FIXTURE.read_text()), NOW))
    assert "applications: **4**" in md
    assert "federated only (no secrets, no certificates): **1**" in md
    assert md.index("| high |") < md.index("| low |")  # sorted by severity


def test_exit_code_gate(capsys):
    assert main(["--input", str(FIXTURE), "--fail-on", "high"]) == 2
    capsys.readouterr()
    assert main(["--input", str(FIXTURE), "--format", "json"]) == 0
    report = json.loads(capsys.readouterr().out)
    assert {r["app_name"] for r in report} >= {"legacy-batch-job", "ci-deployer"}
