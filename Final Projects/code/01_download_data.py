"""Download documented public inputs. Python standard library only; analysis is in R.

ACS 2010/2014/2018: official sequence files and county geography records.
ACS 2022: exact county rows streamed from official table-based files.
No Census API key, invented observations, or demographic interpolation is used.
"""
from __future__ import annotations

import argparse
import concurrent.futures
import csv
import hashlib
import io
import json
from pathlib import Path
import re
import threading
import time
from datetime import datetime, timezone
import urllib.error
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data" / "raw"
LOCK = threading.Lock()
RATE_LOCK = threading.Lock()
NEXT_CENSUS_REQUEST = time.monotonic()
UA = "STAT35800-CountyRealignment/1.0 (academic longitudinal data analysis)"
TABLES = {"B01001": 49, "B03002": 21, "B15002": 35, "B19013": 1}
STATES = dict(zip(
    "AL AZ AR CA CO DE FL GA ID IL IN IA KS KY LA ME MD MA MI MN MS MO MT NE NV NH NJ NM NY NC ND OH OK OR PA RI SC SD TN TX UT VT VA WA WV WI WY".split(),
    "Alabama Arizona Arkansas California Colorado Delaware Florida Georgia Idaho Illinois Indiana Iowa Kansas Kentucky Louisiana Maine Maryland Massachusetts Michigan Minnesota Mississippi Missouri Montana Nebraska Nevada NewHampshire NewJersey NewMexico NewYork NorthCarolina NorthDakota Ohio Oklahoma Oregon Pennsylvania RhodeIsland SouthCarolina SouthDakota Tennessee Texas Utah Vermont Virginia Washington WestVirginia Wisconsin Wyoming".split()
))
# Main study: contiguous states, excluding Connecticut's changed county equivalents.
LOOKUPS = {
    2010: "https://www2.census.gov/acs2010_5yr/summaryfile/Sequence_Number_and_Table_Number_Lookup.txt",
    2014: "https://www2.census.gov/programs-surveys/acs/summary_file/2014/documentation/user_tools/ACS_5yr_Seq_Table_Number_Lookup.txt",
    2018: "https://www2.census.gov/programs-surveys/acs/summary_file/2018/documentation/user_tools/ACS_5yr_Seq_Table_Number_Lookup.txt",
}


def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def record(entry: dict) -> None:
    entry["retrieved_utc"] = datetime.now(timezone.utc).isoformat()
    with LOCK:
        with (RAW / "download_manifest.jsonl").open("a", encoding="utf-8") as stream:
            stream.write(json.dumps(entry, ensure_ascii=False) + "\n")


def fetch(url: str, path: Path, canonical: str | None = None) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    meta = path.with_suffix(path.suffix + ".source.json")
    if path.exists() and meta.exists():
        old = json.loads(meta.read_text(encoding="utf-8"))
        valid_zip = path.suffix != ".zip" or zipfile.is_zipfile(path)
        if old.get("sha256") == sha(path) and old.get("url") == url and valid_zip:
            return path
    retrieval_url = url
    for attempt in range(8):
        try:
            if "census.gov" in url:
                census_pause()
            request = urllib.request.Request(retrieval_url, headers={"User-Agent": UA})
            with urllib.request.urlopen(request, timeout=90) as response:
                with path.open("wb") as target:
                    for chunk in iter(lambda: response.read(1024 * 1024), b""):
                        target.write(chunk)
            if path.suffix == ".zip" and not zipfile.is_zipfile(path):
                # A published NJ archive returned an HTML rejection page at its
                # plain URL; its ordinary download query returns the valid file.
                retrieval_url = url + ("&" if "?" in url else "?") + "download=1"
                raise ValueError("Server did not return a valid ZIP archive")
            with path.open("rb") as source_head:
                beginning = source_head.read(30)
            if path.suffix.lower() not in {".html", ".htm"} and beginning.lower().lstrip().startswith((b"<!doctype html", b"<html")):
                raise ValueError("Server returned an HTML access/error page")
            info = {"url": url, "canonical_url": canonical or url,
                    "retrieval_url": retrieval_url,
                    "file": path.relative_to(ROOT).as_posix(),
                    "bytes": path.stat().st_size, "sha256": sha(path), "kind": "complete_source"}
            meta.write_text(json.dumps(info, indent=2), encoding="utf-8")
            record(info)
            return path
        except Exception as exc:
            if attempt == 7:
                raise
            delay = min(45, 2 ** attempt)
            if isinstance(exc, urllib.error.HTTPError) and exc.code == 429:
                try:
                    delay = min(55, max(30, int(exc.headers.get("Retry-After", "40"))))
                except ValueError:
                    delay = 40
                global NEXT_CENSUS_REQUEST
                with RATE_LOCK:
                    NEXT_CENSUS_REQUEST = max(NEXT_CENSUS_REQUEST, time.monotonic() + delay)
            time.sleep(delay)
    raise RuntimeError(url)


