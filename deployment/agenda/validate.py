#!/usr/bin/env python3
"""Fail-closed JSON Schema, semantic, delta, and URL checks for agenda.2026.json."""

from __future__ import annotations

import argparse
import copy
import csv
import json
import math
import re
import subprocess
import sys
import unicodedata
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, time, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

try:
    from jsonschema import Draft202012Validator, FormatChecker
except ImportError:
    raise SystemExit("jsonschema is required: uv run --with 'jsonschema[format]>=4.23,<5' python validate_agenda.py")

TZ = ZoneInfo("Europe/Madrid")
BOUNDS = (41.38, 41.43, 2.13, 2.19)
ALLOWED_TAGS = {
    "accessible", "blues", "circus", "comedy", "community", "dance",
    "digital-fabrication", "electronic", "fair", "festival", "folk",
    "history", "market", "metal", "rock", "rumba", "sardana",
    "sustainability", "swing",
}


def normalized(value: str) -> str:
    value = unicodedata.normalize("NFKD", value).encode("ascii", "ignore").decode().casefold()
    return re.sub(r"[^a-z0-9]+", " ", value).strip()


def parse_dt(value: str) -> datetime:
    if not re.search(r"(?:Z|[+-]\d{2}:\d{2})$", value):
        raise ValueError("numeric RFC 3339 offset required")
    return datetime.fromisoformat(value.replace("Z", "+00:00"))


def festival_day(value: str) -> str:
    dt = parse_dt(value).astimezone(TZ)
    if dt.time() < time(6):
        dt -= timedelta(days=1)
    return dt.date().isoformat()


def haversine(a: dict, b: dict) -> float:
    lat1, lon1 = math.radians(a["latitude"]), math.radians(a["longitude"])
    lat2, lon2 = math.radians(b["latitude"]), math.radians(b["longitude"])
    dlat, dlon = lat2 - lat1, lon2 - lon1
    value = math.sin(dlat / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2) ** 2
    return 6_371_000 * 2 * math.asin(math.sqrt(value))


def schema_errors(data: dict, schema: dict) -> list[str]:
    validator = Draft202012Validator(schema, format_checker=FormatChecker())
    return [f"schema {'.'.join(str(part) for part in error.absolute_path) or '<root>'}: {error.message}" for error in sorted(validator.iter_errors(data), key=lambda item: list(item.absolute_path))]


