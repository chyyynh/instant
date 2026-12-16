#!/usr/bin/env python3
"""Gives a TestFlight build to the outside testers: the public link's.

    ./script/testflight-external.py <version> <build>           # e.g. 0.2.19 47
    ./script/testflight-external.py <version> <build> --check   # say what it would do, change nothing

App Store Connect gives a new build to the internal testers by itself, never to outside ones:
each build has to be added to their group and sent to Apple's Beta App Review. This waits for
Apple to finish processing the build, gives it the last reviewed build's "What to Test", adds it
to every outside group, and sends it to review. Testers get it when Apple approves it (hours for
a new version, often at once for another build of a version already reviewed).

Uses the API key of script/asc-key.zsh (its file is only handed to openssl to sign with; the key
needs the App Manager role or above). script/testflight.sh runs this after uploading.
"""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

BUNDLE = "app.instantcaptions.instant"
API = "https://api.appstoreconnect.apple.com"


def settings():
    env = {}
    path = os.path.expanduser("~/.appstoreconnect/instant.env")
    if not os.path.exists(path):
        sys.exit("No App Store Connect API key (see script/asc-key.zsh): add the build to the group in App Store Connect.")
    for line in open(path):
        if "=" in line and not line.lstrip().startswith("#"):
            name, value = line.strip().split("=", 1)
            env[name.removeprefix("export ").strip()] = value.strip().strip("\"'")
    return env["ASC_KEY_ID"], env["ASC_ISSUER_ID"]