def census_pause() -> None:
    """Rate-limit the combined worker pool, and honor server backoff."""
    global NEXT_CENSUS_REQUEST
    with RATE_LOCK:
        now = time.monotonic()
        delay = max(0, NEXT_CENSUS_REQUEST - now)
        NEXT_CENSUS_REQUEST = max(now, NEXT_CENSUS_REQUEST) + 1.1
    if delay:
        time.sleep(delay)


def sequence_base(year: int, state: str) -> str:
    if year == 2010:
        return ("https://www2.census.gov/acs2010_5yr/summaryfile/"
                "2006-2010_ACSSF_By_State_By_Sequence_Table_Subset/" + STATES[state] +
                "/All_Geographies_Not_Tracts_Block_Groups/")
    return (f"https://www2.census.gov/programs-surveys/acs/summary_file/{year}/data/"
            f"5_year_seq_by_state/{STATES[state]}/All_Geographies_Not_Tracts_Block_Groups/")


def lookup(year: int) -> dict:
    path = fetch(LOOKUPS[year], RAW / "acs" / str(year) / "table_lookup.txt")
    rows = list(csv.DictReader(io.StringIO(path.read_text(encoding="cp1252"))))
    result = {}
    for row in rows:
        table = row["Table ID"].strip()
        if table in TABLES and row["Start Position"].strip():
            result[table] = {"sequence": int(row["Sequence Number"]),
                             "start": int(row["Start Position"]),
                             "n": int(re.search(r"\d+", row["Total Cells in Table"])[0])}
    if set(result) != set(TABLES):
        raise ValueError(f"Missing table mappings for {year}: {result}")
    for table, n in TABLES.items():
        if result[table]["n"] != n:
            raise ValueError(f"Table definition changed: {year} {table}")
    return result