def semantic_errors(data: dict, raw: bytes | None = None) -> list[str]:
    errors: list[str] = []
    sources = data.get("sources", [])
    events = data.get("events", [])
    source_ids = [item.get("id") for item in sources]
    event_ids = [item.get("id") for item in events]
    source_by_id = {item.get("id"): item for item in sources}
    try:
        generated_at = parse_dt(data["generatedAt"])
    except (KeyError, TypeError, ValueError):
        generated_at = None

    if len(source_ids) != len(set(source_ids)):
        errors.append("duplicate source ID")
    if len(event_ids) != len(set(event_ids)):
        errors.append("duplicate event ID")
    if source_ids != sorted(source_ids):
        errors.append("sources are not stably sorted by ID")
    if event_ids != sorted(event_ids):
        errors.append("events are not stably sorted by ID")
    if raw is not None:
        expected = (json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode()
        if raw != expected:
            errors.append("file is not canonical UTF-8/LF/sorted-key JSON")

    fingerprints: dict[tuple[str, str, str], str] = {}
    verified_times: list[datetime] = []
    for event in events:
        eid = event.get("id", "<missing>")
        schedule = event.get("schedule", {})
        venue = event.get("venue", {})
        coordinate = venue.get("coordinate", {})
        referenced = event.get("sourceIds", [])
        claims = event.get("claims", [])

        for sid in [*referenced, coordinate.get("sourceId")]:
            if sid and sid not in source_by_id:
                errors.append(f"{eid}: unresolved source {sid}")
        for claim in claims:
            if claim.get("sourceId") not in source_by_id:
                errors.append(f"{eid}: claim has unresolved source {claim.get('sourceId')}")
            if claim.get("sourceId") not in referenced:
                errors.append(f"{eid}: claim source {claim.get('sourceId')} absent from sourceIds")

        accepted = [claim for claim in claims if claim.get("outcome") == "accepted"]
        if not accepted:
            errors.append(f"{eid}: no accepted canonical claim")
        for field, canonical in (("start", schedule.get("start")), ("end", schedule.get("end")), ("venueName", venue.get("name")), ("status", event.get("status"))):
            matches = any(
                normalized(claim.get("observed", {}).get(field, "")) == normalized(canonical)
                if field == "venueName" and claim.get("observed", {}).get(field) and canonical
                else claim.get("observed", {}).get(field) == canonical
                for claim in accepted
            )
            if accepted and not matches:
                errors.append(f"{eid}: canonical {field} is not supported by an accepted claim")

        strong_claims = [claim for claim in claims if claim.get("outcome") != "rejected" and source_by_id.get(claim.get("sourceId"), {}).get("authorityRank", 99) <= 2]
        conflicts = []
        for field in ("start", "end", "venueName", "status"):
            observed = {claim.get("observed", {}).get(field) for claim in strong_claims if claim.get("observed", {}).get(field) is not None}
            if len(observed) > 1:
                conflicts.append(field)
        verification_status = event.get("verification", {}).get("status")
        if conflicts and verification_status != "disputed":
            errors.append(f"{eid}: unresolved rank-1/2 conflict in {conflicts} must be disputed")
        if verification_status == "disputed" and not conflicts:
            errors.append(f"{eid}: disputed without a preserved rank-1/2 field conflict")

        try:
            start = parse_dt(schedule["start"])
            if start.utcoffset() != start.astimezone(TZ).utcoffset():
                errors.append(f"{eid}: start offset does not match Europe/Madrid")
            if not ("2026-08-14" <= festival_day(schedule["start"]) <= "2026-08-21"):
                errors.append(f"{eid}: start falls outside edition festival-day bounds")
            end_value = schedule.get("end")
            if end_value:
                end = parse_dt(end_value)
                if end.utcoffset() != end.astimezone(TZ).utcoffset():
                    errors.append(f"{eid}: end offset does not match Europe/Madrid")
                if end <= start:
                    errors.append(f"{eid}: end is not after start")
                if end - start > timedelta(hours=24):
                    errors.append(f"{eid}: interval exceeds 24 hours")
            if schedule.get("endStatus") == "unknown" and end_value is not None:
                errors.append(f"{eid}: unknown endStatus must have null end")
            if schedule.get("endStatus") != "unknown" and end_value is None:
                errors.append(f"{eid}: known/estimated endStatus requires end")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"{eid}: invalid schedule: {exc}")

        try:
            lat, lon = coordinate["latitude"], coordinate["longitude"]
            if not (math.isfinite(lat) and math.isfinite(lon)):
                errors.append(f"{eid}: non-finite coordinate")
            if not (BOUNDS[0] <= lat <= BOUNDS[1] and BOUNDS[2] <= lon <= BOUNDS[3]):
                errors.append(f"{eid}: coordinate outside reviewed Gràcia safety envelope")
        except (KeyError, TypeError):
            errors.append(f"{eid}: missing coordinate")

        tags = event.get("tags", [])
        unknown_tags = sorted(set(tags) - ALLOWED_TAGS)
        if unknown_tags:
            errors.append(f"{eid}: uncontrolled tags {unknown_tags}")
        if tags != list(dict.fromkeys(tags)):
            errors.append(f"{eid}: duplicate tags")
        summary = event.get("summaryOriginal", "")
        if not 1 <= len(summary) <= 240 or re.search(r"<[^>]+>|https?://", summary):
            errors.append(f"{eid}: invalid summary length/markup/link")
        observed_titles = [claim.get("observed", {}).get("title") for claim in claims]
        if normalized(summary) in {normalized(value) for value in observed_titles if value}:
            errors.append(f"{eid}: summary duplicates a preserved source title")

        fingerprint = (normalized(event.get("title", "")), schedule.get("start", ""), venue.get("id", ""))
        if fingerprint in fingerprints:
            errors.append(f"fingerprint collision: {fingerprints[fingerprint]} and {eid}")
        fingerprints[fingerprint] = eid

        if event.get("status") != "scheduled" and not event.get("statusNote"):
            errors.append(f"{eid}: non-scheduled status lacks note")
        supersedes = event.get("supersedesEventId")
        if supersedes and supersedes not in set(event_ids):
            errors.append(f"{eid}: unresolved supersedesEventId {supersedes}")
        try:
            verified_at = parse_dt(event.get("verification", {})["lastVerifiedAt"])
            verified_times.append(verified_at)
            if generated_at and verified_at > generated_at:
                errors.append(f"{eid}: lastVerifiedAt is after generatedAt")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"{eid}: invalid verification timestamp: {exc}")
        if verification_status == "verified":
            if not any(source_by_id.get(claim.get("sourceId"), {}).get("authorityRank", 99) <= 2 and source_by_id.get(claim.get("sourceId"), {}).get("kind") != "map-data" for claim in accepted):
                errors.append(f"{eid}: verified without an accepted rank-1/2 event source")

    for item in sources:
        if not item.get("url", "").startswith("https://"):
            errors.append(f"{item.get('id')}: non-HTTPS source URL")
        try:
            if generated_at and parse_dt(item["retrievedAt"]) > generated_at:
                errors.append(f"{item.get('id')}: retrievedAt is after generatedAt")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"{item.get('id')}: invalid retrieval timestamp: {exc}")
    if verified_times:
        try:
            if parse_dt(data["lastVerifiedAt"]) != max(verified_times):
                errors.append("dataset lastVerifiedAt is not the maximum event verification timestamp")
        except (KeyError, TypeError, ValueError) as exc:
            errors.append(f"invalid dataset lastVerifiedAt: {exc}")
    return errors