def token():
    """A token good for ten minutes, signed by openssl with the key's file."""
    key_id, issuer = settings()
    key = os.path.expanduser(f"~/.appstoreconnect/private_keys/AuthKey_{key_id}.p8")
    b64 = lambda data: base64.urlsafe_b64encode(data).rstrip(b"=").decode()
    now = int(time.time())
    signed = (b64(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode()) + "."
              + b64(json.dumps({"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode()))
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", key], input=signed.encode(), capture_output=True, check=True).stdout
    # openssl's signature is DER (two integers); the token wants them as 32 bytes each.
    at = 2 + (der[1] & 0x7F if der[1] & 0x80 else 0)
    parts = []
    for _ in range(2):
        length = der[at + 1]
        parts.append(int.from_bytes(der[at + 2:at + 2 + length], "big").to_bytes(32, "big"))
        at += 2 + length
    return signed + "." + b64(parts[0] + parts[1])


def call(method, path, body=None, **query):
    url = API + path + ("?" + urllib.parse.urlencode(query) if query else "")
    request = urllib.request.Request(url, method=method, headers={"Authorization": "Bearer " + token()})
    if body is not None:
        request.data = json.dumps(body).encode()
        request.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(request, timeout=60) as response:
            text = response.read()
            return json.loads(text) if text else {}
    except urllib.error.HTTPError as error:
        detail = error.read().decode(errors="replace")
        try:
            detail = "; ".join(e.get("detail") or e.get("title", "") for e in json.loads(detail)["errors"])
        except (ValueError, KeyError):
            pass
        raise RuntimeError(f"{method} {path}: {error.code} {detail}") from None


def main():
    arguments = [a for a in sys.argv[1:] if not a.startswith("--")]
    check = "--check" in sys.argv
    if len(arguments) != 2:
        sys.exit(__doc__)
    version, number = arguments
    app = call("GET", "/v1/apps", **{"filter[bundleId]": BUNDLE})["data"][0]["id"]

    def find():
        found = call("GET", "/v1/builds", **{"filter[app]": app, "filter[version]": number,
                                             "filter[preReleaseVersion.version]": version, "include": "buildBetaDetail,betaAppReviewSubmission"})
        if not found["data"]:
            return None, None, None
        included = {(x["type"], x["id"]): x["attributes"] for x in found.get("included", [])}
        build = found["data"][0]
        def of(name):
            data = build["relationships"].get(name, {}).get("data")
            return included.get((data["type"], data["id"])) if data else None
        return build, of("buildBetaDetail") or {}, of("betaAppReviewSubmission")

    # Apple takes some minutes to process an upload; the build isn't even listed at first.
    waited = 0
    while True:
        build, detail, review = find()
        state = build["attributes"]["processingState"] if build else "not listed yet"
        if state == "VALID" and detail.get("externalBuildState") != "PROCESSING":
            break
        if state in ("FAILED", "INVALID"):
            sys.exit(f"{version} ({number}): Apple couldn't process the build ({state}).")
        if check or waited >= 45 * 60:
            sys.exit(f"{version} ({number}): {state}; not ready. Run this again later: ./script/testflight-external.py {version} {number}")
        if waited % 120 == 0:
            print(f"    waiting for Apple to process {version} ({number}): {state}", flush=True)
        time.sleep(30)
        waited += 30

    build_id = build["id"]
    external = detail.get("externalBuildState")
    if review or external in ("WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW", "BETA_APPROVED", "IN_BETA_TESTING"):
        print(f"{version} ({number}) is already with the outside testers or in review ({external}).")
        return
    if external not in ("READY_FOR_BETA_SUBMISSION", None):
        sys.exit(f"{version} ({number}) can't go to review as it is: {external}. Look at it in App Store Connect › TestFlight.")

    # "What to Test", from the last build that went to review, in each language it has.
    earlier = call("GET", "/v1/builds", **{"filter[app]": app, "sort": "-uploadedDate", "limit": 50,
                                           "filter[betaAppReviewSubmission.betaReviewState]": "APPROVED,WAITING_FOR_REVIEW,IN_REVIEW"})["data"]
    notes = {}
    if earlier:
        for x in call("GET", f"/v1/builds/{earlier[0]['id']}/betaBuildLocalizations")["data"]:
            if x["attributes"].get("whatsNew"):
                notes[x["attributes"]["locale"]] = x["attributes"]["whatsNew"]
    mine = {x["attributes"]["locale"]: x for x in call("GET", f"/v1/builds/{build_id}/betaBuildLocalizations")["data"]}
    groups = [g for g in call("GET", f"/v1/apps/{app}/betaGroups")["data"] if not g["attributes"].get("isInternalGroup")]
    if not groups:
        sys.exit("No outside testers' group in App Store Connect › TestFlight: make one (and its public link) first.")
    names = ", ".join(g["attributes"]["name"] for g in groups)
    if check:
        print(f"{version} ({number}) is ready. Would give it What to Test in {sorted(notes) or 'no language'}, add it to {names}, and send it to Beta App Review.")
        return

    for locale, text in notes.items():
        if locale in mine:
            if mine[locale]["attributes"].get("whatsNew") != text:
                call("PATCH", f"/v1/betaBuildLocalizations/{mine[locale]['id']}",
                     {"data": {"type": "betaBuildLocalizations", "id": mine[locale]["id"], "attributes": {"whatsNew": text}}})
        else:
            call("POST", "/v1/betaBuildLocalizations",
                 {"data": {"type": "betaBuildLocalizations", "attributes": {"locale": locale, "whatsNew": text},
                           "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})
    for group in groups:
        try:
            call("POST", f"/v1/betaGroups/{group['id']}/relationships/builds", {"data": [{"type": "builds", "id": build_id}]})
        except RuntimeError:
            # Just processed, a build can be missing there for a while (404) though it's listed:
            # the same link, made from the build's side, takes.
            call("POST", f"/v1/builds/{build_id}/relationships/betaGroups", {"data": [{"type": "betaGroups", "id": group["id"]}]})
    try:
        call("POST", "/v1/betaAppReviewSubmissions",
             {"data": {"type": "betaAppReviewSubmissions", "relationships": {"build": {"data": {"type": "builds", "id": build_id}}}}})
    except RuntimeError as error:
        # Adding a build of a version already reviewed can send it by itself.
        _, detail, review = find()
        if not review and detail.get("externalBuildState") not in ("WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW", "BETA_APPROVED", "IN_BETA_TESTING"):
            sys.exit(f"{version} ({number}) is in {names}, but couldn't be sent to review: {error}")
    _, detail, _ = find()
    print(f"{version} ({number}) is in {names} and with Beta App Review ({detail.get('externalBuildState')}). Testers get it when Apple approves it.")


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as error:
        sys.exit(str(error))