def read_state(year: int, state: str, mapping: dict) -> Path:
    directory = RAW / "acs" / str(year) / state
    output = directory / "county_cells.csv"
    stamp = directory / "extraction.json"
    if output.exists() and stamp.exists():
        info = json.loads(stamp.read_text(encoding="utf-8"))
        if info.get("sha256") == sha(output) and info.get("schema") == 1:
            return output
    base = sequence_base(year, state)
    geo_name = f"g{year}5{state.lower()}.csv"
    geo_path = fetch(base + geo_name, directory / geo_name)
    counties = {}
    with geo_path.open(encoding="cp1252", newline="") as stream:
        for row in csv.reader(stream):
            if len(row) < 6 or row[2] != "050" or row[3] != "00":
                continue
            index = next((i for i, x in enumerate(row) if re.fullmatch(r"0500*US\d{5}", x)), None)
            if index is None:
                raise ValueError(f"No county GEOID: {year} {state} {row[:5]}")
            key = row[4].zfill(7)
            counties[key] = {"county_fips": row[index][-5:], "county_name": row[index + 1],
                             "acs_year": year, "state_po": state}
    if not counties:
        raise ValueError(f"No counties in {year} {state}")
    for seq in sorted({x["sequence"] for x in mapping.values()}):
        filename = f"{year}5{state.lower()}{seq:04d}000.zip"
        path = fetch(base + filename, directory / filename)
        with zipfile.ZipFile(path) as archive:
            for prefix, suffix in [("e", "E"), ("m", "M")]:
                members = [x for x in archive.namelist() if Path(x).name.lower().startswith(prefix)
                           and x.lower().endswith((".txt", ".csv"))]
                if len(members) != 1:
                    raise ValueError(f"Unexpected sequence members: {filename} {members}")
                found = set()
                with archive.open(members[0]) as binary:
                    for row in csv.reader(io.TextIOWrapper(binary, encoding="cp1252")):
                        if len(row) < 7:
                            continue
                        key = row[5].zfill(7)
                        if key not in counties:
                            continue
                        found.add(key)
                        for table, spec in mapping.items():
                            if spec["sequence"] != seq:
                                continue
                            for cell in range(1, spec["n"] + 1):
                                counties[key][f"{table}_{cell:03d}{suffix}"] = row[spec["start"] + cell - 2]
                if found != set(counties):
                    raise ValueError(f"Incomplete county coverage: {year} {state} {seq} {suffix}")
    fields = ["county_fips", "county_name", "acs_year", "state_po"] + [
        f"{table}_{cell:03d}{suffix}" for table, n in TABLES.items()
        for cell in range(1, n + 1) for suffix in ["E", "M"]]
    with output.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        writer.writerows(counties.values())
    stamp.write_text(json.dumps({"schema": 1, "sha256": sha(output), "counties": len(counties),
                                 "note": "Exact published cells; estimates and MOEs retained."}, indent=2), encoding="utf-8")
    return output