def delta_errors(current: dict, previous: dict) -> list[str]:
    errors: list[str] = []
    old = {item["id"]: item for item in previous["events"]}
    new = {item["id"]: item for item in current["events"]}
    deleted = sorted(set(old) - set(new))
    if deleted:
        share = len(deleted) / max(1, len(old))
        errors.append(f"delta removed {len(deleted)}/{len(old)} events ({share:.1%}); schema 1.0.0 has no tombstone representation, so deletion is blocked")
    if len(deleted) > len(old) * 0.10:
        errors.append("delta exceeds 10% deletion threshold")

    for eid in sorted(set(old) & set(new)):
        before, after = old[eid], new[eid]
        tracked = ("title", "schedule", "venue", "status")
        if any(before[key] != after[key] for key in tracked) and after["revision"] <= before["revision"]:
            errors.append(f"{eid}: tracked change without revision increment")
        before_start = parse_dt(before["schedule"]["start"])
        after_start = parse_dt(after["schedule"]["start"])
        if abs(after_start - before_start) > timedelta(hours=6):
            errors.append(f"{eid}: time moved more than six hours; schema lacks a structured review marker")
        if haversine(before["venue"]["coordinate"], after["venue"]["coordinate"]) > 500:
            errors.append(f"{eid}: venue moved more than 500 m; schema lacks a structured review marker")

    old_fingerprints = {(normalized(item["title"]), item["schedule"]["start"], item["venue"]["id"]): item["id"] for item in previous["events"]}
    for item in current["events"]:
        fp = (normalized(item["title"]), item["schedule"]["start"], item["venue"]["id"])
        if fp in old_fingerprints and old_fingerprints[fp] != item["id"]:
            errors.append(f"{item['id']}: stable fingerprint previously belonged to {old_fingerprints[fp]}")
    return errors


def check_url(source: dict) -> dict:
    # ponytail: use the platform TLS store through curl; Python runtimes vary in CA setup.
    base = ["curl", "-L", "--silent", "--show-error", "--max-time", "15", "--connect-timeout", "5", "--retry", "1", "--user-agent", "Gracia2026AgendaData/1.0 (+https://github.com/denya/gracia-2026-unofficial)", "--output", "/dev/null", "--write-out", "%{http_code}\t%{url_effective}"]
    last_error = ""
    for mode in ("--head", "--range"):
        command = [*base, mode]
        if mode == "--range":
            command.append("0-0")
        command.append(source["url"])
        result = subprocess.run(command, text=True, capture_output=True)
        if result.returncode == 0 and result.stdout:
            status_text, _, effective = result.stdout.partition("\t")
            status = int(status_text or 0)
            if 200 <= status < 400:
                return {"sourceId": source["id"], "url": source["url"], "status": status, "result": "live", "detail": effective}
            if status in {401, 403, 429}:
                return {"sourceId": source["id"], "url": source["url"], "status": status, "result": "reachable-restricted", "detail": effective}
            if mode == "--head" and status == 405:
                continue
            last_error = f"HTTP {status}: {effective}"
        else:
            last_error = result.stderr.strip() or f"curl exit {result.returncode}"
    return {"sourceId": source["id"], "url": source["url"], "status": "", "result": "failed", "detail": last_error}


