"""Inventory of machine identities in Entra ID (app registrations).

Answers the questions an auditor or a platform team asks first:
which applications still use client secrets or certificates, which of them
expire soon or live far too long, which have no owner, and which already have
federated credentials (so their secrets could simply be removed).

Read-only: needs the Graph application permission Application.Read.All.

    python -m inventory.identity_inventory --format markdown --fail-on high
"""

import argparse
import json
import sys
from dataclasses import asdict, dataclass, field
from datetime import UTC, datetime, timedelta

GRAPH = "https://graph.microsoft.com/v1.0"
SEVERITY_ORDER = {"low": 0, "medium": 1, "high": 2}


@dataclass
class Finding:
    app_name: str
    app_id: str
    rule: str
    severity: str
    detail: str


@dataclass
class AppSummary:
    app_name: str
    app_id: str
    owners: int
    secrets: int
    certificates: int
    federated: int
    findings: list[Finding] = field(default_factory=list)


def _parse(ts: str | None) -> datetime | None:
    if not ts:
        return None
    return datetime.fromisoformat(ts.replace("Z", "+00:00"))


def assess(
    apps: list[dict],
    now: datetime,
    warn_days: int = 30,
    max_lifetime_days: int = 180,
) -> list[AppSummary]:
    """Pure function: Graph JSON in, findings out. Tested without a tenant."""
    summaries = []
    for app in apps:
        name, app_id = app.get("displayName", "?"), app.get("appId", "?")
        secrets = app.get("passwordCredentials") or []
        certs = app.get("keyCredentials") or []
        federated = app.get("federatedIdentityCredentials") or []
        owners = app.get("owners") or []
        s = AppSummary(name, app_id, len(owners), len(secrets), len(certs), len(federated))

        def add(rule, severity, detail, _s=s, _name=name, _app_id=app_id):
            _s.findings.append(Finding(_name, _app_id, rule, severity, detail))

        active_credentials = 0
        for kind, cred in [("secret", c) for c in secrets] + [("certificate", c) for c in certs]:
            start, end = _parse(cred.get("startDateTime")), _parse(cred.get("endDateTime"))
            label = cred.get("displayName") or cred.get("keyId", "")[:8]
            if end and end < now:
                add(
                    "expired-credential", "low", f"{kind} '{label}' expired {end.date()}, remove it"
                )
                continue
            active_credentials += 1
            if end and end - now <= timedelta(days=warn_days):
                add("expiring-credential", "medium", f"{kind} '{label}' expires {end.date()}")
            if (
                kind == "secret"
                and start
                and end
                and end - start > timedelta(days=max_lifetime_days)
            ):
                add(
                    "long-lived-secret",
                    "high",
                    f"secret '{label}' is valid for {(end - start).days} days "
                    f"(policy: max {max_lifetime_days})",
                )

        if active_credentials and not owners:
            add(
                "no-owner",
                "high",
                "active credentials but no owner who could rotate or revoke them",
            )
        if federated and any(
            _parse(c.get("endDateTime")) and _parse(c["endDateTime"]) > now for c in secrets
        ):
            add(
                "secret-alongside-federation",
                "medium",
                "federated credentials exist; the remaining client secrets are likely unnecessary",
            )
        summaries.append(s)
    return summaries


def fetch_applications(token: str) -> list[dict]:  # pragma: no cover - needs a tenant
    import httpx

    headers = {"Authorization": f"Bearer {token}"}
    url = (
        f"{GRAPH}/applications?$select=id,appId,displayName,passwordCredentials,keyCredentials"
        "&$expand=owners($select=id)&$top=999"
    )
    apps: list[dict] = []
    with httpx.Client(headers=headers, timeout=30) as http:
        while url:
            page = http.get(url).raise_for_status().json()
            apps.extend(page["value"])
            url = page.get("@odata.nextLink")
        for app in apps:
            fic = http.get(f"{GRAPH}/applications/{app['id']}/federatedIdentityCredentials")
            app["federatedIdentityCredentials"] = fic.raise_for_status().json()["value"]
    return apps


def to_markdown(summaries: list[AppSummary]) -> str:
    findings = sorted(
        (f for s in summaries for f in s.findings),
        key=lambda f: -SEVERITY_ORDER[f.severity],
    )
    with_secrets = sum(1 for s in summaries if s.secrets)
    federated_only = sum(
        1 for s in summaries if s.federated and not s.secrets and not s.certificates
    )
    lines = [
        "# Machine identity inventory",
        "",
        f"- applications: **{len(summaries)}**",
        f"- with client secrets: **{with_secrets}**",
        f"- federated only (no secrets, no certificates): **{federated_only}**",
        f"- findings: **{len(findings)}**",
        "",
        "| severity | application | rule | detail |",
        "|---|---|---|---|",
    ]
    lines += [f"| {f.severity} | {f.app_name} | {f.rule} | {f.detail} |" for f in findings]
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--input", help="Graph JSON file instead of a live tenant (offline mode)")
    parser.add_argument("--format", choices=["json", "markdown"], default="markdown")
    parser.add_argument("--warn-days", type=int, default=30)
    parser.add_argument("--max-lifetime-days", type=int, default=180)
    parser.add_argument("--fail-on", choices=["low", "medium", "high", "never"], default="never")
    args = parser.parse_args(argv)

    if args.input:
        with open(args.input, encoding="utf-8") as fh:
            apps = json.load(fh)
    else:  # pragma: no cover
        from azure.identity import DefaultAzureCredential

        token = DefaultAzureCredential().get_token("https://graph.microsoft.com/.default").token
        apps = fetch_applications(token)

    summaries = assess(apps, datetime.now(UTC), args.warn_days, args.max_lifetime_days)
    if args.format == "json":
        print(json.dumps([asdict(s) for s in summaries], indent=2))
    else:
        print(to_markdown(summaries))

    if args.fail_on == "never":
        return 0
    threshold = SEVERITY_ORDER[args.fail_on]
    worst = max((SEVERITY_ORDER[f.severity] for s in summaries for f in s.findings), default=-1)
    return 2 if worst >= threshold else 0


if __name__ == "__main__":
    sys.exit(main())