def table_2022(table: str) -> Path:
    directory = RAW / "acs" / "2022"
    directory.mkdir(parents=True, exist_ok=True)
    path = directory / f"{table}_counties.dat"
    meta = path.with_suffix(".source.json")
    url = ("https://www2.census.gov/programs-surveys/acs/summary_file/2022/"
           f"table-based-SF/data/5YRData/acsdt5y2022-{table.lower()}.dat")
    if path.exists() and meta.exists():
        info = json.loads(meta.read_text(encoding="utf-8"))
        if info.get("sha256") == sha(path):
            return path
    request = urllib.request.Request(url, headers={"User-Agent": UA})
    remote_hash = hashlib.sha256()
    n = total_bytes = 0
    with urllib.request.urlopen(request, timeout=180) as response, path.open("wb") as target:
        for i, line in enumerate(response):
            remote_hash.update(line)
            total_bytes += len(line)
            geo = line.split(b"|", 1)[0].decode("ascii", "replace")
            if i == 0 or re.fullmatch(r"0500*US\d{5}", geo):
                target.write(line)
                n += i != 0
    if n < 3000:
        raise ValueError(f"Incomplete 2022 {table}: {n} counties")
    info = {"url": url, "canonical_url": url, "file": path.relative_to(ROOT).as_posix(),
            "kind": "exact_county_rows_from_full_source", "bytes": path.stat().st_size,
            "sha256": sha(path), "remote_full_sha256": remote_hash.hexdigest(),
            "remote_full_bytes": total_bytes, "counties": n}
    meta.write_text(json.dumps(info, indent=2), encoding="utf-8")
    record(info)
    return path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--workers", type=int, default=2)
    parser.add_argument("--metadata-only", action="store_true")
    parser.add_argument("--svm-only", action="store_true", help="Download the county SVM bridge file only")
    args = parser.parse_args()
    RAW.mkdir(parents=True, exist_ok=True)
    fetch("https://svm-atlas.vercel.app/data/us/releases/us_svm_county_2018_to_current.csv",
          RAW / "svm" / "us_svm_county_2018_to_current.csv", "https://svm-atlas.vercel.app/?view=data")
    if args.svm_only:
        return
    metadata = RAW / "metadata"
    # Pin the public rehost of the same MEDSL dataset. Keep the canonical citation
    # and the reason for this retrieval route; never claim direct Harvard retrieval.
    commit_path = fetch(
        "https://api.github.com/repos/kinjuriu/us-elections-dashboard/commits?path=data/raw/medsl/countypres_2000-2024.csv&per_page=1",
        metadata / "election_mirror_commit.json")
    commit = json.loads(commit_path.read_text(encoding="utf-8"))[0]["sha"]
    election_url = (f"https://raw.githubusercontent.com/kinjuriu/us-elections-dashboard/{commit}/"
                    "data/raw/medsl/countypres_2000-2024.csv")
    fetch(election_url, RAW / "elections" / "countypres_2000-2024.csv",
          "https://doi.org/10.7910/DVN/VOQCHQ")
    fetch("https://s3.amazonaws.com/dl.ncsbe.gov/ENRS/2024_11_05/results_pct_20241105.zip",
          RAW / "elections" / "nc_official_2024_precinct.zip")
    fetch("https://dataverse.harvard.edu/api/datasets/:persistentId/?persistentId=doi:10.7910/DVN/VOQCHQ",
          metadata / "medsl_dataset.json")
    fetch("https://kceb.org/board/faq/", metadata / "kceb_jurisdiction.html")
    for name in ["County Presidential Returns 2000-2024.md", "sources-president.csv"]:
        try:
            fetch(f"https://raw.githubusercontent.com/kinjuriu/us-elections-dashboard/{commit}/data/raw/medsl/" +
                  urllib.parse.quote(name), RAW / "elections" / name)
        except urllib.error.HTTPError:
            pass  # The canonical metadata and retrieval provenance are still kept.
    fetch("https://ers.usda.gov/media/5494/unemployment-and-median-household-income-for-the-united-states-states-and-counties-2000-23.xlsx?v=81639",
          RAW / "usda" / "unemployment_2000_2023.xlsx")
    fetch("https://ers.usda.gov/media/5770/2003-rural-urban-continuum-codes.xls?v=88739",
          RAW / "usda" / "rucc_2003.xls")
    fetch("https://api.worldbank.org/v2/country/USA/indicator/FP.CPI.TOTL?format=json&date=2010:2022",
          RAW / "economy" / "us_cpi_2010_2022.json")
    mappings = {year: lookup(year) for year in [2010, 2014, 2018]}
    (metadata / "acs_table_mappings.json").write_text(json.dumps(mappings, indent=2), encoding="utf-8")
    (metadata / "access_notes.json").write_text(json.dumps({
        "census_api": "Key required; official public bulk files used instead.",
        "medsl": "Canonical download requires guestbook 458; pinned public rehost used.",
        "election_mirror_commit": commit,
        "scope": "47 contiguous states; Connecticut excluded because county equivalents changed.",
        "no_imputation": True}, indent=2), encoding="utf-8")
    print("Base inputs and table mappings downloaded.", flush=True)
    if args.metadata_only:
        return
    jobs = [(year, state) for year in mappings for state in STATES]
    failed = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.workers) as pool:
        futures = {pool.submit(read_state, year, state, mappings[year]): (year, state)
                   for year, state in jobs}
        for i, future in enumerate(concurrent.futures.as_completed(futures), 1):
            year, state = futures[future]
            try:
                future.result()
            except Exception as exc:
                failed.append({"year": year, "state": state, "error": str(exc)})
                print(f"FAILED {year} {state}: {exc}", flush=True)
            if i % 12 == 0 or i == len(jobs):
                print(f"ACS state extracts: {i}/{len(jobs)}; failures: {len(failed)}", flush=True)
    for table in TABLES:
        try:
            table_2022(table)
            print(f"ACS 2022 {table}: county rows saved.", flush=True)
        except Exception as exc:
            failed.append({"year": 2022, "table": table, "error": str(exc)})
    (metadata / "download_failures.json").write_text(json.dumps(failed, indent=2), encoding="utf-8")
    if failed:
        raise RuntimeError(f"{len(failed)} source/extraction failures. Rerun resumes verified files.")
    print("All public source inputs downloaded and audited.", flush=True)


if __name__ == "__main__":
    import urllib.parse
    main()