def url_results(sources: list[dict]) -> list[dict]:
    with ThreadPoolExecutor(max_workers=8) as pool:
        return sorted(pool.map(check_url, sources), key=lambda item: item["sourceId"])


def self_test(data: dict, schema: dict) -> None:
    unknown = copy.deepcopy(data)
    unknown["events"][0]["unknownField"] = True
    assert schema_errors(unknown, schema), "unknown-field mutation escaped JSON Schema"

    bad_offset = copy.deepcopy(data)
    bad_offset["events"][0]["schedule"]["start"] = bad_offset["events"][0]["schedule"]["start"].replace("+02:00", "+00:00")
    assert any("offset" in item for item in semantic_errors(bad_offset)), "timezone-offset mutation escaped semantics"

    duplicate = copy.deepcopy(data)
    clone = copy.deepcopy(duplicate["events"][0])
    clone["id"] = clone["id"] + "-2"
    duplicate["events"].append(clone)
    assert any("fingerprint collision" in item for item in semantic_errors(duplicate)), "fingerprint collision escaped semantics"

    conflict = copy.deepcopy(data)
    target = conflict["events"][0]
    target["sourceIds"].extend(["cat-folk-15", "heliogabal-festigabal"])
    accepted_claim = copy.deepcopy(target["claims"][0])
    accepted_claim["sourceId"] = "cat-folk-15"
    target["claims"].append(accepted_claim)
    conflicting_claim = copy.deepcopy(accepted_claim)
    conflicting_claim["sourceId"] = "heliogabal-festigabal"
    conflicting_claim["outcome"] = "conflicting"
    conflicting_claim["observed"]["start"] = (parse_dt(target["schedule"]["start"]) + timedelta(hours=1)).isoformat()
    target["claims"].append(conflicting_claim)
    assert any("must be disputed" in item for item in semantic_errors(conflict)), "rank-1/2 conflict escaped semantics"

    moved = copy.deepcopy(data)
    moved["events"][0]["schedule"]["start"] = (parse_dt(moved["events"][0]["schedule"]["start"]) + timedelta(hours=7)).isoformat()
    moved["events"][0]["revision"] += 1
    assert any("more than six hours" in item for item in delta_errors(moved, data)), "large time delta escaped"

    deleted = copy.deepcopy(data)
    deleted["events"] = deleted["events"][: int(len(deleted["events"]) * 0.8)]
    assert any("10% deletion" in item for item in delta_errors(deleted, data)), "large deletion escaped"
    print("self-test PASS: unknown field, offset, fingerprint, rank-1/2 conflict, >6h move, and >10% deletion mutations rejected")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("agenda", nargs="?", default="agenda.2026.json")
    parser.add_argument("--schema", default="agenda.schema.json")
    parser.add_argument("--previous")
    parser.add_argument("--check-urls", action="store_true")
    parser.add_argument("--liveness-report", default="url-liveness.csv")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()

    agenda_path = Path(args.agenda)
    raw = agenda_path.read_bytes()
    data = json.loads(raw)
    schema = json.loads(Path(args.schema).read_text(encoding="utf-8"))
    errors = [*schema_errors(data, schema), *semantic_errors(data, raw)]
    if args.previous:
        previous = json.loads(Path(args.previous).read_text(encoding="utf-8"))
        errors.extend(delta_errors(data, previous))

    if args.check_urls:
        results = url_results(data["sources"])
        with Path(args.liveness_report).open("w", encoding="utf-8", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=["sourceId", "url", "status", "result", "detail"], lineterminator="\n")
            writer.writeheader()
            writer.writerows(results)
        failures = [item for item in results if item["result"] == "failed"]
        errors.extend(f"URL failed {item['sourceId']}: {item['detail']}" for item in failures)
        print(f"URL liveness: {len(results) - len(failures)}/{len(results)} reachable; report={args.liveness_report}")

    if args.self_test:
        self_test(data, schema)
    if errors:
        for item in errors:
            print(f"ERROR: {item}", file=sys.stderr)
        print(f"FAIL: {len(errors)} error(s)", file=sys.stderr)
        return 1
    print(f"PASS: schema 2020-12 + semantics; events={len(data['events'])}; sources={len(data['sources'])}; coverage={data['coverage']['status']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
